import CryptoKit
import DeviceCheck
import Foundation

/// What lets the app talk to Claude by itself, so nothing that's said passes through our server. Only used when the server says so, see `ClaudeClient.isDirect`.
///
/// Apple vouches that this is the real app on a real phone, and Anthropic gives it a pass for an hour. There's no key in the app to steal.
/// https://platform.claude.com/docs, "App Attest". The steps are those of Anthropic's own package, which needs a newer iOS than we do.
actor ClaudePass {
    static let shared = ClaudePass()
    static let home = URL(string: "https://api.anthropic.com")!
    /// Which app this is, from the Claude Console. Not a secret.
    static let client = "clid_01Vjx7dxtmZmKG3dLeMv3LnP"

    struct Saved: Codable, Equatable { var key: String; var token: String; var ends: Date }
    /// Apple's side, and a place to keep the pass. Tests bring their own.
    struct Phone: Sendable {
        var makeKey: @Sendable () async throws -> String
        var vouch: @Sendable (String, Data) async throws -> Data
        var sign: @Sendable (String, Data) async throws -> Data
        var read: @Sendable () -> Saved?
        var write: @Sendable (Saved?) -> Void

        static let real = Phone(makeKey: { try await DCAppAttestService.shared.generateKey() }, vouch: { try await DCAppAttestService.shared.attestKey($0, clientDataHash: $1) },
                                sign: { try await DCAppAttestService.shared.generateAssertion($0, clientDataHash: $1) },
                                read: { Keychain.read(.claude, as: Saved.self) }, write: { Keychain.write(.claude, $0) })
    }

    /// Anthropic or Apple said no, and where. For our log: it holds nothing about the person.
    struct Refused: Error, Equatable { var step: String; var status: Int }

    private let phone: Phone, session: URLSession
    private var saved: Saved?, isRead = false
    private var next: (challenge: Data, ends: Date)?
    private var busy: Task<String, Error>?
    /// Apple and Anthropic both count new keys, so after a failure the next one waits.
    private var notBefore = Date.distantPast, last: Error?

    init(phone: Phone = .real, session: URLSession = URLSession(configuration: .ephemeral)) { self.phone = phone; self.session = session }

    /// The pass, a new one if the old one is about to run out. Everyone who asks meanwhile gets the same.
    func token() async throws -> String {
        if !isRead { saved = phone.read(); isRead = true }
        if let s = saved, s.ends > .now + 60 { return s.token }
        if let busy { return try await busy.value }
        let t = Task { try await renew() }
        busy = t
        defer { busy = nil }
        return try await t.value
    }

    /// Claude didn't take this one.
    func reject(_ token: String) {
        guard saved?.token == token else { return }
        saved?.ends = .distantPast
        phone.write(saved)
    }

    private func renew() async throws -> String {
        guard let key = saved?.key else { return try await register() }
        do { return try await exchange(key) } catch let e as Refused where e.status == 401 {
            // Also the answer when the question was too old, so it gets a second one before the key is given up.
            do { return try await exchange(key) } catch let e as Refused where e.status == 401 { return try await register() }
        }
    }

    /// The first time, or after the phone was erased: a new key, which Apple vouches for.
    private func register() async throws -> String {
        if notBefore > .now, let last { throw last }
        do {
            let key = try await phone.makeKey(), asked = try await challenge(key)
            let proof = try await phone.vouch(key, Data(SHA256.hash(data: asked)))
            let j = try await post("register", "v1/oauth/app-attest/register", JSON.obj(["client_id": .string(Self.client), "key_id": .string(key), "attestation_object": .string(proof.base64EncodedString())]).data)
            return try keep(j, key)
        } catch where !(error is URLError || error is CancellationError) {
            let e = error as? Refused ?? Refused(step: "apple", status: (error as NSError).code)
            last = e; notBefore = .now + (e.status == 429 ? 900 : 60)
            throw e
        }
    }

    private func exchange(_ key: String) async throws -> String {
        guard let id = Data(base64Encoded: key) else { throw Refused(step: "key", status: 401) }
        let asked = try await challenge(key), sum = Data(SHA256.hash(data: Data("anthropic-app-attest-token-v1".utf8) + asked + Data(Self.client.utf8) + id))
        let proof: Data
        // The key is gone from the phone, as after restoring it from a backup.
        do { proof = try await phone.sign(key, sum) } catch let e as DCError { throw Refused(step: "sign", status: e.code == .invalidKey ? 401 : e.code.rawValue) }
        let form = ["grant_type": "urn:anthropic:params:oauth:grant-type:app-attest", "client_id": Self.client, "key_id": key, "assertion": proof.base64EncodedString()]
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let body = form.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: plain)!)" }.joined(separator: "&")
        return try keep(await post("token", "v1/oauth/token", Data(body.utf8), "application/x-www-form-urlencoded"), key)
    }

    private func keep(_ j: JSON, _ key: String) throws -> String {
        guard let t = j["access_token"]?.string, let s = j["expires_in"]?.double else { throw Refused(step: "token", status: 200) }
        saved = Saved(key: key, token: t, ends: .now + s)
        phone.write(saved)
        if let c = j["next_challenge"]?.string.flatMap(Self.bytes), let s = j["next_challenge_expires_in"]?.double { next = (c, .now + s) }
        return t
    }

    /// Something new to sign each time, so an old answer can't be used again.
    private func challenge(_ key: String) async throws -> Data {
        if let n = next { next = nil; if n.ends > .now + 15 { return n.challenge } }
        for _ in 0..<2 {
            let j = try await post("challenge", "v1/oauth/app-attest/challenge", JSON.obj(["client_id": .string(Self.client), "key_id": .string(key)]).data)
            guard let c = j["challenge"]?.string.flatMap(Self.bytes) else { break }
            let left = min(j["expires_in"]?.double ?? 0, 300)
            if left >= 15 { return c }
            // It's one from before that has nearly run out. The one after it is fresh.
            try await Task.sleep(for: .seconds(max(0, left) + 1))
        }
        throw Refused(step: "challenge", status: 200)
    }

    /// Anthropic sends these with the web's letters and without the padding.
    private static func bytes(_ s: String) -> Data? {
        let s = s.replacing("-", with: "+").replacing("_", with: "/").trimmingCharacters(in: ["="])
        return Data(base64Encoded: s + String(repeating: "=", count: (4 - s.count % 4) % 4))
    }

    private func post(_ step: String, _ path: String, _ body: Data, _ type: String = "application/json") async throws -> JSON {
        var r = URLRequest(url: Self.home.appending(path: path))
        r.httpMethod = "POST"; r.httpBody = body; r.timeoutInterval = 30
        r.setValue(type, forHTTPHeaderField: "content-type")
        let (d, answer) = try await session.data(for: r)
        let status = (answer as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status), let j = try? JSON(parsing: d) else { throw Refused(step: step, status: status) }
        return j
    }
}
