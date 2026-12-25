import CryptoKit
import Foundation
import Security

/// What the backup is locked with. It's made on the phone, and Nines never gets it: without it, the backup is noise to us too.
///
/// It travels to their other phones through iCloud Keychain, which Apple can't read either. The recovery code is the same key
/// written out, for anyone who wants it on paper.
struct Lock: Equatable, Sendable {
    /// 128 random bits.
    let secret: Data
    /// Which key it is, without giving it away.
    let id: String
    private let sealing: SymmetricKey, naming: SymmetricKey

    init() { self.init(secret: SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }) }
    init(secret: Data) {
        func derive(_ what: String, _ bytes: Int) -> SymmetricKey { HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), info: Data("nines backup \(what)".utf8), outputByteCount: bytes) }
        self.secret = secret
        id = derive("id", 8).withUnsafeBytes { Self.hex($0) }
        sealing = derive("sealing", 32)
        naming = derive("naming", 32)
    }
    static func == (a: Lock, b: Lock) -> Bool { a.secret == b.secret }
    private static func hex(_ bytes: some Sequence<UInt8>) -> String { bytes.map { String(format: "%02x", $0) }.joined() }

    // MARK: Records

    static let kind = "locked"

    /// What the server knows a record by. The same record always gets the same name, and the name says nothing about it.
    func name(_ c: RecordStore.Change) -> String { Self.hex(HMAC<SHA256>.authenticationCode(for: Data("\(c.kind.rawValue)/\(c.key)".utf8), using: naming)) }

    /// One record with everything about it inside, also that it was deleted.
    func seal(_ c: RecordStore.Change) throws -> Data { try AES.GCM.seal(c.json, using: sealing).combined! }

    /// Nothing if it was locked with another key, changed on the way, or put in another record's place.
    func open(_ box: Data, name: String) -> RecordStore.Change? {
        guard let sealed = try? AES.GCM.SealedBox(combined: box), let d = try? AES.GCM.open(sealed, using: sealing), let j = try? JSON(parsing: d), let c = RecordStore.Change(j) else { return nil }
        return self.name(c) == name ? c : nil
    }

    // MARK: The recovery code

    /// Without letters that look like another: no I, L, O or U.
    private static let letters = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    /// Seven groups of four. The last 12 bits catch a slip of the pen.
    var code: String {
        var bits = secret.flatMap { b in (0..<8).map { b >> (7 - $0) & 1 } }
        bits += Self.check(secret)
        let all = stride(from: 0, to: bits.count, by: 5).map { i in String(Self.letters[bits[i..<i + 5].reduce(0) { $0 << 1 | Int($1) }]) }
        return stride(from: 0, to: all.count, by: 4).map { all[$0..<$0 + 4].joined() }.joined(separator: "-")
    }

    /// However it was typed: small letters, no dashes, an O for a zero.
    init?(code: String) {
        var bits: [UInt8] = []
        for c in code.uppercased() where !c.isWhitespace && !"-–—".contains(c) {
            guard let n = Self.letters.firstIndex(of: ["O": "0", "I": "1", "L": "1"][c] ?? c) else { return nil }
            bits += (0..<5).map { UInt8(n >> (4 - $0) & 1) }
        }
        guard bits.count == 140 else { return nil }
        let secret = Data(stride(from: 0, to: 128, by: 8).map { i in bits[i..<i + 8].reduce(0) { $0 << 1 | $1 } })
        guard Array(bits[128...]) == Self.check(secret) else { return nil }
        self.init(secret: secret)
    }
    private static func check(_ secret: Data) -> [UInt8] { Array(SHA256.hash(data: secret).prefix(2).flatMap { b in (0..<8).map { b >> (7 - $0) & 1 } }.prefix(12)) }
}

/// Where the keys are kept: in the Keychain, and with iCloud Keychain on, on all their devices. They stay when the app is deleted.
enum Locks {
    /// Each key has a place of its own, so one phone's can never overwrite another's.
    private static func item(_ user: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "nines-backup-key-\(user)" + Sandbox.suffix, kSecAttrSynchronizable as String: kCFBooleanTrue!]
    }

    static func all(_ user: String) -> [Lock] {
        var q = item(user), out: AnyObject?
        q[kSecMatchLimit as String] = kSecMatchLimitAll
        q[kSecReturnData as String] = true
        q[kSecReturnAttributes as String] = true
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let found = out as? [[String: Any]] else { return [] }
        return found.sorted { ($0[kSecAttrCreationDate as String] as? Date ?? .distantPast) < ($1[kSecAttrCreationDate as String] as? Date ?? .distantPast) }
            .compactMap { ($0[kSecValueData as String] as? Data).flatMap { $0.count == 16 ? Lock(secret: $0) : nil } }
    }

    static func keep(_ lock: Lock, for user: String) -> Bool {
        var q = item(user)
        q[kSecAttrAccount as String] = lock.id
        q[kSecValueData as String] = lock.secret
        q[kSecAttrLabel as String] = "Nines backup key"
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return [errSecSuccess, errSecDuplicateItem].contains(SecItemAdd(q as CFDictionary, nil))
    }

    /// Only once the account is gone.
    static func forget(_ user: String) { SecItemDelete(item(user) as CFDictionary) }
}
