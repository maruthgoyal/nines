import CryptoKit
import Foundation

/// What the server keeps on disk, each file encrypted with a key that never leaves this Mac's Secure Enclave.
/// The files are no use on another Mac or in a backup, and a new build of the server can still read them.
public struct Vault: Sendable {
    public enum Name: String, Sendable, CaseIterable {
        case claudeKey = "claude-key", push, tokens, book
    }
    struct Damaged: Error {}

    public let folder: URL
    private let agree: @Sendable (P256.KeyAgreement.PublicKey) throws -> SharedSecret
    private let mine: P256.KeyAgreement.PublicKey
    /// Signs the notes that Anthropic exchanges for a short-lived token.
    public let signer: Signer

    public struct Signer: Sendable {
        let publicKey: P256.Signing.PublicKey
        let sign: @Sendable (Data) throws -> Data
    }

    public init(folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        self.folder = folder
        // Readable with the screen locked, once someone has logged in since the Mac started.
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, .privateKeyUsage, nil) else { throw Damaged() }
        if SecureEnclave.isAvailable {
            let lock = try Self.key(folder, "lock", make: { try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access).dataRepresentation }, open: { try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: $0) })
            let pen = try Self.key(folder, "signer", make: { try SecureEnclave.P256.Signing.PrivateKey(accessControl: access).dataRepresentation }, open: { try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: $0) })
            mine = lock.publicKey
            agree = { try lock.sharedSecretFromKeyAgreement(with: $0) }
            signer = Signer(publicKey: pen.publicKey) { try pen.signature(for: $0).rawRepresentation }
        } else {
            // Macs without a Secure Enclave, and test machines.
            let lock = try Self.key(folder, "lock", make: { P256.KeyAgreement.PrivateKey().rawRepresentation }, open: { try P256.KeyAgreement.PrivateKey(rawRepresentation: $0) })
            let pen = try Self.key(folder, "signer", make: { P256.Signing.PrivateKey().rawRepresentation }, open: { try P256.Signing.PrivateKey(rawRepresentation: $0) })
            mine = lock.publicKey
            agree = { try lock.sharedSecretFromKeyAgreement(with: $0) }
            signer = Signer(publicKey: pen.publicKey) { try pen.signature(for: $0).rawRepresentation }
        }
    }

    private static func key<K>(_ folder: URL, _ name: String, make: () throws -> Data, open: (Data) throws -> K) throws -> K {
        let url = folder.appending(path: name + ".key")
        if FileManager.default.fileExists(atPath: url.path) { return try open(Data(contentsOf: url)) }
        let d = try make()
        try write(d, to: url)
        return try open(d)
    }

    private static func write(_ d: Data, to url: URL) throws {
        // Private from the start: the new file only takes the old one's place once it's complete.
        let new = url.appendingPathExtension("new")
        try? FileManager.default.removeItem(at: new)
        guard FileManager.default.createFile(atPath: new.path, contents: d, attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
        guard rename(new.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    private func url(_ n: Name) -> URL { folder.appending(path: n.rawValue + ".sealed") }

    private func secret(_ other: P256.KeyAgreement.PublicKey, _ sender: P256.KeyAgreement.PublicKey, _ n: Name, _ s: SharedSecret) -> SymmetricKey {
        s.hkdfDerivedSymmetricKey(using: SHA256.self, salt: sender.rawRepresentation, sharedInfo: Data("nines-server/\(n.rawValue)".utf8), outputByteCount: 32)
    }

    public func save(_ data: Data, _ n: Name) throws {
        let once = P256.KeyAgreement.PrivateKey()
        let k = secret(mine, once.publicKey, n, try once.sharedSecretFromKeyAgreement(with: mine))
        guard let box = try AES.GCM.seal(data, using: k).combined else { throw Damaged() }
        try Self.write(once.publicKey.rawRepresentation + box, to: url(n))
    }

    public func has(_ n: Name) -> Bool { FileManager.default.fileExists(atPath: url(n).path) }

    /// Nil when it was never saved. Throws when it's there and can't be opened.
    public func read(_ n: Name) throws -> Data? {
        guard has(n) else { return nil }
        let d = try Data(contentsOf: url(n))
        guard d.count > 64 else { throw Damaged() }
        let sender = try P256.KeyAgreement.PublicKey(rawRepresentation: d.prefix(64))
        return try AES.GCM.open(.init(combined: Data(d.dropFirst(64))), using: secret(mine, sender, n, try agree(sender)))
    }

    public func remove(_ n: Name) { try? FileManager.default.removeItem(at: url(n)) }
}

enum JWT {
    static func text(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    static func make(kid: String, claims: [String: Any], sign: (Data) throws -> Data) throws -> String {
        let head = try JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": kid, "typ": "JWT"], options: .sortedKeys)
        let body = text(head) + "." + text(try JSONSerialization.data(withJSONObject: claims, options: .sortedKeys))
        return body + "." + text(try sign(Data(body.utf8)))
    }
}
