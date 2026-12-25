import StoreKitTest
import SwiftData
import XCTest
@testable import Coach

/// The account, the backup and what the app and the server say to each other.
@MainActor
final class CloudTests: XCTestCase {
    private func contract() throws -> JSON {
        let url = Bundle(for: Self.self).url(forResource: "contract", withExtension: "json") ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/contract.json")
        return try JSON(parsing: Data(contentsOf: url))
    }

    /// Stands in for the server's backup: the newest change wins, and each gets the next number. It never sees what's in one.
    @MainActor private final class Shelf {
        var rows: [String: (rev: Int, change: JSON)] = [:], rev = 0, down = false, calls = 0, lock: String?
        var during: (() -> Void)?

        func call(_ method: String, _ path: String, _ body: Data?) async throws -> Data {
            calls += 1
            if down { throw URLError(.notConnectedToInternet) }
            if path == "/v1/sync/push" {
                let j = try JSON(parsing: body!)
                if lock == nil { lock = j["lock"]?.string }
                if j["lock"]?.string != lock { throw ServerError(status: 409, type: "other_lock", message: "") }
                for c in j["changes"]!.array! { rev += 1; rows["\(c["kind"]!.string!)/\(c["key"]!.string!)"] = (rev, c) }
                during?(); during = nil
                return JSON.obj(["rev": .num(rev)]).data
            }
            let since = Int(path.split(separator: "=").last!)!
            let all = rows.values.filter { $0.rev > since }.sorted { $0.rev < $1.rev }, page = all.prefix(3)
            return JSON.obj(["changes": .array(page.map(\.change)), "rev": .num(page.last?.rev ?? since), "more": .bool(all.count > 3)]).data
        }
        /// The way it was before backups were locked.
        func saveReadable(_ kind: String, _ key: String, _ payload: JSON) { rev += 1; rows["\(kind)/\(key)"] = (rev, ["kind": .string(kind), "key": .string(key), "order": 0, "payload": payload]) }
        /// What someone with the key finds, by "kind/key".
        func opened(_ l: Lock = CloudTests.lock) -> [String: RecordStore.Change] {
            Dictionary(rows.values.compactMap { RecordStore.Change($0.change, l) }.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        }
    }

    private static let lock = Lock()

    private func phone(_ s: Shelf, _ lock: Lock = CloudTests.lock) throws -> (Store, Backup) {
        let r = try RecordStore(name: nil), b = Backup(records: r, call: s.call)
        b.use(lock, isNew: false)
        return (Store(records: r), b)
    }

    // MARK: Backup

    func testANewPhoneGetsEverythingBack() async throws {
        let shelf = Shelf(), (old, backup) = try phone(shelf)
        old.updateProfile { $0.name = "Sam"; $0.onboarded = true }
        for i in 0..<9 { old.appendChat(ChatMessage(role: .user, text: "message \(i) \"<&é💪")) }
        old.updatePrefs { $0.proactive = false }
        old.records.put(.wire, key: "t-0", ["private": "working notes"])
        await backup.send()
        XCTAssertEqual(old.records.waiting, 0)
        XCTAssertEqual(old.records.rev, shelf.rev)
        XCTAssertFalse(shelf.opened().keys.contains { $0.hasPrefix("wire") || $0.hasPrefix("outbox") }, "the coach's working notes stay on the phone")
        XCTAssertEqual(shelf.opened().count, 11)
        // Nothing the server holds says anything, not even what kind of thing it is.
        for row in shelf.rows.values {
            XCTAssertEqual(Set(row.change.members!.map(\.key)), ["kind", "key", "order", "payload"]); XCTAssertEqual(row.change["kind"]?.string, "locked"); XCTAssertEqual(row.change["order"]?.int, 0)
            for word in ["Sam", "message", "chat", "profile"] { XCTAssertFalse(row.change.text.contains(word), word) }
        }

        let r = try RecordStore(name: nil), b = Backup(records: r, call: shelf.call)
        do { _ = try await b.fetch(upTo: shelf.rev); XCTFail("It read on without the key") } catch is NeedsKey { XCTAssertEqual(r.rev, 0) }
        // The recovery code is all a new phone needs.
        b.use(try XCTUnwrap(Lock(code: Self.lock.code)), isNew: false)
        let changed = try await b.fetch(upTo: shelf.rev)
        XCTAssertTrue(changed)
        let new = Store(records: r)
        // Read back from the database, where dates are cut to the millisecond.
        let kept = Store(records: old.records)
        XCTAssertEqual(kept.chat.count, 9)
        XCTAssertEqual(new.profile, kept.profile); XCTAssertEqual(new.prefs, kept.prefs); XCTAssertEqual(new.chat, kept.chat)
        XCTAssertEqual(r.waiting, 0, "what came from the server isn't sent back")
        XCTAssertEqual(r.rev, shelf.rev)
    }

