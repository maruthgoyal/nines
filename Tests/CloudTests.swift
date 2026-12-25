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

    /// Stands in for the server's backup: the newest change wins, and each gets the next number.
    @MainActor private final class Shelf {
        var rows: [String: (rev: Int, change: JSON)] = [:], rev = 0, down = false, calls = 0
        var during: (() -> Void)?

        func call(_ method: String, _ path: String, _ body: Data?) async throws -> Data {
            calls += 1
            if down { throw URLError(.notConnectedToInternet) }
            if path == "/v1/sync/push" {
                for c in try JSON(parsing: body!)["changes"]!.array! { rev += 1; rows["\(c["kind"]!.string!)/\(c["key"]!.string!)"] = (rev, c) }
                during?(); during = nil
                return JSON.obj(["rev": .num(rev)]).data
            }
            let since = Int(path.split(separator: "=").last!)!
            let all = rows.values.filter { $0.rev > since }.sorted { $0.rev < $1.rev }, page = all.prefix(3)
            return JSON.obj(["changes": .array(page.map(\.change)), "rev": .num(page.last?.rev ?? since), "more": .bool(all.count > 3)]).data
        }
    }

    private func phone(_ s: Shelf) throws -> (Store, Backup) {
        let r = try RecordStore(name: nil)
        return (Store(records: r), Backup(records: r, call: s.call))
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
        XCTAssertFalse(shelf.rows.keys.contains { $0.hasPrefix("wire") || $0.hasPrefix("outbox") }, "the coach's working notes stay on the phone")

        let r = try RecordStore(name: nil), b = Backup(records: r, call: shelf.call)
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

    func testOfflineChangesWaitAndSurviveARestart() async throws {
        let shelf = Shelf(), name = "cloud-\(newID())"
        defer { for e in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(at: URL.applicationSupportDirectory.appending(path: "\(name).store\(e)")) } }
        do {
            let r = try RecordStore(name: name), s = Store(records: r), b = Backup(records: r, call: shelf.call)
            shelf.down = true
            s.updateProfile { $0.name = "Sam" }
            await b.send()
            XCTAssertNotNil(b.problem); XCTAssertEqual(r.waiting, 1)
            b.stop()
        }
        shelf.down = false
        let r = try RecordStore(name: name), b = Backup(records: r, call: shelf.call)
        XCTAssertEqual(r.waiting, 1)
        await b.send()
        XCTAssertNil(b.problem); XCTAssertEqual(r.waiting, 0); XCTAssertEqual(shelf.rows["profile/me"]?.change["payload"]?["name"]?.string, "Sam")
    }

    func testAChangeMadeWhileSendingIsSentToo() async throws {
        let shelf = Shelf(), (s, b) = try phone(shelf)
        s.updateProfile { $0.name = "Sam" }
        shelf.during = { s.updateProfile { $0.name = "Alex" } }
        await b.send()
        XCTAssertEqual(shelf.rows["profile/me"]?.change["payload"]?["name"]?.string, "Alex"); XCTAssertEqual(s.records.waiting, 0)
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
        s.records.resendAll(from: 1); await b.send()
        XCTAssertEqual(Set(shelf.rows.keys), ["profile/me", "chat/\(s.chat[0].id)"]); XCTAssertEqual(s.records.rev, shelf.rev); XCTAssertEqual(s.records.waiting, 0)
    }

    func testTheDemoAndErasingNeverReachTheServer() async throws {
        let demo = Store(records: try RecordStore(name: nil), isDemo: true)
        demo.updateProfile { $0.name = "Sam" }
        XCTAssertEqual(demo.records.waiting, 0)
        let shelf = Shelf(), (s, b) = try phone(shelf)
        s.updateProfile { $0.name = "Sam" }; await b.send()
        let before = shelf.calls
        s.wipe(); await b.send()
        XCTAssertEqual(shelf.calls, before); XCTAssertNotNil(shelf.rows["profile/me"]?.change["payload"])
    }

    // MARK: The contract

    func testTheAppUnderstandsTheServer() throws {
        let c = try contract()
        let new = try XCTUnwrap(c["new"]).decode(SignedIn.self), paid = try XCTUnwrap(c["paid"]).decode(Me.self)
        XCTAssertFalse(new.account.consented); XCTAssertFalse(new.account.plan.isPaid); XCTAssertNil(new.account.email)
        XCTAssertTrue(paid.plan.isPaid); XCTAssertEqual(paid.usage.used, 0.25); XCTAssertEqual(paid.rev, 12); XCTAssertNotNil(paid.plan.valid_until); XCTAssertNotNil(paid.usage.resets_at)
        let pulled = (c["pull"]?["changes"]?.array ?? []).compactMap(RecordStore.Change.init)
        XCTAssertEqual(pulled.map(\.key), ["a", "b"]); XCTAssertNil(pulled[1].payload); XCTAssertEqual(pulled[0].order, 1.5)
        XCTAssertEqual(Set(RecordStore.Kind.allCases.filter(\.isSynced).map(\.rawValue)), Set(c["synced_kinds"]!.array!.compactMap(\.string)))
        XCTAssertEqual(Shop.ids, c["products"]!.array!.compactMap(\.string))
        XCTAssertLessThan(RecordStore.largest, c["most_record"]!.int!); XCTAssertLessThan(400, c["most_changes"]!.int!)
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
        if let dir = ProcessInfo.processInfo.environment["REQUESTS"] { try JSON.array(ear.heard).data.write(to: URL(fileURLWithPath: dir)) }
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
