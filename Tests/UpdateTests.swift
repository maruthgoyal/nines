import SwiftData
import XCTest
@testable import Coach

/// Opens stores that older versions of the app really wrote, so an update can't lose what someone saved.
/// All of it is made up. When a new version ships, add a store it wrote; docs/TESTING.md says how.
@MainActor
final class UpdateTests: XCTestCase {
    /// How much each one holds, and the day it was written on.
    private static let saved: [(name: String, day: Day, counts: [String: Int])] = [
        ("saved-by-4e3411b", Day("2026-12-23")!, ["chat": 164, "checkIn": 2, "entry": 31, "food": 13, "honestDay": 1, "measurement": 10, "plan": 1, "planVersion": 8, "prefs": 1, "profile": 1, "session": 3, "thread": 1, "wire": 34]),
        ("saved-by-c117bc8", Day("2026-12-23")!, ["chat": 168, "checkIn": 2, "entry": 30, "food": 5, "honestDay": 1, "measurement": 5, "plan": 1, "planVersion": 5, "prefs": 1, "profile": 1, "session": 2, "thread": 1, "wire": 38]),
    ]
    private var copies: [String] = []
    /// SwiftData's records die with their container, so what's been read from stays open until the test is over.
    private var open: [RecordStore] = []

    override func tearDown() async throws {
        open = []
        for c in copies { for e in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(at: file(c, e)) } }
        UserDefaults.standard.removeObject(forKey: "seen-unreadable" + Sandbox.suffix)
    }

    private func file(_ name: String, _ end: String = "") -> URL { URL.applicationSupportDirectory.appending(path: "\(name).store\(end)") }
    /// A fresh copy of a saved store, by the name to open it with.
    private func copy(_ name: String) throws -> String {
        let from = Bundle(for: Self.self).url(forResource: name, withExtension: "store") ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/\(name).store")
        let to = "update-\(newID())"
        try FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: from, to: file(to))
        copies.append(to)
        return to
    }
    private func rows(_ r: RecordStore) throws -> [Record] { open.append(r); return try r.container.mainContext.fetch(FetchDescriptor<Record>()) }
    /// Every record as it is on disk, by kind and key.
    private func disk(_ name: String) throws -> [String: Data] {
        Dictionary(uniqueKeysWithValues: try rows(RecordStore(name: name)).map { ("\($0.kind)/\($0.key)", $0.payload) })
    }

    /// What's new starts where it should for someone who had the app before.
    func testNewSettingsStartWellForPeopleWhoHadTheApp() throws {
        for s in Self.saved {
            let r = try rows(RecordStore(name: copy(s.name)))
            func one<T: Decodable>(_ k: RecordStore.Kind) throws -> T { try JSON.decoder.decode(T.self, from: XCTUnwrap(r.first { $0.kind == k.rawValue }).payload) }
            let p: Profile = try one(.profile), prefs: Prefs = try one(.prefs)
            XCTAssertTrue(p.committed)
            XCTAssertNil(p.toured, "they're asked once about the practice run")
            XCTAssertTrue(prefs.playsMessageSound)
        }
    }

    // MARK: Older versions

    func testEveryFieldAnOlderVersionSavedIsStillUnderstood() throws {
        /// Reading a record and writing it again may add fields. It may not lose or change one.
        func lost(_ old: JSON, _ new: JSON?, _ path: String) -> [String] {
            guard let new else { return [path] }
            if case .object(let o) = old { return o.flatMap { lost($0.value, new[$0.key], path + "." + $0.key) } }
            if case .array(let o) = old, let n = new.array, n.count == o.count { return zip(o, n).enumerated().flatMap { lost($1.0, $1.1, path + "[\($0)]") } }
            // Dates are cut to the millisecond when they're written, so the last digit can drop by one.
            if let a = old.string.flatMap(Dates.parse), let b = new.string.flatMap(Dates.parse), abs(a.timeIntervalSince(b)) < 0.002 { return [] }
            return old == new ? [] : ["\(path): \(old.text) became \(new.text)"]
        }
        func again<T: Codable>(_ type: T.Type, _ d: Data) throws -> Data { try JSON.encoder.encode(JSON.decoder.decode(T.self, from: d)) }
        for s in Self.saved {
            for r in try rows(RecordStore(name: copy(s.name))) {
                let d = r.payload, new: Data
                switch RecordStore.Kind(rawValue: r.kind) {
                case .profile: new = try again(Profile.self, d)
                case .prefs: new = try again(Prefs.self, d)
                case .plan: new = try again(Plan.self, d)
                case .planVersion: new = try again(PlanVersion.self, d)
                case .mealPlan: new = try again(MealPlan.self, d)
                case .entry: new = try again(LogEntry.self, d)
                case .honestDay: new = try again(HonestDay.self, d)
                case .session: new = try again(Session.self, d)
                case .food: new = try again(FoodEntry.self, d)
                case .measurement: new = try again(Coach.Measurement.self, d)
                case .checkIn: new = try again(CheckIn.self, d)
                case .chat: new = try again(ChatMessage.self, d)
                case .wire: new = try again(CoachEngine.WireRow.self, d)
                case .queue: new = try again([CoachEngine.Turn].self, d)
                case .drill: new = try again(Drill.self, d)
                case .milestone: new = try again(Milestone.self, d)
                case .thread: continue   // starts over by itself when the prompt or the tools change
                case .unreadable, .outbox, .rev, nil: XCTFail("\(s.name) has a \(r.kind)"); continue
                }
                XCTAssertEqual(lost(try JSON(parsing: d), try JSON(parsing: new), "\(r.kind)/\(r.key)"), [], s.name)
            }
        }
    }

    func testAnOlderStoreOpensWithEverythingInIt() throws {
        for s in Self.saved {
            let name = try copy(s.name), before = try disk(name), then = s.day
            XCTAssertEqual(Dictionary(grouping: before.keys) { String($0.prefix { $0 != "/" }) }.mapValues(\.count), s.counts, s.name)
            let store = Store(records: try RecordStore(name: name))
            XCTAssertNil(store.readProblem, s.name); XCTAssertNil(store.saveError, s.name)
            XCTAssertEqual([store.chat.count, store.entries.count, store.sessions.count, store.foods.count, store.planVersions.count, store.checkIns.count, store.measurements.count, store.honestDays.count],
                           ["chat", "entry", "session", "food", "planVersion", "checkIn", "measurement", "honestDay"].map { s.counts[$0]! }, s.name)

            XCTAssertEqual(store.profile.name, "Sam"); XCTAssertTrue(store.profile.onboarded && store.profile.committed)
            XCTAssertEqual(store.profile.goals.map(\.title), ["Get stronger", "Sleep more"]); XCTAssertEqual(store.profile.reliabilityTarget, 0.85)
            XCTAssertTrue(store.profile.facts.contains { $0.text.contains("Bad knee") })
            XCTAssertTrue(store.prefs.notifications); XCTAssertFalse(store.prefs.sounds); XCTAssertFalse(store.prefs.proactive)

            // The plan, with one change that starts later and a pause that hasn't begun.
            XCTAssertEqual(store.commitment("protein")?.cloth, .pink); XCTAssertEqual(store.commitment("train")?.workoutID, "full-a")
            XCTAssertNotNil(store.plan?.nutrition, "it was restored")
            XCTAssertTrue(store.planVersions.contains { $0.reason == "Before going back to an earlier plan" })
            let read = try XCTUnwrap(store.commitments.first { $0.title == "Read ten pages" }), walk = try XCTUnwrap(store.commitment("walk"))
            XCTAssertFalse(read.isActive(on: then)); XCTAssertTrue(read.isActive(on: then.adding(5)))
            XCTAssertEqual([8, 9, 13, 14].map { walk.isActive(on: then.adding($0)) }, [true, false, false, true])

            // A week of every kind of answer.
            let week = store.entries.values.filter { $0.day < then }
            for status in [LogEntry.Status.kept, .missed, .partial, .excused] { XCTAssertTrue(week.contains { $0.status == status }, "\(status)") }

            // The workout that was running, set by set.
            let live = try XCTUnwrap(store.activeSession)
            XCTAssertEqual([live.doneCount, live.missedCount, live.totalCount], [4, 1, 18]); XCTAssertEqual(live.timer?.kind, .rest)
            XCTAssertTrue(live.blocks.flatMap(\.exercises).flatMap(\.sets).contains { $0.actualReps == 7 && $0.actualWeight == 22.5 })

            XCTAssertTrue(store.chat.contains { !$0.attachments.isEmpty }); XCTAssertTrue(store.chat.contains { $0.question?.answered == true })
            for link in [ChatMessage.Link.movement("goblet-squat"), .plan, .workout("full-a")] { XCTAssertTrue(store.chat.contains { $0.link == link }, "\(link)") }
            if s.name == "saved-by-c117bc8" { XCTAssertTrue(store.chat.contains { if case .swap = $0.link { true } else { false } }) }
            XCTAssertEqual(store.chat.map(\.at), store.chat.map(\.at).sorted())

            XCTAssertEqual(try disk(name), before, "opening it changes nothing")
        }
    }

    func testAnOlderStoreCanBeCarriedOnWith() throws {
        for s in Self.saved {
            let name = try copy(s.name), before = try disk(name)
            var store = Store(records: try RecordStore(name: name))
            let live = store.activeSession!, set = live.current!.id, version = store.planVersions.first { $0.reason == "No numbers for a while" }!, entries = store.entries
            try store.updateSession { XCTAssertTrue($0.mark(set, .done, reps: 8)) }
            store.appendChat(ChatMessage(role: .user, text: "Still there?"))
            try store.restorePlan(version.id, today: s.day, byHand: true)

            store = Store(records: try RecordStore(name: name))
            XCTAssertNil(store.readProblem)
            XCTAssertEqual(store.activeSession?.id, live.id); XCTAssertEqual(store.activeSession?.doneCount, live.doneCount + 1)
            XCTAssertEqual(store.chat.last?.text, "Still there?")
            XCTAssertEqual(store.planVersions.last?.byHand, true); XCTAssertEqual(store.planVersions.count, s.counts["planVersion"]! + 1)
            // Marking a set moves today's workout along. Everything before that day stays as it was.
            XCTAssertEqual(store.entries.filter { $0.value.day < s.day }, entries.filter { $0.value.day < s.day })
            let after = try disk(name), touched = Set(before.keys.filter { before[$0] != after[$0] })
            XCTAssertTrue(touched.isSubset(of: ["plan/current", "session/\(live.id)", "entry/train@\(s.day.key)"]), "\(touched)")
        }
    }

    // MARK: Records that can't be read

    private func damage(_ name: String, _ ids: [String], with bad: Data) throws {
        let r = try RecordStore(name: name), all = try rows(r)
        for id in ids { try XCTUnwrap(all.first { "\($0.kind)/\($0.key)" == id }, id).payload = bad }
        try r.container.mainContext.save()
    }
    private func kept(_ name: String) throws -> [(String, Data)] { try disk(name).filter { $0.key.hasPrefix("unreadable/") }.map { ($0.key, $0.value) } }

    func testWhatCantBeReadIsKeptAndReported() throws {
        let s = Self.saved[0], name = try copy(s.name), bad = Data(#"{"from":"a version that doesn't exist"}"#.utf8), entry = "entry/walk@\(s.day.key)"
        let ids = ["profile/me", "prefs/me", "plan/current", entry]
        try damage(name, ids, with: bad)
        let before = try disk(name)

        var store = Store(records: try RecordStore(name: name))
        let told = try XCTUnwrap(store.readProblem)
        for part in ["your profile", "your settings", "your plan", "something you logged"] { XCTAssertTrue(told.contains(part), told) }
        XCTAssertTrue(store.profile.onboarded && store.profile.committed, "not sent through setup again")
        XCTAssertEqual(store.chat.count, s.counts["chat"]); XCTAssertEqual(store.entries.count, s.counts["entry"]! - 1)
        XCTAssertEqual(try disk(name), before, "opening it changes nothing")

        // The app goes on and saves new ones in the same places. The old ones move aside, byte for byte.
        store.updateProfile { $0.name = "New" }; store.updateProfile { $0.name = "Newer" }
        store.updatePrefs { $0.sounds = true }
        store.changePlan(reason: "New plan") { $0.title = "New" }
        store.appendChat(ChatMessage(role: .user, text: "Hi"))
        XCTAssertNotNil(store.readProblem, "saving something else doesn't hide it")
        let copies = try kept(name)
        XCTAssertEqual(copies.count, 3, "one copy each"); XCTAssertTrue(copies.allSatisfy { $0.1 == bad })
        XCTAssertEqual(try disk(name)[entry], bad, "nothing replaced it, so it's still in its place")

        // Seen once is enough, until there's more.
        store.dismissReadProblem(); XCTAssertNil(store.readProblem)
        store = Store(records: try RecordStore(name: name))
        XCTAssertEqual(store.profile.name, "Newer"); XCTAssertNil(store.readProblem)
        try damage(name, ["food/\(store.foods[0].id)"], with: bad)
        XCTAssertNotNil(Store(records: try RecordStore(name: name)).readProblem)

        // Removing it by hand keeps a copy too. Erasing everything erases the copies.
        store.log("walk", on: s.day, .kept); store.clearLog("walk", on: s.day)
        XCTAssertEqual(try kept(name).count, 4)
        store.wipe()
        XCTAssertEqual(try disk(name).count, 0)
    }

    /// Without its place in the conversation the coach starts a new one, and says so nowhere but in the notice.
    func testAHoleInTheCoachsTranscriptStartsAFreshOne() async throws {
        let s = Self.saved[0], bad = Data("{}".utf8)
        let first = try copy(s.name)
        // As if this version had written it: the thread has to match for the transcript to be used at all.
        let store = Store(records: try RecordStore(name: first))
        let engine = CoachEngine(store: store, client: DemoModel(pace: 0))
        engine.send("Hello"); await engine.settle()
        XCTAssertNil(engine.failure)
        let rows = try disk(first).keys.filter { $0.hasPrefix("wire/") }.sorted()
        XCTAssertGreaterThan(rows.count, 1)
        try damage(first, [rows[0]], with: bad)

        let later = Store(records: try RecordStore(name: first))
        let next = CoachEngine(store: later, client: DemoModel(pace: 0))
        XCTAssertNotNil(later.readProblem)
        XCTAssertEqual(try kept(first).map(\.1), [bad])
        XCTAssertEqual(later.chat.map { [$0.id, $0.text] }, store.chat.map { [$0.id, $0.text] }, "what they see is all there")
        next.send("Still there?"); await next.settle()
        XCTAssertNil(next.failure); XCTAssertEqual(later.chat.last?.role, .coach)
    }
}