    /// The days they already had are part of their quilt, on a phone that only got the app today.
    func testTheQuiltStartsWhereItDidBeforeTheRestore() async throws {
        let shelf = Shelf(), (old, backup) = try phone(shelf), first = Day.today.adding(-10)
        old.changePlan(reason: "test") { $0.commitments = [Commitment(id: "walk", title: "Walk", kind: "habit", phases: [.init(from: first, schedule: .weekdays(Set(1...7)))])] }
        old.log("walk", on: first, .kept)
        await backup.send()
        let r = try RecordStore(name: nil), b = Backup(records: r, call: shelf.call)
        XCTAssertNil(Store(records: r).quiltStart(), "nothing here yet")
        b.use(try XCTUnwrap(Lock(code: Self.lock.code)), isNew: false)
        _ = try await b.fetch(upTo: shelf.rev)
        XCTAssertEqual(Store(records: r).quiltStart(), first)
    }

    func testOfflineChangesWaitAndSurviveARestart() async throws {
        let shelf = Shelf(), name = "cloud-\(newID())"
        defer { for e in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(at: URL.applicationSupportDirectory.appending(path: "\(name).store\(e)")) } }
        do {
            let r = try RecordStore(name: name), s = Store(records: r), b = Backup(records: r, call: shelf.call)
            b.use(Self.lock, isNew: true)
            shelf.down = true
            s.updateProfile { $0.name = "Sam" }
            await b.send()
            XCTAssertNotNil(b.problem); XCTAssertEqual(r.waiting, 1)
            b.stop()
        }
        shelf.down = false
        let r = try RecordStore(name: name), b = Backup(records: r, call: shelf.call)
        XCTAssertEqual(r.waiting, 1); XCTAssertEqual(r.lockedWith, Self.lock.id)
        await b.send(); XCTAssertEqual(r.waiting, 1, "Nothing goes out before the key is here")
        b.use(Self.lock, isNew: false)
        await b.send()
        XCTAssertNil(b.problem); XCTAssertEqual(r.waiting, 0); XCTAssertEqual(Self.name(shelf), "Sam")
    }

    func testAChangeMadeWhileSendingIsSentToo() async throws {
        let shelf = Shelf(), (s, b) = try phone(shelf)
        s.updateProfile { $0.name = "Sam" }
        shelf.during = { s.updateProfile { $0.name = "Alex" } }
        await b.send()
        XCTAssertEqual(Self.name(shelf), "Alex"); XCTAssertEqual(s.records.waiting, 0)
    }

    func testDeletingReachesTheOtherPhoneAndNewerChangesHereStay() async throws {
        let shelf = Shelf(), (a, ab) = try phone(shelf), (b, bb) = try phone(shelf)
        a.appendChat(ChatMessage(role: .user, text: "gone soon")); a.updateProfile { $0.name = "Sam" }
        await ab.send(); _ = try await bb.fetch(upTo: shelf.rev)
        a.removeChat(a.chat[0].id); a.updateProfile { $0.name = "From A" }
        await ab.send()
        // B changed its name too and hasn't sent it: that's the newest.
        b.updateProfile { $0.name = "From B" }
        _ = try await bb.fetch(upTo: shelf.rev)
        XCTAssertEqual(b.records.all(.chat, as: ChatMessage.self), []); XCTAssertEqual(b.records.one(.profile, as: Profile.self)?.name, "From B")
        await bb.send(); _ = try await ab.fetch(upTo: shelf.rev)
        XCTAssertEqual(a.records.one(.profile, as: Profile.self)?.name, "From B")
    }

