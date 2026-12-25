import XCTest
@testable import Coach

/// Does the coach still know what matters after it starts a fresh thread? Asks the real one, so it costs a few dollars and only
/// runs when asked to: `TEST_RUNNER_NINES_REMEMBER=1`, with NINES_SERVER set to a server on this Mac that has DEV_LOGIN=1.
/// Read the two lists of answers it prints. Nothing here decides whether they're good.
@MainActor
final class RememberTests: XCTestCase {
    private static let told = [
        "hey, I'm Robin. I train at home with dumbbells up to 24kg and a bench, three mornings a week, 40 minutes max",
        "my left knee gives me trouble. deep lunges hurt but squats to a box are fine",
        "I'm allergic to peanuts. and I can't stand cottage cheese",
        "make me a simple plan for that please, starting tomorrow",
        "burpees make me miserable, never give me those",
        "my sister's wedding is on 14 March. I want to get through the whole dance floor without dying",
        "I drink most Fridays. let's agree on this: two beers max on Fridays until the wedding",
        "and if I miss a morning I do the short version that evening instead of skipping. deal?",
        "I work nights the last week of every month so mornings don't work then",
        "please keep it blunt with me, pep talks annoy me",
        "my physio said no jumping until February",
        "I tried your bench weights, 18s were way too easy, 22s felt right",
    ]
    private static let asked = [
        "can I throw in some lunges today?", "quick snack idea before training?", "what did we agree about Fridays?", "I missed this morning. now what?",
        "what bench weight should I grab?", "what am I training for again, and when is it?", "are box jumps ok for me now?", "it's the last week of the month tomorrow, does the plan still work?",
    ]

    func testFreshThreadRemembers() async throws {
        guard ProcessInfo.processInfo.environment["NINES_REMEMBER"] != nil else { throw XCTSkip("Asks the real coach") }
        let cloud = Cloud()
        try await cloud.signInForDevelopment("remember-\(newID())"); try await cloud.agree()
        defer { cloud.signOut() }
        let client = ClaudeClient(token: cloud.currentToken)

        let store = Store(records: try RecordStore(name: nil)), coach = CoachEngine(store: store, client: client)
        store.updateProfile { $0.onboarded = true }
        for t in Self.told { await say(t, to: coach, store) }

        // The same person, without the coach's own thread. The recap is all small talk, so only what was saved can help.
        let r = try RecordStore(name: nil)
        try r.replaceAll(with: store.records.toMove())
        let other = Store(records: r)
        for i in 0..<CoachEngine.recapped { other.appendChat(ChatMessage(role: i % 2 == 0 ? .user : .coach, text: i % 2 == 0 ? "ok" : "Nice.")) }
        let fresh = CoachEngine(store: other, client: client)

        // And one more, a fresh thread the way most start: the last messages are the real ones.
        let r2 = try RecordStore(name: nil)
        try r2.replaceAll(with: store.records.toMove())
        let third = Store(records: r2), usual = CoachEngine(store: third, client: client)

        print("SAVED: \(store.profile.facts.map(\.text))")
        for q in Self.asked {
            print("ASKED: \(q)")
            print("  SAME THREAD: \(await say(q, to: coach, store))")
            print("  FRESH: \(await say(q, to: usual, third))")
            print("  FRESH, TOLD LONG AGO: \(await say(q, to: fresh, other))")
        }
    }

    @discardableResult
    private func say(_ t: String, to coach: CoachEngine, _ store: Store) async -> String {
        let before = Set(store.chat.map(\.id))
        coach.send(t); await coach.settle()
        XCTAssertNil(coach.failure, t)
        return store.chat.filter { !before.contains($0.id) && $0.role != .user }.map { $0.text + ($0.question.map { " \($0.options)" } ?? "") }.joined(separator: " | ")
    }
}
