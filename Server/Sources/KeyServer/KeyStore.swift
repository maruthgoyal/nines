import Foundation
import Security

/// The Claude key, in this Mac's login keychain.
public enum KeyStore {
    private static let item: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "nines-server-claude-key",
        kSecAttrAccount as String: "default",
    ]

    public static func read() -> String? {
        var q = item
        q[kSecReturnData as String] = true
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    public static func save(_ key: String) -> OSStatus {
        remove()
        var q = item
        q[kSecAttrLabel as String] = "Nines server: Claude key"
        q[kSecValueData as String] = Data(key.utf8)
        return SecItemAdd(q as CFDictionary, nil)
    }

    @discardableResult
    public static func remove() -> OSStatus { SecItemDelete(item as CFDictionary) }
}

/// Keeps the key once it has been read, and asks again while there is none.
public final class KeyCache: @unchecked Sendable {
    private let lock = NSLock()
    private var key: String?
    private let load: @Sendable () -> String?

    public init(_ load: @escaping @Sendable () -> String?) { self.load = load }

    public func get() -> String? {
        lock.withLock {
            if key == nil { key = load() }
            return key
        }
    }
}
