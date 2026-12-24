import AudioToolbox
import UserNotifications

/// The app's own two sounds, made by Tools/sounds/make.py. As system sounds they stay quiet in silent mode
/// and leave any music alone.
enum Sound: String, CaseIterable {
    /// Your coach texted.
    case message
    /// A rest or a hold is over.
    case timer

    var url: URL { Bundle.main.url(forResource: rawValue, withExtension: "caf")! }
    var notification: UNNotificationSound { UNNotificationSound(named: .init(rawValue + ".caf")) }

    private static let ids: [Sound: SystemSoundID] = Dictionary(uniqueKeysWithValues: allCases.map { s in
        var id: SystemSoundID = 0
        AudioServicesCreateSystemSoundID(s.url as CFURL, &id)
        return (s, id)
    })
    /// `-quiet 1`: tests make no noise on the Mac they run on.
    static var isQuiet: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "quiet")
        #else
        false
        #endif
    }
    func play() { if !Self.isQuiet, let id = Self.ids[self] { AudioServicesPlaySystemSound(id) } }
}
