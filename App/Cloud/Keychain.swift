import Foundation
import Security

/// Who's signed in, and the pass to Claude, live here and nowhere else. This device only, never synced or backed up.
enum Keychain {
    enum Item: String { case account = "nines-account", claude = "nines-claude" }

    private static func query(_ i: Item) -> [String: Any] {
        // Tests have their own, so they can't sign the real person out.
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: i.rawValue + (Sandbox.name == nil ? "" : "-test"), kSecAttrAccount as String: "default"]
    }

    static func read<T: Decodable>(_ i: Item, as: T.Type) -> T? {
        var q = query(i), out: AnyObject?
        q[kSecReturnData as String] = true
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return try? JSON.decoder.decode(T.self, from: d)
    }

    @discardableResult
    static func write<T: Encodable>(_ i: Item, _ value: T?) -> Bool {
        let item = query(i) as CFDictionary
        guard let value else { return [errSecSuccess, errSecItemNotFound].contains(SecItemDelete(item)) }
        guard let d = try? JSON.encoder.encode(value) else { return false }
        // Changed in place: deleting first would sign them out if the phone locked or died in between.
        let status = SecItemUpdate(item, [kSecValueData as String: d] as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        var q = query(i)
        q[kSecValueData as String] = d
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static var signedIn: SignedIn? { read(.account, as: SignedIn.self) }
    @discardableResult
    static func set(_ s: SignedIn?) -> Bool { write(.account, s) }
}
