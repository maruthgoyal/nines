import XCTest
@testable import Coach

/// Taking everything from the personal app to the public one, in a file.
@MainActor
final class MoveTests: XCTestCase {
    private var dir = URL.temporaryDirectory

    override func setUp() async throws {
        dir = URL.temporaryDirectory.appending(path: "move-\(newID())")
        try FileManager.default.createDirectory(at: dir.appending(path: "from"), withIntermediateDirectories: true)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    /// A set-up person with a long history, as the personal app keeps it.
    private func someone() async throws -> Store {
        let s = Store(records: try RecordStore(name: nil))
        s.updateProfile { $0.name = "Robin"; $0.onboarded = true; $0.committed = true }
        s.updatePrefs { $0.healthConnected = true }
        _ = await Toolbox(store: s, services: ToolServices(open: { _ in })).call("set_plan", DemoData.plan)
        for i in 0..<300 { s.appendChat(ChatMessage(role: i % 2 == 0 ? .user : .coach, text: "message \(i)\n\"<&é💪")) }
        s.records.put(.wire, key: "t-0", ["private": "working notes"])
        return s
    }
    private func file(_ s: Store, _ photos: [String: Data] = [:]) throws -> URL {
        let files = try photos.map { name, d in let u = dir.appending(path: "from/\(name)"); try d.write(to: u); return u }
        let url = dir.appending(path: "Nines.\(Move.ending)")
        try Move.write(s.records.toMove(), files: files, to: url)
        return url
    }

    func testEverythingComesAlongAndIsBackedUp() async throws {
        let old = try await someone(), photo = Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0 &* 7) })
        let got = try Move.read(file(old, ["photo-1": photo, "empty": Data()]), into: dir.appending(path: "to"))
        XCTAssertEqual(got.rows, try old.records.toMove())
        XCTAssertFalse(got.rows.contains { $0.kind == "wire" }, "the coach's working notes stay behind")
        XCTAssertEqual(Set(got.files.map(\.lastPathComponent)), ["photo-1", "empty"])
        XCTAssertEqual(try Data(contentsOf: got.files.first { $0.lastPathComponent == "photo-1" }!), photo)

        let r = try RecordStore(name: nil), here = Store(records: r)
        r.isBackedUp = true
        here.updateProfile { $0.name = "Someone else" }
        here.appendChat(ChatMessage(id: "gone", role: .user, text: "Not in the file"))
        r.put(.wire, key: "old-0", ["private": "about someone else"])
        try r.sent(r.outgoing())
        try r.replaceAll(with: got.rows)

        let new = Store(records: r), kept = Store(records: old.records)
        XCTAssertEqual(new.profile, kept.profile); XCTAssertEqual(new.prefs, kept.prefs); XCTAssertEqual(new.plan, kept.plan)
        XCTAssertEqual(new.chat, kept.chat); XCTAssertEqual(new.chat.count, 300)
        XCTAssertNil(new.readProblem)
        XCTAssertTrue(r.all(.wire, as: JSON.self).isEmpty)
        XCTAssertEqual(r.waiting, got.rows.count + 1, "everything new, and the one that went")
        XCTAssertTrue(try r.outgoing().contains { $0.key == "gone" && $0.payload == nil })
    }

    /// The days they already had are part of their quilt, on a phone that only got the app today.
    func testTheQuiltStartsWhereItDidBeforeTheMove() async throws {
        let first = Day.today.adding(-10), old = try await someone()
        old.changePlan(reason: "test") { $0.commitments = [Commitment(id: "walk", title: "Walk", kind: "habit", phases: [.init(from: first, schedule: .weekdays(Set(1...7)))])]; $0.sessions = nil }
        old.log("walk", on: first, .kept)
        let r = try RecordStore(name: nil)
        XCTAssertNil(Store(records: r).quiltStart(), "nothing here yet")
        try r.replaceAll(with: Move.read(file(old), into: dir.appending(path: "to")).rows)
        XCTAssertEqual(Store(records: r).quiltStart(), first)
    }

    func testABrokenFileChangesNothing() async throws {
        let url = try file(await someone(), ["photo-1": Data(repeating: 1, count: 5000)]), whole = try Data(contentsOf: url)
        func refuses(_ d: Data, _ why: String, line: UInt = #line) throws {
            let u = dir.appending(path: "broken"); try d.write(to: u)
            XCTAssertThrowsError(try Move.read(u, into: dir.appending(path: "to")), why, line: line)
        }
        for cut in [0, 5, 13, 40, whole.count / 2, whole.count - 1] { try refuses(whole.prefix(cut), "cut off at \(cut)") }
        try refuses(whole + Data("more".utf8), "something after the end")
        try refuses(Data("hello\n".utf8), "another kind of file")
        let first = Data("Nines move 1\n".utf8), last = Data("{\"count\":1}\n".utf8)
        for name in ["../out", ".hidden", ""] { try refuses(first + Data("{\"file\":\"\(name)\",\"size\":1}\nx".utf8) + last, "a file outside the folder: \(name)") }
        for size in ["-1", "99999999", "9223372036854775807"] { try refuses(first + Data("{\"kind\":\"chat\",\"key\":\"a\",\"size\":\(size)}\nx".utf8) + last, "size \(size)") }
    }
}
