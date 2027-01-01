import CoreML

/// Makes speech from text.
protocol Talker: Sendable {
    /// Pieces of sound at 24,000 a second, as they're made. One line at a time.
    func say(_ text: String) -> AsyncThrowingStream<[Float], Error>
}

/// Phonon 31M by Gradium (Apache-2.0), in the app and made on this iPhone. It runs on the Neural Engine and the processor,
/// never on the graphics chip, which iOS keeps from apps while the phone is locked.
///
/// Three models: `prefill` reads the voice and the words into the state, `step` makes the next 80 ms in a short form,
/// and `decoder` turns that into sound. The numbers in here come with the model, from its arch.json and pocket_state.json.
actor Phonon: Talker {
    /// The coach's voice. Harper, Maeve, Hadley and Toby are in the app too, under voices. Their pace is set in Tools/get-voice.sh.
    static let voice = "en_us_Russell"
    static let folder = Bundle.main.bundleURL.appending(path: "Phonon")

    /// How much one take differs from the next. The model's own file says 0.8, but Gradium moved its apps to 0.3 after listening tests.
    private static let temperature: Float = 0.3
    private static let width = 512, short = 32, room = 512, warm = 17, layers = 6
    private let prefill, step, decoder: MLModel
    private let state: MLState
    private let pieces: Pieces
    /// What the model is told for every piece of a word, and before the first sound.
    private let table, first: [Float]
    private var position: Float = 0
    /// The state right after the voice was read in, so that's only done once.
    private var ready: (saved: [Data], position: Float)?

    /// Can take a minute the first time after an update, while iOS prepares the models for this phone. It keeps the result.
    init(folder: URL = Phonon.folder) async throws {
        prefill = try await Self.model(folder, "pocket_state.mlmodelc", "prefill", .cpuAndNeuralEngine)
        step = try await Self.model(folder, "pocket_state.mlmodelc", "generate", .cpuAndNeuralEngine)
        // On the Neural Engine this one leaves a hiss in the pauses.
        decoder = try await Self.model(folder, "mimi_decoder.mlmodelc", nil, .cpuOnly)
        state = step.makeState()
        table = Self.floats(try Data(contentsOf: folder.appending(path: "constants_bin/text_embed_table.bin")))
        first = Self.floats(try Data(contentsOf: folder.appending(path: "constants_bin/bos_emb.bin")))
        pieces = Pieces(try Data(contentsOf: folder.appending(path: "constants_bin/tokenizer.model")))
        // The file starts with the size of its header.
        let voice = try Data(contentsOf: folder.appending(path: "voices/\(Self.voice).safetensors"))
        let header = Int(voice.prefix(8).withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(as: UInt64.self)) })
        try await learn(Self.floats(voice.dropFirst(8 + header)))
    }

    private static func model(_ folder: URL, _ file: String, _ function: String?, _ units: MLComputeUnits) async throws -> MLModel {
        let c = MLModelConfiguration()
        c.computeUnits = units
        c.functionName = function
        return try await MLModel.load(contentsOf: folder.appending(path: file), configuration: c)
    }

    nonisolated func say(_ text: String) -> AsyncThrowingStream<[Float], Error> {
        AsyncThrowingStream { out in
            let work = Task {
                do {
                    for part in pieces.parts(text) { try await run(part, out) }
                    out.finish()
                } catch { out.finish(throwing: error) }
            }
            out.onTermination = { _ in work.cancel() }
        }
    }

    private func run(_ text: String, _ out: AsyncThrowingStream<[Float], Error>.Continuation) throws {
        try Task.checkCancellation()
        let ids = pieces.ids(text), tail = text.split(separator: " ").count <= 4 ? 4 : 2
        restore()
        try read(ids.flatMap { table[$0 * Self.width..<($0 + 1) * Self.width] })
        var memory: [String: MLMultiArray] = [:]
        for (n, d) in decoder.modelDescription.inputDescriptionsByName where n != "latent" && n != "phase" { memory[n] = try array(d.multiArrayConstraint!.shape.map(\.intValue)) }
        // A few more after it says it's done, or the last sound is cut off. And an end, should it never say so.
        var last = first, left = Int.max, frame = 0
        let most = min(Self.room - Int(position), 25 + ids.count * 8)
        while left > 0, frame < most {
            try Task.checkCancellation()
            let noise = (0..<Self.short).map { _ in sqrt(-2 * log(Float.random(in: .leastNormalMagnitude..<1))) * cos(2 * .pi * Float.random(in: 0..<1)) * sqrt(Self.temperature) }
            let next = try step.prediction(from: input(["sequence": array([1, 1, Self.short], last), "latent_init": array([1, Self.short], noise), "position": array([1], [position])]), using: state)
            position += 1
            last = floats(next, "latent_final")
            if left == .max, floats(next, "is_eos")[0] > 4 { left = tail }
            if left != .max { left -= 1 }
            var phase = [Float](repeating: 0, count: Self.warm * 2)
            phase[frame < Self.warm ? frame : Self.warm + frame % Self.warm] = 1
            var given = memory
            given["latent"] = try array([1, Self.short], last)
            given["phase"] = try array([1, Self.warm * 2], phase)
            let sound = try decoder.prediction(from: input(given))
            for n in memory.keys { memory[n] = sound.featureValue(for: n + "_out")?.multiArrayValue }
            var samples = floats(sound, "audio")
            // It starts with a click.
            if frame == 0 { for i in 0..<600 { samples[i] *= 0.5 * (1 - cos(.pi * Float(i) / 600)) } }
            out.yield(samples)
            frame += 1
        }
    }

    // MARK: State

    private static let buffers = (0..<layers).flatMap { ["k_cache\($0)", "v_cache\($0)"] }

    private func learn(_ voice: [Float]) throws {
        for n in Self.buffers { state.withMultiArray(for: n) { $0.withUnsafeMutableBytes { b, _ in _ = b.initializeMemory(as: UInt8.self, repeating: 0) } } }
        try read(voice)
        ready = (Self.buffers.map { n in state.withMultiArray(for: n) { $0.withUnsafeBytes { Data($0) } } }, position)
    }
    private func restore() {
        guard let ready else { return }
        for (n, d) in zip(Self.buffers, ready.saved) { state.withMultiArray(for: n) { $0.withUnsafeMutableBytes { b, _ in _ = d.copyBytes(to: b) } } }
        position = ready.position
    }

    /// Up to 256 rows, which is more than the voice or any part of a line has.
    private func read(_ rows: [Float]) throws {
        let n = Float(rows.count / Self.width)
        _ = try prefill.prediction(from: input(["conditioning": array([1, 256, Self.width], rows), "valid_len": array([1], [n]), "position": array([1], [position])]), using: state)
        position += n
    }

    // MARK: Arrays

    private func input(_ d: [String: MLMultiArray]) throws -> MLDictionaryFeatureProvider { try .init(dictionary: d) }
    private func array(_ shape: [Int], _ values: [Float] = []) throws -> MLMultiArray {
        let a = try MLMultiArray(shape: shape as [NSNumber], dataType: .float32)
        a.withUnsafeMutableBufferPointer(ofType: Float.self) { b, _ in b.update(repeating: 0); for i in values.indices { b[i] = values[i] } }
        return a
    }
    private func floats(_ o: MLFeatureProvider, _ name: String) -> [Float] { MLShapedArray<Float>(converting: o.featureValue(for: name)!.multiArrayValue!).scalars }
    private static func floats(_ d: Data) -> [Float] { [Float](unsafeUninitializedCapacity: d.count / 4) { b, n in n = d.copyBytes(to: b) / 4 } }

    // MARK: Text

    /// The 4,000 bits of words the model knows, from a SentencePiece file.
    struct Pieces: Sendable {
        private var known: [String: (id: Int, score: Float)] = [:]
        private var longest = 1

        init(_ file: Data) {
            let all = [UInt8](file)
            var id = 0
            Self.fields(all[...]) { field, value, _ in
                guard field == 1 else { return }
                var text = "", score: Float = 0, kind = 1
                Self.fields(value) { f, v, n in
                    if f == 1 { text = String(decoding: v, as: UTF8.self) } else if f == 2 { score = v.withUnsafeBytes { Float(bitPattern: UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self))) } } else if f == 3 { kind = n }
                }
                // Its own marks, like the end of a sentence, aren't text.
                if kind == 1 || kind == 4 { known[text] = (id, kind == 4 ? 0.1 * Float(text.utf8.count - 1) : score); longest = max(longest, text.unicodeScalars.count) }
                id += 1
            }
        }

        /// Each field of a protobuf message: its number, its bytes, and its value when that's a whole number.
        private static func fields(_ b: ArraySlice<UInt8>, _ got: (Int, ArraySlice<UInt8>, Int) -> Void) {
            var i = b.startIndex
            func number() -> Int {
                var out = 0, shift = 0
                while i < b.endIndex { let c = Int(b[i]); i += 1; out |= (c & 127) << shift; shift += 7; if c < 128 || shift > 56 { break } }
                return out
            }
            while i < b.endIndex {
                let key = number()
                var size = 0
                switch key & 7 { case 0: got(key >> 3, [], number()); continue; case 1: size = 8; case 2: size = number(); case 5: size = 4; default: return }
                guard size >= 0, size <= b.endIndex - i else { return }
                got(key >> 3, b[i..<i + size], 0)
                i += size
            }
        }

        /// The likeliest way to put the text together. What it doesn't know, like an emoji, is left out.
        func ids(_ text: String) -> [Int] {
            let c = Array(("▁" + text.replacingOccurrences(of: " ", with: "▁")).unicodeScalars)
            var best = [(score: Float, id: Int?, from: Int)](repeating: (-.infinity, nil, 0), count: c.count + 1)
            best[0].score = 0
            for i in c.indices {
                if best[i].score - 100 > best[i + 1].score { best[i + 1] = (best[i].score - 100, nil, i) }
                for n in 1...min(longest, c.count - i) {
                    if let p = known[String(String.UnicodeScalarView(c[i..<i + n]))], best[i].score + p.score > best[i + n].score { best[i + n] = (best[i].score + p.score, p.id, i) }
                }
            }
            var out: [Int] = [], at = c.count
            while at > 0 { if let id = best[at].id { out.append(id) }; at = best[at].from }
            return out.reversed()
        }

        /// It was taught on up to 50 bits at a time, so a long line is said in parts: whole sentences, or else up to a comma or a space.
        func parts(_ text: String) -> [String] {
            var out: [String] = [], now = ""
            func add(_ s: String) { if s.contains(where: { $0.isLetter || $0.isNumber }) { out.append(s.prefix(1).uppercased() + s.dropFirst()) } }
            func fits(_ s: String) -> Bool { ids(s).count <= 50 }
            func split(_ s: String, _ marks: [String]) -> [String] {
                guard !fits(s), let mark = marks.first else { return [s] }
                var bits: [String] = [], rest = s[...]
                while let r = rest.range(of: mark, options: .regularExpression) { bits.append(String(rest[..<r.upperBound])); rest = rest[r.upperBound...] }
                bits.append(String(rest))
                return bits.flatMap { split($0, Array(marks.dropFirst())) }
            }
            for s in split(text.trimmingCharacters(in: .whitespacesAndNewlines), ["[.!?]+ +", ", +", " +"]) {
                if !now.isEmpty, !fits(now + s) { add(now.trimmingCharacters(in: .whitespaces)); now = "" }
                now += s
            }
            add(now.trimmingCharacters(in: .whitespaces))
            return out
        }
    }
}
