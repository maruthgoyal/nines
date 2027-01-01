import CoreML

/// Kokoro 82M by hexgrad (Apache-2.0), in the app and made on this iPhone, on the processor only. iOS keeps the graphics chip
/// from apps while the phone is locked, and the Neural Engine isn't any faster here and takes long to load.
///
/// A whole sentence is made at once: the words' sounds, how long each lasts, the melody, and then the sound itself.
actor Kokoro: Talker {
    /// The coach's voice, an American man.
    static let voice = "am_fenrir"
    static let folder = Bundle.main.bundleURL.appending(path: "Kokoro")

    private let words, timing, spread, melody, breath, throat, sound: MLModel
    private let signs: [Character: Int32]
    private let phonemes: Phonemes
    /// The voice is a little different for every length of sentence.
    private let looks: [[Float]]

    init(folder: URL = Kokoro.folder) async throws {
        // The first time after an update this one stays unpacked, which takes 290 MB. Loaded again, it takes a few.
        _ = try await Self.model(folder, "Vocoder")
        words = try await Self.model(folder, "Albert"); timing = try await Self.model(folder, "PostAlbert"); spread = try await Self.model(folder, "Alignment")
        melody = try await Self.model(folder, "Prosody_v2"); breath = try await Self.model(folder, "Noise"); throat = try await Self.model(folder, "Vocoder"); sound = try await Self.model(folder, "Tail_v2")
        signs = try Self.json(folder, "ANE/vocab.json").reduce(into: [:]) { if $1.key.count == 1, let n = $1.value as? Int { $0[Character($1.key)] = Int32(n) } }
        let all = try Self.json(folder, "voices/\(Self.voice).json")
        looks = (1...510).compactMap { (all["\($0)"] as? [NSNumber])?.map(\.floatValue) }
        guard looks.count == 510, looks.allSatisfy({ $0.count == 256 }), !signs.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        phonemes = try Phonemes(folder: folder)
    }

    private static func model(_ folder: URL, _ name: String) async throws -> MLModel {
        let c = MLModelConfiguration()
        c.computeUnits = .cpuOnly
        return try await MLModel.load(contentsOf: folder.appending(path: "ANE/Kokoro\(name).mlmodelc"), configuration: c)
    }
    private static func json(_ folder: URL, _ file: String) throws -> [String: Any] { try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appending(path: file))) as? [String: Any] ?? [:] }

    nonisolated func say(_ text: String) -> AsyncThrowingStream<[Float], Error> {
        AsyncThrowingStream { out in
            let work = Task {
                do {
                    // It would run its sentences together, so they get a pause between them.
                    var pause = 0
                    for s in Self.parts(text) {
                        try Task.checkCancellation()
                        out.yield([Float](repeating: 0, count: pause) + (try await make(s)))
                        pause = s.hasSuffix(",") ? 2400 : 7200
                    }
                    out.finish()
                } catch { out.finish(throwing: error) }
            }
            out.onTermination = { _ in work.cancel() }
        }
    }

    /// A sentence at a time, and a long one in parts, so the first is heard soon.
    static func parts(_ text: String) -> [String] {
        func cut(_ s: String, at mark: String, over most: Int) -> [String] {
            guard s.count > most else { return [s] }
            var out = [""], rest = s[...]
            func add(_ bit: Substring) { if out[out.count - 1].count + bit.count > most, out.last != "" { out.append("") }; out[out.count - 1] += bit }
            while let r = rest.range(of: mark, options: .regularExpression) { add(rest[..<r.upperBound]); rest = rest[r.upperBound...] }
            add(rest)
            return out
        }
        return cut(text, at: "[.!?]+ +", over: 0).flatMap { cut($0, at: ", +", over: 100) }.flatMap { cut($0, at: " +", over: 160) }
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.contains(where: \.isLetter) }
    }

    private func make(_ sentence: String) throws -> [Float] {
        let ids = phonemes.sounds(sentence).compactMap { signs[$0] }.prefix(500)
        guard !ids.isEmpty else { return [] }
        let n = ids.count + 2, look = looks[ids.count - 1], tone = Array(look[..<128]), style = half(Array(look[128...]), [1, 128])
        let given = ints([0] + ids + [0]), mask = ints([Int32](repeating: 1, count: n))
        func run(_ m: MLModel, _ d: [String: MLMultiArray]) throws -> MLFeatureProvider { try Task.checkCancellation(); return try m.prediction(from: MLDictionaryFeatureProvider(dictionary: d)) }

        // This one takes its time over every new length, so it only gets a few lengths, with the rest masked.
        let room = [64, 128, 256, 512].first { $0 >= n }!, rest = [Int32](repeating: 0, count: room - n)
        let read = try run(words, ["input_ids": ints([0] + ids + [0] + rest), "attention_mask": ints([Int32](repeating: 1, count: n) + rest)])
        let timed = try run(timing, ["bert_dur": MLMultiArray(MLShapedArray(scalars: MLShapedArray<Float16>(converting: read["bert_dur"]).scalars[..<(n * 768)], shape: [1, n, 768])), "input_ids": given, "style_s": style, "speed": half([0.96], [1]), "attention_mask": mask])
        let frames = floats(timed["duration"]).map { Int32(max(1, $0.rounded())) }
        let long = try run(spread, ["pred_dur": ints(frames), "d": timed["d"], "t_en": timed["t_en"]])
        let sung = try run(melody, ["en": long["en"], "style_s": style])
        let air = try run(breath, ["F0_curve": MLMultiArray(MLShapedArray<Float>(converting: sung["F0"])), "style_timbre": MLMultiArray(MLShapedArray(scalars: tone, shape: [1, 128]))])
        let shaped = try run(throat, ["asr": long["asr"], "F0_curve": sung["F0"], "N_pred": sung["N"], "x_source_0": half(air["x_source_0"]), "x_source_1": half(air["x_source_1"]), "style_timbre": half(tone, [1, 128])])
        let all = floats(try run(sound, ["x_pre": MLMultiArray(MLShapedArray<Float>(converting: shaped["x_pre"]))])["audio"])
        guard let from = all.firstIndex(where: { abs($0) > 0.01 }), let to = all.lastIndex(where: { abs($0) > 0.01 }), all.allSatisfy(\.isFinite) else { throw CocoaError(.featureUnsupported) }
        // A little louder, like the other voice.
        return all[max(0, from - 480)..<min(all.count, to + 1200)].map { max(-1, min(1, $0 * 1.3)) }
    }

    private func ints(_ v: [Int32]) -> MLMultiArray { MLMultiArray(MLShapedArray(scalars: v, shape: [1, v.count])) }
    private func half(_ v: [Float], _ shape: [Int]) -> MLMultiArray { MLMultiArray(MLShapedArray(scalars: v.map { Float16($0) }, shape: shape)) }
    private func half(_ a: MLMultiArray) -> MLMultiArray { MLMultiArray(MLShapedArray<Float16>(converting: a)) }
    private func floats(_ a: MLMultiArray) -> [Float] { MLShapedArray<Float>(converting: a).scalars }
}

private extension MLFeatureProvider {
    subscript(_ name: String) -> MLMultiArray { featureValue(for: name)!.multiArrayValue! }
}
