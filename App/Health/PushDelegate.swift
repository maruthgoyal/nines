import UIKit

/// iOS hands the push address and the nudges to an app delegate and nowhere else.
final class PushDelegate: NSObject, UIApplicationDelegate {
    @MainActor static var onToken: ((String) -> Void)?
    /// Our server woke the app so the coach can look in.
    @MainActor static var onNudge: (() async -> Void)?

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        Self.onToken?(token.map { String(format: "%02x", $0) }.joined())
    }
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // No connection, or a copy signed without push. It's asked for again when the app next opens.
    }
    func application(_ application: UIApplication, didReceiveRemoteNotification info: [AnyHashable: Any], fetchCompletionHandler done: @escaping (UIBackgroundFetchResult) -> Void) {
        guard info["look"] != nil, let nudge = Self.onNudge else { return done(.noData) }
        Task { @MainActor in await nudge(); done(.newData) }
    }
}
