import XCTest
@testable import Coach

/// The file for the new Nines, and keeping this one quiet afterwards.
@MainActor
final class MoveOutTests: XCTestCase {
    private var folder: URL!
    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "move-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appending(path: "in"), withIntermediateDirectories: true)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder); RemindersOff.since = nil }

    /// Somebody with a whole plan and weeks of history, and two files.
    private func someone() async throws -> Store {
        let store = Store(records: try RecordStore(name: nil), isDemo: true)
        store.updateProfile { $0.name = "Sam"; $0.onboarded = true; $0.committed = true }
        _ = await Toolbox(store: store, services: ToolServices(open: { _ in })).call("set_plan", DemoData.plan)
        DemoData.seedHistory(store); store.updatePrefs { $0.sounds = false }
        store.saveCheckIn(CheckIn(at: .now + 3600, message: "Shoes on"))
        try Data((0..<70_000).map { UInt8(truncatingIfNeeded: $0 &* 31) }).write(to: folder.appending(path: "in/photo"))
        try Data("line one\nline two\n".utf8).write(to: folder.appending(path: "in/bloods"))
        try Data("not ours".utf8).write(to: folder.appending(path: "in/.hidden"))
        return store
    }
    private var file: URL { folder.appending(path: "Nines.ninesmove") }
    private func make(_ s: Store) async throws { try await MoveOut.make(s.records, files: folder.appending(path: "in"), to: file) }
    private func read() throws -> Move.Contents { try Move.read(file, into: folder.appending(path: "out")) }

    func testTheSameRowsAndFilesComeOut() async throws {
        let s = try await someone()
        try await make(s)
        let c = try read(), want = try s.records.toMove()
        XCTAssertEqual(c.rows, want)
        for k in ["profile", "prefs", "plan", "entry", "session", "food", "checkIn", "chat"] { XCTAssertGreaterThan(c.count(k), 0, k) }
        XCTAssertEqual(Set(c.files.map(\.lastPathComponent)), ["photo", "bloods"], "Hidden files would make the other side refuse all of it")
        for f in c.files { XCTAssertEqual(try Data(contentsOf: f), try Data(contentsOf: folder.appending(path: "in/" + f.lastPathComponent))) }
    }

    func testAChangeThatWasNotSavedYetGoesAlong() async throws {
        let s = try await someone(), context = s.records.container.mainContext
        context.insert(Record(kind: "measurement", key: "late", order: 1, payload: Data("{}".utf8)))
        XCTAssertTrue(context.hasChanges)
        try await make(s)
        XCTAssertFalse(context.hasChanges)
        XCTAssertTrue(try read().rows.contains { $0.key == "late" })
    }

    func testWorkingNotesTheKeyAndTheMacStayBehind() async throws {
        let s = try await someone(), key = "sk-ant-made-up-for-testing-0000", mac = "made-up-mac.made-up-tailnet.ts.net"
        for k in ["wire", "thread", "queue", "unreadable"] { s.records.container.mainContext.insert(Record(kind: k, key: "x", order: 0, payload: Data("stays-behind-\(k)".utf8))) }
        XCTAssertTrue(Keychain.setClaudeKey(key)); CoachServer.host = mac; RemindersOff.since = .now
        defer { _ = Keychain.setClaudeKey(nil); CoachServer.forget() }
        XCTAssertEqual(CoachServer.host, mac)
        try await make(s)
        let all = try Data(contentsOf: file)
        for t in [key, "sk-ant", mac, "ts.net", "stays-behind", "remindersOff"] { XCTAssertNil(all.range(of: Data(t.utf8)), "\(t) is in the file") }
        XCTAssertTrue(try read().rows.allSatisfy { !Move.staysBehind.contains($0.kind) })
    }

    func testAFileThatWasCutOffIsRefused() async throws {
        try await make(try await someone())
        let all = try Data(contentsOf: file), cut = folder.appending(path: "cut")
        for n in [0, 5, 13, 400, all.count / 2, all.count - 30, all.count - 1] {
            try all.prefix(n).write(to: cut)
            XCTAssertThrowsError(try Move.read(cut, into: folder.appending(path: "out")), "\(n) of \(all.count) bytes")
        }
    }

