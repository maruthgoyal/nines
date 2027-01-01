import CryptoKit
import XCTest
@testable import Coach

/// The coach's voice is made on the phone. Whatever goes wrong with it, the phone's own voice says the line, once.
@MainActor final class CoachMouthTests: XCTestCase {
    private final class Spare: Mouth {
        var said: [String] = []
        func say(_ text: String) async { said.append(text) }
        func hush() {}
    }
    private struct Broken: Error {}
    /// Silence, a fifth of a second for each piece.
    private final class Fake: Talker, @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []
        var asked: [String] { lock.withLock { lines } }
        var wait = 0.0, pieces = 2, breaksAfter = Int.max
        func say(_ text: String) -> AsyncThrowingStream<[Float], Error> {
            lock.withLock { lines.append(text) }
            let (wait, pieces, breaksAfter) = (wait, pieces, breaksAfter)
            return AsyncThrowingStream { out in
                let work = Task {
                    if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                    for i in 0..<pieces { if i == breaksAfter { return out.finish(throwing: Broken()) }; out.yield([Float](repeating: 0, count: 4800)) }
                    out.finish()
                }
                out.onTermination = { _ in work.cancel() }
            }
        }
    }
    private final class Loads: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        var count: Int { lock.withLock { n } }
        func add() { lock.withLock { n += 1 } }
    }
    private var spare: Spare!, fake: Fake!, loads: Loads!
    private var kept: Any?
    override func setUp() async throws { spare = Spare(); fake = Fake(); loads = Loads(); kept = UserDefaults.standard.object(forKey: "voiceReadyFor"); UserDefaults.standard.removeObject(forKey: "voiceReadyFor") }
    override func tearDown() async throws { UserDefaults.standard.set(kept, forKey: "voiceReadyFor") }

    private func mouth(loading: Double = 0, fails: Bool = false) -> CoachMouth {
        CoachMouth(spare: spare, voices: [{ [fake, loads] in
            loads!.add()
            if loading > 0 { try await Task.sleep(for: .seconds(loading)) }
            if fails { throw Broken() }
            return fake!
        }])
    }
    /// With a second voice behind the first, as in the app.
    private func two(_ second: Fake, loading: Double = 0, fails: Bool = false) -> CoachMouth {
        CoachMouth(spare: spare, voices: [{ [fake, loads] in
            loads!.add()
            if loading > 0 { try await Task.sleep(for: .seconds(loading)) }
            if fails { throw Broken() }
            return fake!
        }, { second }])
    }
    private func seconds(_ work: () async -> Void) async -> Double { let t = Date.now; await work(); return Date.now.timeIntervalSince(t) }
    private func until(_ what: () -> Bool) async { for _ in 0..<200 where !what() { try? await Task.sleep(for: .seconds(0.02)) } }

    func testTheCoachSaysItInWords() async {
        let m = mouth()
        await m.say("Rest over. Row. 10 reps at 62.5.")
        XCTAssertTrue(fake.asked.contains("Rest over. Row. ten reps at sixty-two point five."), "\(fake.asked)")
        XCTAssertEqual(spare.said, []); XCTAssertEqual(loads.count, 1)
    }

    /// The first load can take a minute. Only the first line waits a moment for it, and it's loaded once.
    func testThePhoneTalksWhileItLoads() async {
        let m = mouth(loading: 30)
        let first = await seconds { await m.say("Next, squats.") }
        XCTAssertGreaterThan(first, 1.3); XCTAssertLessThan(first, 3)
        let second = await seconds { await m.say("Last set.") }
        XCTAssertLessThan(second, 0.5)
        XCTAssertEqual(spare.said, ["Next, squats.", "Last set."]); XCTAssertEqual(loads.count, 1)
    }

    func testAModelThatDoesntLoad() async {
        let m = mouth(fails: true)
        await m.say("Next, squats."); await m.say("Last set.")
        XCTAssertEqual(spare.said, ["Next, squats.", "Last set."]); XCTAssertEqual(loads.count, 1, "It isn't tried again for every line")
    }

    func testALineThatStartsTooLate() async {
        fake.wait = 10
        let m = mouth()
        let took = await seconds { await m.say("Next, squats.") }
        XCTAssertEqual(spare.said, ["Next, squats."]); XCTAssertGreaterThan(took, 1.3); XCTAssertLessThan(took, 3)
        let next = await seconds { await m.say("Last set.") }
        XCTAssertEqual(spare.said.last, "Last set."); XCTAssertLessThan(next, 0.5, "The next line doesn't wait to find out")
    }

    func testTroubleBeforeAndAfterTheFirstSound() async {
        fake.breaksAfter = 0
        let m = mouth()
        await m.say("Next, squats.")
        XCTAssertEqual(spare.said, ["Next, squats."])
        fake.breaksAfter = 1
        await m.say("Last set.")
        XCTAssertEqual(spare.said, ["Next, squats."], "Half of it was heard, so it isn't said again")
    }

    func testTheSecondVoiceTalksWhenTheFirstDoesntLoad() async {
        let second = Fake(), m = two(second, fails: true)
        await m.say("Next, squats."); await m.say("Last set.")
        XCTAssertTrue(second.asked.contains("Next, squats.") && second.asked.contains("Last set."), "\(second.asked)")
        XCTAssertEqual(spare.said, []); XCTAssertEqual(loads.count, 1)
    }

    func testTheSecondVoiceTalksWhileTheFirstLoads() async {
        let second = Fake(), m = two(second, loading: 2.5)
        let first = await seconds { await m.say("Next, squats.") }
        XCTAssertEqual(spare.said, ["Next, squats."]); XCTAssertLessThan(first, 3)
        await until { m.talker != nil }
        await m.say("Last set.")
        XCTAssertTrue(second.asked.contains("Last set.")); XCTAssertEqual(spare.said.count, 1)
        await until { m.talker as? Fake === fake }
        await m.say("Good work.")
        XCTAssertTrue(fake.asked.contains("Good work.")); XCTAssertFalse(second.asked.contains("Good work."), "The better one is ready")
        XCTAssertEqual(loads.count, 1); XCTAssertEqual(spare.said.count, 1)
    }

    /// One that breaks is quick to say so, and the second voice says the same line. One that's late has used up the wait,
    /// so the phone says that line at once, and the second voice the next. Either way the first isn't kept in memory.
    func testTheSecondVoiceTalksWhenTheFirstBreaksOrIsLate() async {
        fake.breaksAfter = 0
        let second = Fake(), m = two(second)
        await m.say("Next, squats.")
        XCTAssertTrue(second.asked.contains("Next, squats.")); XCTAssertEqual(spare.said, [])
        XCTAssertTrue(m.talker as? Fake === second)

        fake.breaksAfter = .max; fake.wait = 10
        let third = Fake(), late = two(third)
        let took = await seconds { await late.say("Next, squats.") }
        XCTAssertEqual(spare.said, ["Next, squats."]); XCTAssertGreaterThan(took, 1.3); XCTAssertLessThan(took, 3)
        let next = await seconds { await late.say("Last set.") }
        XCTAssertLessThan(next, 1.2); XCTAssertTrue(third.asked.contains("Last set.")); XCTAssertEqual(spare.said.count, 1)
        XCTAssertTrue(late.talker as? Fake === third)
    }

    func testEverythingBreaks() async {
        fake.breaksAfter = 0
        let second = Fake(); second.breaksAfter = 0
        let m = two(second)
        await m.say("Next, squats."); await m.say("Last set.")
        XCTAssertEqual(spare.said, ["Next, squats.", "Last set."])
    }

    /// Made before they're needed. One that isn't ready is said by the phone, at once.
    func testTheLastFiveSeconds() async {
        let m = mouth()
        let early = await seconds { await m.say("5") }
        XCTAssertEqual(spare.said, ["5"]); XCTAssertLessThan(early, 0.5)
        await until { fake.asked.count == 5 }
        XCTAssertEqual(fake.asked, ["one.", "two.", "three.", "four.", "five."])
        try? await Task.sleep(for: .seconds(0.1))
        await m.say("4")
        XCTAssertEqual(spare.said, ["5"]); XCTAssertEqual(fake.asked.count, 5)
    }

    /// Cut off on purpose, the other voice doesn't start the line over.
    func testHushedMeansQuiet() async {
        fake.wait = 1
        let m = mouth()
        let talking = Task { await m.say("Next, squats.") }
        try? await Task.sleep(for: .seconds(0.3))
        m.hush(); await talking.value
        XCTAssertEqual(spare.said, [])
    }

    func testLetGoAfterwardsAndWhenMemoryIsLow() async {
        let m = mouth()
        m.prepare(); m.prepare()
        await until { m.talker != nil }
        XCTAssertNotNil(m.talker); XCTAssertEqual(loads.count, 1)
        m.letGo()
        XCTAssertNil(m.talker)
        await m.say("Next, squats.")
        XCTAssertEqual(loads.count, 2); XCTAssertEqual(spare.said, [])
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        await until { m.talker == nil }
        XCTAssertNil(m.talker)
        await m.say("Last set.")
        XCTAssertEqual(spare.said, ["Last set."]); XCTAssertEqual(loads.count, 2, "Not straight back into memory")
    }

    /// Once for each version of the app, and nothing stays in memory.
    func testWarmingUp() async {
        let m = mouth()
        m.warmUp()
        await until { UserDefaults.standard.string(forKey: "voiceReadyFor") != nil }
        XCTAssertNil(m.talker); XCTAssertEqual(loads.count, 1)
        m.warmUp()
        try? await Task.sleep(for: .seconds(0.1))
        XCTAssertEqual(loads.count, 1)
    }

    /// The real one, from the files in the app. Nothing is played.
    func testPhononMakesSound() async throws {
        let phonon = try await Phonon()
        func length(_ s: String) async throws -> Double {
            var all: [Float] = []
            for try await piece in phonon.say(s) { all += piece }
            XCTAssertGreaterThan(all.map(abs).max() ?? 0, 0.05, "It's silent")
            XCTAssertLessThanOrEqual(all.map(abs).max() ?? 0, 1.5)
            return Double(all.count) / 24_000
        }
        let short = try await length("Last set.")
        XCTAssertGreaterThan(short, 0.4); XCTAssertLessThan(short, 2.5)
        // Longer than it can say in one go.
        let step = "Heat the oven to four hundred degrees, line a tray with paper, and spread the potatoes out so that none of them touch. Turn them over once they're golden underneath, and put them back in for the rest of the time. Take them out when a knife goes in without a push, then salt them while they're hot. Leave them alone for five minutes, because they get crisp as they cool."
        let long = try await length(step)
        XCTAssertGreaterThan(long, 14); XCTAssertLessThan(long, 40)
    }

    func testKokoroMakesSound() async throws {
        let before = Self.memory(), started = Date.now
        let kokoro = try await Kokoro()
        print("KOKORO loaded in \(Date.now.timeIntervalSince(started)) s, memory \(Self.memory() - before) MB")
        func length(_ s: String) async throws -> Double {
            var all: [Float] = [], first: Double?
            let t = Date.now
            for try await piece in kokoro.say(Aloud.words(s)) { first = first ?? Date.now.timeIntervalSince(t); all += piece }
            print("KOKORO first sound after \(first ?? 0) s, memory \(Self.memory() - before) MB")
            XCTAssertGreaterThan(all.map(abs).max() ?? 0, 0.05, "It's silent"); XCTAssertLessThanOrEqual(all.map(abs).max() ?? 0, 1.5)
            return Double(all.count) / 24_000
        }
        for n in 1...5 { let s = try await length("\(n)"); XCTAssertGreaterThan(s, 0.2, "\(n)"); XCTAssertLessThan(s, 1, "\(n) has to fit in its second") }
        let short = try await length("Last set.")
        XCTAssertGreaterThan(short, 0.4); XCTAssertLessThan(short, 2)
        let line = try await length("Rest over. Back squat. 8 reps at 155, with 45 and 10 on each side.")
        XCTAssertGreaterThan(line, 4); XCTAssertLessThan(line, 9)
        for try await piece in kokoro.say("…") { XCTAssertEqual(piece, [], "There's nothing to say") }
    }
    private static func memory() -> Int {
        var info = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4)
        _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
        return Int(info.phys_footprint) / 1_000_000
    }

    func testKokoroSaysItInParts() {
        XCTAssertEqual(Kokoro.parts("Rest over. Row. ten reps at sixty-two point five."), ["Rest over.", "Row.", "ten reps at sixty-two point five."])
        XCTAssertEqual(Kokoro.parts(" . "), []); XCTAssertEqual(Kokoro.parts("Last set."), ["Last set."])
        let step = "Heat the oven to four hundred degrees, line a tray with paper, and spread the potatoes out so that none of them touch each other. Wait."
        XCTAssertEqual(Kokoro.parts(step).joined(separator: " "), step); XCTAssertEqual(Kokoro.parts(step).count, 3)
        let endless = String(repeating: "and stir ", count: 80).trimmingCharacters(in: .whitespaces)
        XCTAssertEqual(Kokoro.parts(endless).joined(separator: " "), endless)
        for p in Kokoro.parts(endless) { XCTAssertLessThanOrEqual(p.count, 161) }
    }

    /// Every exercise in the app is in the dictionary, with nothing left to guess.
    func testHowWordsSound() throws {
        let p = try Phonemes(folder: Kokoro.folder)
        for (text, sounds) in [
            ("Romanian deadlift, 10 reps at 62.5.", "ɹOmˈAniən dˈɛdlˌɪft, tˈɛn ɹˈɛps æt sˈɪkstitˈu pˈYnt fˈIv."), ("RPE 8", "ˈɑɹ pˈi ˈi ˈAt."), ("Pallof press", "pˈælˌɔf pɹˈɛs."),
            ("The egg, the rice", "ði ˈɛɡ, ðə ɹˈIs."), ("Sautéed", "sɔtˈAd."), ("BCAA", "bˌisˌiˌAˈA."),
        ] { XCTAssertEqual(p.sounds(Aloud.words(text)).filter { !"ˈˌ".contains($0) }, sounds.filter { !"ˈˌ".contains($0) }, text) }
        for m in MovementLibrary.all { for name in [m.name] + m.aliases { for w in Aloud.words(name).split(whereSeparator: { !$0.isLetter && $0 != "-" && $0 != "'" }) { XCTAssertFalse(p.isGuessed(String(w)), "\(w) in \(name)") } } }
        // One nobody wrote down.
        XCTAssertTrue(p.isGuessed("plumbus")); XCTAssertFalse(p.sounds("plumbus").isEmpty)
    }

    /// An older checkout could still have the voice before its pace was set. Tools/get-voice.sh puts that right.
    func testTheVoicesAreTheRightOnes() throws {
        for folder in [Kokoro.folder, Phonon.folder] {
            let list = try String(contentsOf: folder.appending(path: "files.sha256"), encoding: .utf8).split(separator: "\n").map { $0.split(separator: " ") }
            XCTAssertGreaterThan(list.count, 10)
            for f in list {
                let sum = SHA256.hash(data: try Data(contentsOf: folder.appending(path: String(f[1])))).map { String(format: "%02x", $0) }.joined()
                XCTAssertEqual(sum, String(f[0]), "\(f[1]): run Tools/get-voice.sh")
            }
        }
    }

    func testLongLinesAreSaidInParts() throws {
        let pieces = Phonon.Pieces(try Data(contentsOf: Phonon.folder.appending(path: "constants_bin/tokenizer.model")))
        XCTAssertEqual(pieces.parts("Last set."), ["Last set."]); XCTAssertEqual(pieces.parts(" . "), [])
        XCTAssertEqual(pieces.ids("Last set."), pieces.ids("Last set.🏋️"), "What it can't say is left out")
        let sentence = "Chop the onions and the garlic, then warm them in a wide pan until they smell sweet."
        let long = Array(repeating: sentence, count: 6).joined(separator: " ")
        let parts = pieces.parts(long)
        XCTAssertGreaterThan(parts.count, 1); XCTAssertEqual(parts.joined(separator: " "), long)
        let endless = String(repeating: "and stir ", count: 80)
        XCTAssertEqual(pieces.parts(endless).joined(separator: " ").lowercased(), endless.trimmingCharacters(in: .whitespaces))
        for p in parts + pieces.parts(endless) { XCTAssertLessThanOrEqual(pieces.ids(p).count, 50) }
    }
}