    func testAServerRestoredFromAnOldCopyGetsEverythingAgain() async throws {
        let shelf = Shelf(), (s, b) = try phone(shelf)
        s.updateProfile { $0.name = "Sam" }; s.appendChat(ChatMessage(role: .user, text: "hi")); await b.send()
        shelf.rows = [:]; shelf.rev = 1
        let older = try await b.older { shelf.rev }
        XCTAssertEqual(older, 1)
        s.records.resendAll(from: 1); await b.send()
        XCTAssertEqual(Set(shelf.opened().keys), ["profile/me", "chat/\(s.chat[0].id)"]); XCTAssertEqual(s.records.rev, shelf.rev); XCTAssertEqual(s.records.waiting, 0)
    }

    func testALateAnswerOrNoneSendsNothingAgain() async throws {
        let shelf = Shelf(), (s, b) = try phone(shelf)
        s.updateProfile { $0.name = "Sam" }; await b.send()
        let late = try await b.older {
            let rev = shelf.rev
            s.appendChat(ChatMessage(role: .user, text: "hi")); await b.send()
            XCTAssertGreaterThan(s.records.rev, rev)
            return rev
        }
        XCTAssertNil(late, "A change went out while the server was answering")
        let same = try await b.older { shelf.rev }
        XCTAssertNil(same)
        do { _ = try await b.older { throw URLError(.notConnectedToInternet) }; XCTFail("Offline there's no answer") } catch {}
        XCTAssertEqual(s.records.waiting, 0)
    }

    func testTheDemoAndErasingNeverReachTheServer() async throws {
        let demo = Store(records: try RecordStore(name: nil), isDemo: true)
        demo.updateProfile { $0.name = "Sam" }
        XCTAssertEqual(demo.records.waiting, 0)
        let shelf = Shelf(), (s, b) = try phone(shelf)
        s.updateProfile { $0.name = "Sam" }; await b.send()
        let before = shelf.calls
        s.wipe(); await b.send()
        XCTAssertEqual(shelf.calls, before); XCTAssertNotNil(shelf.opened()["profile/me"]?.payload)
    }

    private static func name(_ s: Shelf) -> String? { s.opened()["profile/me"]?.payload.flatMap { try? JSON(parsing: $0) }?["name"]?.string }

    // MARK: The lock

    func testABackupFromBeforeTheLockIsSentAgainLocked() async throws {
        let shelf = Shelf(), r = try RecordStore(name: nil), s = Store(records: r), b = Backup(records: r, call: shelf.call)
        s.updateProfile { $0.name = "Sam" }; s.appendChat(ChatMessage(role: .user, text: "hi"))
        shelf.saveReadable("profile", "me", ["name": "Sam"]); r.rev = 1; r.sent(try r.outgoing())
        XCTAssertEqual(r.waiting, 0)
        b.use(Self.lock, isNew: true); await b.send()
        XCTAssertEqual(Set(shelf.opened().keys), ["profile/me", "chat/\(s.chat[0].id)"]); XCTAssertEqual(shelf.rows.values.count { $0.change["kind"] == "locked" }, 2); XCTAssertEqual(r.waiting, 0)
        // Opening the app again sends nothing twice.
        let calls = shelf.calls
        Backup(records: r, call: shelf.call).use(Self.lock, isNew: false); XCTAssertEqual(r.waiting, 0); XCTAssertEqual(shelf.calls, calls)
    }

    /// The old phone is gone, and it never got to lock anything.
    func testANewPhoneLocksWhatWasReadable() async throws {
        let shelf = Shelf(), r = try RecordStore(name: nil), b = Backup(records: r, call: shelf.call)
        shelf.saveReadable("profile", "me", ["name": "Old"]); shelf.saveReadable("profile", "x", ["name": "Sam"])
        _ = try await b.fetch(upTo: shelf.rev)
        b.use(Self.lock, isNew: true); await b.send()
        XCTAssertEqual(shelf.rows.values.count { $0.change["kind"] == "locked" }, 2); XCTAssertEqual(Self.name(shelf), "Old")
    }

