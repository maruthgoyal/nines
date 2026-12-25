import Foundation
import Security

/// Where the first version kept the Claude key: this Mac's login keychain, which asks for a password again after every update.
/// Only read to move it out.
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
