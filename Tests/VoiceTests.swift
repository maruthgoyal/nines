import XCTest
@testable import Coach

/// A microphone that does what it's told, and counts its listeners the way iOS does: a second one ends the app.
@MainActor private final class FakeMic: Mic {
    var fails = false, waits = false, listeners = 0, most = 0, asked = 0
    private var heard: ((String?, Bool) -> Void)?
    private var answer: CheckedContinuation<Bool, Never>?

    func allowed() async -> Bool {
        asked += 1
        return waits ? await withCheckedContinuation { answer = $0 } : true
    }
    func say(yes: Bool) { answer?.resume(returning: yes); answer = nil }
    func open(_ heard: @escaping @MainActor (String?, Bool) -> Void) throws {
        listeners += 1; most = max(most, listeners)
        if fails { throw URLError(.unknown) }
        self.heard = heard
    }
    func close() { listeners = 0; heard = nil }
    func hear(_ s: String, last: Bool = false) { heard?(s, last) }
}

@MainActor final class VoiceTests: XCTestCase {
    /// During a call it can't start. The next try used to end the app.
    func testAFailedStartLeavesNothingBehind() async {
        let mic = FakeMic(), voice = Voice(mic: mic)
        mic.fails = true
        await voice.start()
        XCTAssertFalse(voice.isListening); XCTAssertNotNil(voice.problem); XCTAssertEqual(mic.listeners, 0)
        mic.fails = false
        await voice.start()
        XCTAssertTrue(voice.isListening); XCTAssertNil(voice.problem); XCTAssertEqual(mic.most, 1)
        mic.hear("ten reps"); XCTAssertEqual(voice.stop(), "ten reps"); XCTAssertEqual(mic.listeners, 0); XCTAssertFalse(voice.isListening)
    }

    func testASecondTapWhileIOSAsksDoesNothing() async {
        let mic = FakeMic(), voice = Voice(mic: mic)
        mic.waits = true
        let first = Task { await voice.start() }
        while mic.asked == 0 { await Task.yield() }
        await voice.start()
        XCTAssertEqual(mic.asked, 1)
        mic.say(yes: true); await first.value
        XCTAssertTrue(voice.isListening); XCTAssertEqual(mic.most, 1)
        await voice.start(); XCTAssertEqual(mic.most, 1, "nor once it listens")
        mic.hear("done", last: true); XCTAssertFalse(voice.isListening); XCTAssertEqual(voice.text, "done"); XCTAssertEqual(mic.listeners, 0)
    }

    func testLeavingWhileIOSAsksOpensNothing() async {
        let mic = FakeMic(), voice = Voice(mic: mic)
        mic.waits = true
        let first = Task { await voice.start() }
        while mic.asked == 0 { await Task.yield() }
        voice.stop(); mic.say(yes: true); await first.value
        XCTAssertFalse(voice.isListening); XCTAssertEqual(mic.most, 0)
        mic.waits = false; await voice.start(); XCTAssertTrue(voice.isListening)
    }

    func testANoIsSaid() async {
        let mic = FakeMic(), voice = Voice(mic: mic)
        mic.waits = true
        let first = Task { await voice.start() }
        while mic.asked == 0 { await Task.yield() }
        mic.say(yes: false); await first.value
        XCTAssertFalse(voice.isListening); XCTAssertTrue(voice.problem?.contains("Settings") == true); XCTAssertEqual(mic.most, 0)
    }
}