    func testALockedChangeBeatsTheReadableOneBeforeIt() async throws {
        let shelf = Shelf(), (a, ab) = try phone(shelf)
        shelf.saveReadable("profile", "me", ["name": "Old"])
        a.updateProfile { $0.name = "New" }; await ab.send()
        let (b, bb) = try phone(shelf)
        _ = try await bb.fetch(upTo: shelf.rev)
        XCTAssertEqual(b.records.one(.profile, as: Profile.self)?.name, "New"); XCTAssertEqual(b.records.waiting, 0)
    }

    /// With a key these records don't know yet, nothing is even tried. That has to be said too, or it reads "Saving" for as long as there's no connection.
    func testABackupThatCantStartSaysSo() async throws {
        let shelf = Shelf(), (a, ab) = try phone(shelf)
        a.updateProfile { $0.name = "Sam" }; a.records.lockedWith = nil
        ab.missed(URLError(.notConnectedToInternet)); XCTAssertNotNil(ab.problem)
        await ab.send(); XCTAssertNotNil(ab.problem); XCTAssertGreaterThan(a.records.waiting, 0)
        // Once it can send, sending decides.
        ab.use(Self.lock, isNew: true); await ab.send(); XCTAssertNil(ab.problem); XCTAssertEqual(a.records.waiting, 0)
        ab.missed(URLError(.notConnectedToInternet)); XCTAssertNil(ab.problem)
    }

    func testAnotherPhonesKeyComesFirst() async throws {
        let shelf = Shelf(), (a, ab) = try phone(shelf), (b, bb) = try phone(shelf, Lock())
        a.updateProfile { $0.name = "A" }; await ab.send()
        b.updateProfile { $0.name = "B" }; await bb.send()
        XCTAssertNil(bb.lock); XCTAssertNil(bb.problem); XCTAssertEqual(b.records.waiting, 1); XCTAssertEqual(Self.name(shelf), "A")
        // Its own key gives way to the one the backup has.
        bb.use(Self.lock, isNew: false); await bb.send()
        XCTAssertEqual(Self.name(shelf), "B")
    }

    func testStartingOverSendsEverythingWithTheNewKey() async throws {
        let shelf = Shelf(), (s, b) = try phone(shelf)
        s.updateProfile { $0.name = "Sam" }; await b.send()
        shelf.rows = [:]; shelf.lock = nil
        let new = Lock()
        b.use(new, isNew: true); await b.send()
        XCTAssertEqual(Set(shelf.opened(new).keys), ["profile/me"]); XCTAssertTrue(shelf.opened().isEmpty)
    }

