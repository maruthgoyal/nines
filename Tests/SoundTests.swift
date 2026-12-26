import AVFoundation
import UserNotifications
import XCTest
@testable import Coach

@MainActor
final class SoundTests: XCTestCase {
    private func store() throws -> Store { Store(records: try RecordStore(name: nil)) }

    func testBothSoundsAreInTheAppAndShort() throws {
        for s in Sound.allCases {
            let f = try AVAudioFile(forReading: s.url)
            let seconds = Double(f.length) / f.processingFormat.sampleRate
            XCTAssertGreaterThan(seconds, 0.3); XCTAssertLessThan(seconds, 3, "iOS drops alert sounds over 30 seconds, and nobody wants a long one")
        }
    }

    func testSettingsFromBeforeTheMessageSoundStillOpen() throws {
        let old = try JSONDecoder().decode(Prefs.self, from: Data(#"{"proactive":true,"notifications":true,"saveWorkoutsToHealth":true,"healthConnected":false,"calendarConnected":false,"sounds":false,"effort":"low"}"#.utf8))
        XCTAssertTrue(old.playsMessageSound, "on until they say otherwise")
        XCTAssertFalse(old.sounds, "their timer choice is kept")
        XCTAssertEqual(old.effort, "low")
    }

    func testEachNotificationFollowsItsOwnSwitch() throws {
        let reminders = Reminders()
        var prefs = Prefs()
        reminders.prefs = { prefs }
        XCTAssertEqual(reminders.messageSound, Sound.message.notification)
        XCTAssertEqual(reminders.timerSound, Sound.timer.notification)
        prefs.messageSound = false
        XCTAssertNil(reminders.messageSound); XCTAssertNotNil(reminders.timerSound)
        prefs.messageSound = true; prefs.sounds = false
        XCTAssertNotNil(reminders.messageSound); XCTAssertNil(reminders.timerSound)
    }

    func testChangingASwitchBooksNotificationsAgain() async throws {
        let store = try store()
        var told = 0
        store.onSounds = { told += 1 }
        store.updatePrefs { $0.effort = "high" }
        XCTAssertEqual(told, 0)
        store.updatePrefs { $0.messageSound = false }
        store.updatePrefs { $0.sounds = false }
        XCTAssertEqual(told, 2)
        let r = await Toolbox(store: store).call("update_settings", ["message_sound": true, "timer_sounds": true])
        XCTAssertFalse(r.isError)
        XCTAssertTrue(store.prefs.playsMessageSound); XCTAssertTrue(store.prefs.sounds)
    }
}
