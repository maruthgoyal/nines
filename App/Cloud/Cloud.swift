import CryptoKit
import DeviceCheck
import Foundation
import Observation
import UIKit

/// Who's signed in, and what they have. The server decides both. This keeps the last answer, so the app also opens offline.
@MainActor @Observable
final class Cloud {
    private(set) var signedIn: SignedIn?
    /// The server no longer knows this phone. Everything saved stays, but the coach and the backup need them to sign in again.
    private(set) var isExpired = false

    var me: Me? { signedIn?.account }
    var server: Server { Server(token: signedIn?.token) }

    /// Read from other threads while a request is made.
    @ObservationIgnored private let token = Locked<String?>(nil)
    var currentToken: @Sendable () -> String? { { [token] in token.value } }

    init() {
        signedIn = Keychain.signedIn
        token.value = signedIn?.token
    }

    private func take(_ s: SignedIn?) throws {
        guard Keychain.set(s) else { throw StoreError("Couldn't save your sign-in to the Keychain. Try again.") }
        signedIn = s
        token.value = s?.token
        isExpired = false
    }
    /// An answer about the account that asked. By the time a slow one is here, someone else may have signed in.
    private func take(_ method: String, _ path: String, _ body: JSON? = nil) async throws {
        let asked = signedIn?.token, d = try await call(method, path, body)
        guard let t = signedIn?.token else { return }
        guard t == asked else { throw CancellationError() }
        try take(SignedIn(token: t, account: JSON.decoder.decode(Me.self, from: d)))
    }

    /// Every request about the account goes through here, so a sign-in that has run out is noticed wherever it happens.
    @discardableResult
    func call(_ method: String, _ path: String, _ body: JSON? = nil) async throws -> Data { try await call(method, path, raw: body?.data) }
    @discardableResult
    func call(_ method: String, _ path: String, raw body: Data?) async throws -> Data {
        let asked = signedIn?.token
        do { return try await server.call(method, path, raw: body) } catch let e as ServerError where e.status == 401 {
            if asked == signedIn?.token { isExpired = true }
            throw e
        }
    }

    // MARK: Signing in and out

    /// A random value that comes back inside Apple's answer, so an old answer can't be used again.
    static func nonce() -> String { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).base64EncodedString() } }
    static func hashed(_ nonce: String) -> String { SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined() }

    func signIn(identity: String, code: String?, nonce: String) async throws {
        try await signIn("/v1/auth/apple", .obj(["identity_token": .string(identity), "authorization_code": code.map { .string($0) }, "nonce": .string(nonce), "device": .string(UIDevice.current.model), "phone": await Self.phone().map { .string($0) }]))
    }
    /// Lets the server ask Apple whether this phone has had its free trial. It can't tell which phone it is.
    nonisolated private static func phone() async -> String? {
        guard DCDevice.current.isSupported else { return nil }
        return try? await DCDevice.current.generateToken().base64EncodedString()
    }
    #if DEBUG
    /// Only a server started with DEV_LOGIN=1 answers this one.
    func signInForDevelopment(_ name: String) async throws { try await signIn("/v1/auth/dev", ["name": .string(name), "device": "Simulator"]) }
    #endif
    private func signIn(_ path: String, _ body: JSON) async throws {
        try take(JSON.decoder.decode(SignedIn.self, from: await Server().call("POST", path, body)))
    }

    func agree() async throws { try await take("POST", "/v1/account/consent") }
    func refresh() async throws { try await take("GET", "/v1/account") }

    func signOut() {
        // If this doesn't get through, the session runs out by itself.
        let s = server
        Task { try? await s.call("POST", "/v1/auth/signout") }
        try? take(nil as SignedIn?)
    }
    func delete() async throws {
        try await call("DELETE", "/v1/account")
        try? take(nil as SignedIn?)
    }

    // MARK: Plans

    func bought(_ transaction: String) async throws { try await take("POST", "/v1/billing/apple", ["signed_transaction": .string(transaction)]) }

    // MARK: The backup

    /// Throws the backup away, for someone who lost the key to it.
    func dropBackup() async throws { try await take("DELETE", "/v1/sync") }

    /// Everything about them, as a file to save or share: the account as the server knows it, and what's in the backup from this phone,
    /// which is the only one of the two that can read it.
    func export(_ rows: [RecordStore.Change]) async throws -> URL {
        var all = try JSON(parsing: await call("GET", "/v1/account/export"))
        all["records"] = .array(rows.compactMap { try? JSON(parsing: $0.json) })
        let file = URL.temporaryDirectory.appending(path: "Nines export.json")
        try all.data.write(to: file, options: [.atomic, .completeFileProtection])
        return file
    }

    #if DEBUG
    /// Someone made up, for tests.
    static func pretend() {
        var me = Me(id: "3f6c1d1e-0000-4000-8000-000000000001", email: "sam@example.com", plan: .init(source: "trial", renews: false), usage: .init(used: 0.2), consented: true, rev: 0)
        FakeServer.set(&me)
        Keychain.set(SignedIn(token: "nines_made-up", account: me))
    }
    #endif
}

final class Locked<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var inside: T
    init(_ v: T) { inside = v }
    var value: T {
        get { lock.withLock { inside } }
        set { lock.withLock { inside = newValue } }
    }
}