    func testABoxOpensOnlyWithItsKeyAndInItsPlace() throws {
        let l = Lock(), c = RecordStore.Change(kind: .chat, key: "a\"b", order: 1.25, payload: Data(#"{"text":"hi é"}"#.utf8), stamp: 3), gone = RecordStore.Change(kind: .food, key: "f", order: 0, payload: nil, stamp: 0)
        let box = try l.seal(c), back = try XCTUnwrap(l.open(box, name: l.name(c)))
        XCTAssertEqual(back.id, c.id); XCTAssertEqual(back.order, 1.25); XCTAssertEqual(back.payload, c.payload)
        XCTAssertEqual(l.open(try l.seal(gone), name: l.name(gone))?.id, "food/f"); XCTAssertNil(l.open(try l.seal(gone), name: l.name(gone))?.payload)
        XCTAssertNil(Lock().open(box, name: l.name(c))); XCTAssertNil(l.open(box, name: l.name(gone)), "It was put in another one's place")
        XCTAssertNotEqual(try l.seal(c), box); XCTAssertNotEqual(l.name(c), Lock().name(c))
    }

    func testTheRecoveryCode() throws {
        for _ in 0..<50 {
            let l = Lock(), code = l.code
            XCTAssertEqual(code.count, 34); XCTAssertEqual(code.split(separator: "-").count, 7)
            XCTAssertEqual(Lock(code: code), l); XCTAssertEqual(Lock(code: " " + code.lowercased().replacing("-", with: " ").replacing("0", with: "o").replacing("1", with: "l") + "\n"), l)
            // One wrong letter is noticed nearly always, and one too few always.
            XCTAssertNil(Lock(code: String(code.dropLast())))
        }
        let l = Lock(secret: Data(count: 16))
        XCTAssertEqual(l.code, "0000-0000-0000-0000-0000-0000-00VM"); XCTAssertNil(Lock(code: "1000-0000-0000-0000-0000-0000-00VM")); XCTAssertNil(Lock(code: "")); XCTAssertNil(Lock(code: "U" + l.code.dropFirst()))
        XCTAssertNotNil(l.id.wholeMatch(of: /[0-9a-f]{16}/))
    }

    func testKeysAreKeptSideBySide() {
        let who = "test-\(newID())", a = Lock(), b = Lock()
        defer { Locks.forget(who) }
        XCTAssertTrue(Locks.all(who).isEmpty)
        XCTAssertTrue(Locks.keep(a, for: who)); XCTAssertTrue(Locks.keep(b, for: who)); XCTAssertTrue(Locks.keep(a, for: who), "Twice is fine")
        XCTAssertEqual(Set(Locks.all(who).map(\.id)), [a.id, b.id]); XCTAssertTrue(Locks.all("someone else").isEmpty)
        Locks.forget(who); XCTAssertTrue(Locks.all(who).isEmpty)
    }

    // MARK: The contract

    func testTheAppUnderstandsTheServer() throws {
        let c = try contract()
        let new = try XCTUnwrap(c["new"]).decode(SignedIn.self), paid = try XCTUnwrap(c["paid"]).decode(Me.self)
        XCTAssertFalse(new.account.consented); XCTAssertFalse(new.account.plan.isPaid); XCTAssertNil(new.account.email)
        XCTAssertTrue(paid.plan.isPaid); XCTAssertEqual(paid.usage.used, 0.25); XCTAssertEqual(paid.rev, 12); XCTAssertNotNil(paid.plan.valid_until); XCTAssertNotNil(paid.usage.resets_at)
        XCTAssertEqual(paid.lock, "0123456789abcdef"); XCTAssertNil(new.account.lock)
        let pulled = (c["pull"]?["changes"]?.array ?? []).compactMap { RecordStore.Change($0) }
        XCTAssertEqual(pulled.map(\.key), ["a", "b"]); XCTAssertNil(pulled[1].payload); XCTAssertEqual(pulled[0].order, 1.5)
        XCTAssertEqual(Set(RecordStore.Kind.allCases.filter(\.isSynced).map(\.rawValue)), Set(c["synced_kinds"]!.array!.compactMap(\.string)))
        XCTAssertEqual(Shop.ids, c["products"]!.array!.compactMap(\.string))
        XCTAssertLessThan(400, c["most_changes"]!.int!)
        // Locked, the largest one still fits, and it goes out in the shape the server wants.
        let l = Lock(), big = RecordStore.Change(kind: .chat, key: newID(), order: 0, payload: Data(count: RecordStore.largest), stamp: 0)
        XCTAssertLessThan(try l.seal(big).base64EncodedString().count + 2, c["most_record"]!.int!)
        let body = try JSON(parsing: RecordStore.Change.body([.init(kind: .food, key: "f", order: 0, payload: nil, stamp: 0)], l))
        XCTAssertEqual(body["changes"]?.array?[0]["kind"], c["locked"]?["kind"]); XCTAssertEqual(body["lock"]?.string?.count, c["locked"]?["lock"]?.string?.count)
    }

    /// The server refuses anything it doesn't know, so what the coach sends has to be on its list.
    func testTheServerAcceptsWhatTheCoachSends() async throws {
        final class Ear: ModelClient, @unchecked Sendable {
            var heard: [JSON] = []
            func send(_ request: JSON, onUpdate: @escaping @Sendable (StreamUpdate) -> Void) async throws -> ModelReply { heard.append(request); return ModelReply(content: [["type": "text", "text": "ok"]], stopReason: "end_turn") }
        }
        let ear = Ear(), coach = CoachEngine(store: Store(records: try RecordStore(name: nil)), client: ear)
        coach.send("hi"); await coach.settle()
        let rules = try XCTUnwrap(contract()["messages"])
        func list(_ k: String) -> Set<String> { Set(rules[k]!.array!.compactMap(\.string)) }
        for r in ear.heard + [DrillMaker.request([["role": "user", "content": "x"]])] {
            XCTAssertTrue(Set(r.members!.map(\.key)).isSubset(of: list("fields")), "\(r.members!.map(\.key))")
            XCTAssertTrue(list("models").contains(r["model"]!.string!)); XCTAssertLessThanOrEqual(r["max_tokens"]!.int!, rules["max_tokens"]!.int!); XCTAssertEqual(r["stream"]?.bool, true)
        }
        XCTAssertFalse(ear.heard.isEmpty)
        XCTAssertTrue(Set(ClaudeClient.betas.split(separator: ",").map(String.init)).isSubset(of: list("betas")))
        #if DEBUG
        // For `Tools/direct.sh chat`.
        if let dir = ProcessInfo.processInfo.environment["REQUESTS"] { try JSON.array(ear.heard + [Away.request(coach.store, used: .now, now: .now)]).data.write(to: URL(fileURLWithPath: dir)) }
        #endif
    }

    func testNoClaudeKeyInTheApp() throws {
        let r = Server(token: "nines_x").request("POST", "/v1/messages", Data("{}".utf8))
        XCTAssertEqual(r.value(forHTTPHeaderField: "authorization"), "Bearer nines_x"); XCTAssertNil(r.value(forHTTPHeaderField: "x-api-key"))
        XCTAssertFalse(r.url!.absoluteString.contains("anthropic"))
    }

    func testWhatHelpsWhenTheCoachStops() {
        XCTAssertEqual(ClaudeError.http(status: 401, type: "authentication_error", message: "").fix, .signIn)
        XCTAssertEqual(ClaudeError.http(status: 402, type: "plan_needed", message: "").fix, .plan)
        XCTAssertNil(ClaudeError.http(status: 402, type: "budget_reached", message: "Back on January 1.").fix)
        XCTAssertEqual(ClaudeError.http(status: 402, type: "budget_reached", message: "Back on January 1.").localizedDescription, "Back on January 1.")
        XCTAssertFalse(ClaudeError.http(status: 402, type: "plan_needed", message: "").isRetryable)
        let resting = ClaudeError.http(status: 403, type: "coach_resting", message: "Back by January 1.")
        XCTAssertEqual(resting.localizedDescription, "Back by January 1.")
        XCTAssertFalse(resting.isRetryable)
        XCTAssertNil(resting.fix)
    }

    func testNoncesAreFreshAndHashedForApple() {
        XCTAssertNotEqual(Cloud.nonce(), Cloud.nonce()); XCTAssertGreaterThan(Cloud.nonce().count, 40)
        XCTAssertEqual(Cloud.hashed("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    // MARK: The shop

    func testTheAppStoreHasBothPlansAndABuyerIsMarked() async throws {
        let shop = try SKTestSession(configurationFileNamed: "Nines")
        shop.resetToDefaultState(); shop.disableDialogs = true; shop.clearTransactions()
        let s = Shop(cloud: Cloud())
        // On a simulator that has just started, the made-up App Store takes a moment to have anything.
        for _ in 0..<20 where s.plans.isEmpty { await s.load(); if s.plans.isEmpty { try await Task.sleep(for: .seconds(0.5)) } }
        XCTAssertNil(s.problem); XCTAssertEqual(s.plans.map(\.id), Shop.ids)
        let me = UUID(), result = try await XCTUnwrap(s.plans.first).purchase(options: [.appAccountToken(me)])
        guard case .success(let t) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(t.unsafePayloadValue.appAccountToken, me); XCTAssertEqual(t.jwsRepresentation.split(separator: ".").count, 3)
        await t.unsafePayloadValue.finish()
    }
}
