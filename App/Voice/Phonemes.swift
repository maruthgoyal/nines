import CoreML

/// How English words sound, in the signs Kokoro reads. The dictionary is Misaki's (Apache-2.0), which Kokoro was taught with.
/// What it doesn't have, like a dish from a recipe, a very small model by Peter Reid (Apache-2.0) works out from the spelling.
struct Phonemes {
    private let known: [String: String], beforeStop: [String: String]
    private let guess: Guess?

    init(folder: URL) throws {
        let all = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appending(path: "us_gold.json"))) as? [String: Any] ?? [:]
        var known: [String: String] = [:], beforeStop: [String: String] = [:]
        known.reserveCapacity(all.count)
        for (word, v) in all {
            if let s = v as? String { known[word] = s; continue }
            guard let ways = v as? [String: Any] else { continue }
            known[word] = ways["DEFAULT"] as? String
            beforeStop[word] = ways["None"] as? String
        }
        for (word, s) in Self.ours { known[word] = s; beforeStop[word] = nil }
        self.known = known; self.beforeStop = beforeStop
        guess = try? Guess(folder: folder)
    }

    /// Words the dictionary lacks, or has for another meaning than the one in a gym or a kitchen.
    static let ours = [
        "arnold": "ˈɑɹnəld", "bodyweight": "bˈɑdiwˌAt", "chinup": "ʧˈɪnˌʌp", "codman": "kˈɑdmən", "cooldown": "kˈuldˌWn", "deadbug": "dˈɛdbˌʌɡ", "deadlift": "dˈɛdlˌɪft",
        "flye": "flˈI", "pal-off": "pˈælˌɔf", "pulldown": "pˈʊldˌWn", "pullup": "pˈʊlˌʌp", "pushdown": "pˈʊʃdˌWn", "pushup": "pˈʊʃˌʌp", "skullcrusher": "skˈʌlkɹˌʌʃəɹ", "tricep": "tɹˈIsˌɛp", "warmup": "wˈɔɹmˌʌp",
        "broccoli": "bɹˈɑkəli", "go-choo-jahng": "ɡˌOʧˈuʤˌɑŋ", "tear": "tˈɛɹ",
        "amrap": "ˈæmɹˌæp", "emom": "ˈimˌɑm", "hiit": "hˈɪt",
        "acai": "ˌɑsˌɑˈi", "banh": "bˈɑn", "chana": "ʧˈʌnə", "creme": "kɹˈɛm", "fraiche": "fɹˈɛʃ", "furikake": "fˌʊɹikˈɑkA", "gallo": "ɡˈIO", "idli": "ˈɪdli", "paneer": "pənˈɪɹ", "saute": "sɔtˈA",
    ]

    func sounds(_ text: String) -> String {
        // Words, and the marks that are a pause.
        var bits: [(text: String, isWord: Bool)] = []
        for c in text {
            let isWord = c.isLetter || c == "'" || c == "-"
            if isWord, let last = bits.last, last.isWord { bits[bits.count - 1].text.append(c) } else { bits.append((String(c), isWord)) }
        }
        var out = ""
        for (i, b) in bits.enumerated() {
            guard b.isWord else { if ".,!?;:".contains(b.text) { out += b.text } else if out.last != " ", !out.isEmpty { out += " " }; continue }
            let next = bits[(i + 1)...].first { $0.text != " " }
            out += word(b.text.trimmingCharacters(in: CharacterSet(charactersIn: "-'")), next: next.flatMap { $0.isWord ? $0.text : nil })
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    private func word(_ w: String, next: String?) -> String {
        guard !w.isEmpty else { return "" }
        let low = w.lowercased(), vowel = next.map { self.plain($0).first { !"ˈˌ".contains($0) }.map { "AIOQWYaiuæɑɒɔəɛɜɪʊʌᵻ".contains($0) } ?? false }
        switch low {
        // The letter in "A M", or the small word.
        case "a": return w == "A" && next.map { $0.count == 1 && $0 == $0.uppercased() } ?? true ? "ˈA" : "ɐ"
        case "an": return "ɐn"
        case "the": return vowel == true ? "ði" : "ðə"
        case "to": return vowel == nil ? "tu" : vowel! ? "tʊ" : "tə"
        case "in": return vowel == nil ? "ˈɪn" : "ɪn"
        default: break
        }
        if next == nil, let s = beforeStop[low] { return s }
        return plain(w)
    }

    private func plain(_ w: String) -> String {
        let low = w.lowercased()
        if w.count == 1 { return known[w.uppercased()] ?? "" }
        if let s = whole(low) { return s }
        if low.contains("-") { return low.split(separator: "-").map { plain(String($0)) }.joined() }
        // Short ones in capitals are spelled out: "BCAA".
        if w.count < 6, w == w.uppercased() { return w.compactMap { known[String($0)] }.joined() }
        return guess?(low) ?? w.uppercased().compactMap { known[String($0)] }.joined()
    }

    /// From the dictionary, with the usual endings taken off first if need be.
    private func whole(_ w: String) -> String? {
        func find(_ s: some StringProtocol) -> String? { s.count < 2 ? nil : known[String(s)] ?? known[s.capitalized] }
        if let s = find(w) { return s }
        if w.hasSuffix("s'") { return whole(String(w.dropLast())) }
        if w.hasSuffix("s"), !w.hasSuffix("ss") {
            let stem = find(w.dropLast()) ?? (w.hasSuffix("'s") || w.hasSuffix("es") ? find(w.dropLast(2)) : nil) ?? (w.hasSuffix("ies") ? find(w.dropLast(3) + "y") : nil) ?? (w.hasSuffix("'s") ? whole(String(w.dropLast(2))) : nil)
            if let stem, let end = stem.last { return stem + ("ptkfθ".contains(end) ? "s" : "szʃʒʧʤ".contains(end) ? "ᵻz" : "z") }
        }
        func doubled(_ stem: Substring) -> String? { stem.count > 2 && stem.last == stem.dropLast().last ? find(stem.dropLast()) : nil }
        /// A t between vowels is soft: "waited".
        func soft(_ s: String) -> String { s.count > 1 && s.last == "t" && "AIOWYiuæɑəɛɪɹʊʌ".contains(s.dropLast().last!) ? s.dropLast() + "ɾ" : s }
        if w.hasSuffix("ed"), let stem = find(w.dropLast()) ?? find(w.dropLast(2)) ?? doubled(w.dropLast(2)) ?? (w.hasSuffix("ied") ? find(w.dropLast(3) + "y") : nil), let end = stem.last {
            return "td".contains(end) ? soft(stem) + "ᵻd" : stem + ("pkfθʃsʧ".contains(end) ? "t" : "d")
        }
        if w.hasSuffix("ing"), w.count > 5, let stem = find(w.dropLast(3)) ?? find(w.dropLast(3) + "e") ?? doubled(w.dropLast(3)) { return soft(stem) + "ɪŋ" }
        return nil
    }

    /// For the tests: whether a word needed working out.
    func isGuessed(_ w: String) -> Bool { let low = w.lowercased(); return w.count > 1 && whole(low) == nil && !(low.contains("-") && low.split(separator: "-").allSatisfy { !isGuessed(String($0)) }) && !(w.count < 6 && w == w.uppercased()) }

    /// Spelling in, sounds out, one sign at a time.
    private struct Guess {
        private let reader, writer: MLModel
        private let letters: [String: Int], signs: [String: String]

        init(folder: URL) throws {
            let c = MLModelConfiguration()
            c.computeUnits = .cpuOnly
            reader = try MLModel(contentsOf: folder.appending(path: "G2PEncoder.mlmodelc"), configuration: c)
            writer = try MLModel(contentsOf: folder.appending(path: "G2PDecoder.mlmodelc"), configuration: c)
            let v = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appending(path: "g2p_vocab.json"))) as? [String: Any]
            letters = v?["grapheme_to_id"] as? [String: Int] ?? [:]; signs = v?["id_to_phoneme"] as? [String: String] ?? [:]
        }

        func callAsFunction(_ word: String) -> String? {
            let ids = [1] + word.prefix(40).map { Int32(letters[String($0)] ?? 3) } + [2]
            func array(_ shape: [Int], _ v: [Int32]) -> MLMultiArray { MLMultiArray(MLShapedArray(scalars: v, shape: shape)) }
            guard let read = try? reader.prediction(from: MLDictionaryFeatureProvider(dictionary: ["input_ids": array([1, ids.count], ids)])).featureValue(for: "encoder_hidden_states")?.multiArrayValue else { return nil }
            let hidden = MLMultiArray(MLShapedArray<Float>(converting: read))
            var out: [Int32] = [1]
            while out.count < 60 {
                let n = out.count, mask = (0..<n * n).map { $0 % n > $0 / n ? Float(-1e4) : 0 }
                let given: [String: Any] = ["decoder_input_ids": array([1, n], out), "encoder_hidden_states": hidden, "position_ids": array([1, n], (0..<n).map { Int32($0 + 2) }), "causal_mask": MLMultiArray(MLShapedArray(scalars: mask, shape: [1, n, n]))]
                guard let o = try? writer.prediction(from: MLDictionaryFeatureProvider(dictionary: given)).featureValue(for: "logits")?.multiArrayValue else { return nil }
                let last = MLShapedArray<Float>(converting: o)[0][n - 1].scalars
                guard let best = last.indices.max(by: { last[$0] < last[$1] }), best != 2 else { break }
                out.append(Int32(best))
            }
            let s = out.filter { $0 > 3 }.compactMap { signs["\($0)"] }.joined()
            return s.isEmpty ? nil : s
        }
    }
}
