import Foundation
import Security

/// The Claude API key and the short-lived token from your Mac live here and nowhere else. This device only, never synced or backed up.
enum Keychain {
    /// Works until it runs out, then it's worth nothing.
    struct Pass: Codable, Equatable, Sendable { var token: String; var expires: Date }
    private static let passItem = item("-pass" + (Sandbox.name == nil ? "" : "-test"))
    static var pass: Pass? {
        get {
            var q = passItem
            q[kSecReturnData as String] = true
            var out: AnyObject?
            guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
            return try? JSONDecoder().decode(Pass.self, from: d)
        }
        set {
            SecItemDelete(passItem as CFDictionary)
            guard let newValue, let d = try? JSONEncoder().encode(newValue) else { return }
            var q = passItem
            q[kSecValueData as String] = d
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(q as CFDictionary, nil)
        }
    }


    private static func item(_ suffix: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "claude-api-key" + suffix, kSecAttrAccount as String: "default"]
    }
    /// Tests may use the real key to talk to Claude, but can never replace or remove it.
    private static let reading = item(Sandbox.hidesKey ? "-test" : ""), base = item(Sandbox.name == nil ? "" : "-test")

    static var claudeKey: String? {
        var q = reading
        q[kSecReturnData as String] = true
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    @discardableResult
    static func setClaudeKey(_ key: String?) -> Bool {
        SecItemDelete(base as CFDictionary)
        guard let key = key?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else { return true }
        var q = base
        q[kSecValueData as String] = Data(key.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}