    func testAFailureLeavesNoHalfFileAndSaysWhy() async throws {
        let s = try await someone()
        do { try await MoveOut.make(s.records, files: folder.appending(path: "missing"), to: file); XCTFail("There's nothing to read") } catch { XCTAssertTrue(MoveOut.problem(error).hasPrefix("The file couldn't be made")) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let full = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC)), wrapped = NSError(domain: NSCocoaErrorDomain, code: 512, userInfo: [NSUnderlyingErrorKey: full])
        for e in [full, wrapped, NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)] { XCTAssertTrue(MoveOut.problem(e).contains("free space")) }
    }

    // MARK: Reminders

    func testNoCheckInsWhileOffAndAllOfThemBackAfter() async {
        let center = ReminderTests.Center(), r = Reminders(alerts: center)
        var off = false
        r.isOff = { off }
        let all = [CheckIn(at: .now + 3600, message: "Shoes on"), CheckIn(at: .now + 7200, message: "Slept?", repeatDays: 1)]
        r.sync(all); await r.settle()
        let before = Set(center.booked.keys)
        XCTAssertEqual(before.count, 7)
        off = true
        r.sync(all); r.post("Morning"); await r.settle()
        XCTAssertTrue(center.booked.isEmpty, "\(center.booked.keys)")
        // Timers aren't reminders.
        var s = Session(workout: Workout(id: "w", title: "W", blocks: [Block(title: "Main", role: "main", exercises: [Exercise(name: "Squat", sets: [WorkSet(reps: 5), WorkSet(reps: 5)])])]), day: .today)
        s.startRest(seconds: 90)
        r.syncTimer(s); await r.settle()
        XCTAssertEqual(Set(center.booked.keys), ["timer"])
        r.syncTimer(nil); await r.settle()
        off = false
        r.sync(all); await r.settle()
        XCTAssertEqual(Set(center.booked.keys), before)
    }

    func testTheMacIsAskedNotToTextFirst() throws {
        let s = Store(records: try RecordStore(name: nil))
        s.updateProfile { $0.onboarded = true }
        s.updatePrefs { $0.proactive = true; $0.notifications = true }
        func wanted(_ off: Bool) -> Bool? { MacLink.letter(s, used: .now, token: "ab", have: [], off: off)["wanted"]?.bool }
        XCTAssertEqual(wanted(false), true); XCTAssertEqual(wanted(true), false); XCTAssertTrue(s.prefs.proactive, "Their own choice stays as it was")
    }

    func testTheSwitchIsKeptOutsideTheSavedRecords() async throws {
        let app = AppModel(), before = try app.store.records.toMove()
        app.stopReminders(true)
        XCTAssertNotNil(AppModel().remindersOff, "It's still off after a restart")
        XCTAssertEqual(try app.store.records.toMove(), before)
        app.stopReminders(false)
        XCTAssertNil(AppModel().remindersOff)
    }

    /// Set MOVE_SAMPLE to a path to leave a file made of the demo's data there.
    func testASampleCanBeLeft() async throws {
        guard let path = ProcessInfo.processInfo.environment["MOVE_SAMPLE"] else { return }
        let s = try await someone(), size = CGSize(width: 900, height: 700)
        for n in ["photo", "bloods"] { try FileManager.default.removeItem(at: folder.appending(path: "in/" + n)) }
        // A made-up plate: a photo someone sent the coach, that still has to show on the other side.
        let plate = UIGraphicsImageRenderer(size: size).jpegData(withCompressionQuality: 0.8) { c in
            UIColor(red: 0.83, green: 0.75, blue: 0.62, alpha: 1).setFill(); c.fill(.init(origin: .zero, size: size))
            for (r, color) in [(300.0, UIColor.white), (240, .systemGray6), (120, .systemOrange)] { color.setFill(); c.cgContext.fillEllipse(in: .init(x: 450 - r, y: 350 - r, width: r * 2, height: r * 2)) }
        }
        let a = Attachment(kind: .image, name: "Lunch.jpg", mime: "image/jpeg")
        try plate.write(to: folder.appending(path: "in/" + a.id))
        s.appendChat(ChatMessage(role: .user, text: "My lunch today", attachments: [a]))
        try await make(s)
        try? FileManager.default.removeItem(atPath: path)
        try FileManager.default.copyItem(atPath: file.path, toPath: path)
    }
}
