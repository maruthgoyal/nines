import UIKit

/// iOS hands the push address to an app delegate and nowhere else.
final class PushDelegate: NSObject, UIApplicationDelegate {
    @MainActor static var onToken: ((String) -> Void)?

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        Self.onToken?(token.map { String(format: "%02x", $0) }.joined())
    }
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // No connection, or a copy signed without push. It's asked for again when the app next opens.
    }
}
