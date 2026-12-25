import UIKit

/// iOS hands the push address and silent wake-ups to an app delegate and nowhere else.
final class PushDelegate: NSObject, UIApplicationDelegate {
    @MainActor static var onToken: ((String) -> Void)?
    /// The Mac is about to look in and asks for what's new.
    @MainActor static var onNudge: (() async -> Void)?

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        Self.onToken?(token.map { String(format: "%02x", $0) }.joined())
    }
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // No connection, or a copy signed without push. It's asked for again when the app next opens.
    }
    // With a completion handler on purpose, like the notification ones in Reminders.
    func application(_ application: UIApplication, didReceiveRemoteNotification info: [AnyHashable: Any], fetchCompletionHandler done: @escaping (UIBackgroundFetchResult) -> Void) {
        Task { @MainActor in
            await Self.onNudge?()
            done(.newData)
        }
    }
}
