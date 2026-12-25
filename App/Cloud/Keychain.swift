import Foundation
import Security

/// Who's signed in lives here and nowhere else. This device only, never synced or backed up.
enum Keychain {
    private static let item: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        // Tests have their own, so they can't sign the real person out.
        kSecAttrService as String: "nines-account" + (Sandbox.name == nil ? "" : "-test"),
        kSecAttrAccount as String: "default",
    ]

    static var signedIn: SignedIn? {
        var q = item
        q[kSecReturnData as String] = true
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return try? JSON.decoder.decode(SignedIn.self, from: d)
    }

    @discardableResult
    static func set(_ s: SignedIn?) -> Bool {
        guard let s else { return [errSecSuccess, errSecItemNotFound].contains(SecItemDelete(item as CFDictionary)) }
        guard let d = try? JSON.encoder.encode(s) else { return false }
        // Changed in place: deleting first would sign them out if the phone locked or died in between.
        let status = SecItemUpdate(item as CFDictionary, [kSecValueData as String: d] as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        var q = item
        q[kSecValueData as String] = d
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}
