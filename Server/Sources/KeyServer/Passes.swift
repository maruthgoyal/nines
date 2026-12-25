import CryptoKit
import Foundation

/// Short-lived Claude tokens (Anthropic's Workload Identity Federation). This Mac signs a note with a key that can't leave it,
/// and Anthropic answers with a token that can only be used for asking Claude and stops working by itself.
public actor Passes {
    public struct Setup: Codable, Sendable, Equatable {
        /// The rule in the Claude Console, fdrl_…
        public var rule: String
        public var organization: String
        /// Must be exactly what the Console has as the issuer.
        public var issuer: String
        /// How long each signed note is good for. A token lasts at most twice this.
        public var noteSeconds: Double

        public init(rule: String, organization: String, issuer: String, noteSeconds: Double) {
            self.rule = rule; self.organization = organization; self.issuer = issuer; self.noteSeconds = noteSeconds
        }
    }
    public struct Pass: Codable, Sendable, Equatable { public var token: String; public var expires: Date }
    public struct Refused: Error { public var status: Int }

    public static let subject = "nines-server"
    public static let audience = "https://api.anthropic.com"

    private let setup: Setup
    private let signer: Vault.Signer
    private let upstream: URL
    private let session: URLSession
    private let now: @Sendable () -> Date
    private var latest: (pass: Pass, made: Date)?
    private var making: Task<Pass, Error>?

    public init(_ setup: Setup, signer: Vault.Signer, upstream: URL = URL(string: "https://api.anthropic.com")!, now: @escaping @Sendable () -> Date = { .now }) {
        self.setup = setup; self.signer = signer; self.upstream = upstream; self.now = now
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15
        session = URLSession(configuration: c)
    }

    /// For the Console: the public half, which isn't a secret.
    public static func publicKey(_ s: Vault.Signer) -> [String: String] {
        let raw = s.publicKey.rawRepresentation
        return ["kty": "EC", "crv": "P-256", "use": "sig", "alg": "ES256", "kid": name(s), "x": JWT.text(raw.prefix(32)), "y": JWT.text(raw.suffix(32))]
    }
    private static func name(_ s: Vault.Signer) -> String { SHA256.hash(data: s.publicKey.rawRepresentation).prefix(8).map { String(format: "%02x", $0) }.joined() }

    /// One with most of its time left. The phone keeps it for when this Mac can't be reached.
    public func fresh() async throws -> Pass { try await get { $0.expires.timeIntervalSince($1) > ($0.expires.timeIntervalSince($2)) * 0.75 } }
    /// Any that still works for a long answer.
    public func usable() async throws -> Pass { try await get { p, now, _ in p.expires.timeIntervalSince(now) > 900 } }
    /// It was turned down, so the next one is new.
    public func drop(_ token: String) { if latest?.pass.token == token { latest = nil } }

    private func get(_ isGood: (Pass, Date, Date) -> Bool) async throws -> Pass {
        if let l = latest, isGood(l.pass, now(), l.made) { return l.pass }
        if let making { return try await making.value }
        let t = Task { try await make() }
        making = t
        defer { making = nil }
        let p = try await t.value
        latest = (p, now())
        return p
    }

    private func make() async throws -> Pass {
        let at = now(), start = at.timeIntervalSince1970.rounded(.down)
        let note = try JWT.make(kid: Self.name(signer), claims: [
            "iss": setup.issuer, "sub": Self.subject, "aud": Self.audience, "iat": Int(start), "exp": Int(start + setup.noteSeconds), "jti": UUID().uuidString,
        ], sign: signer.sign)
        var r = URLRequest(url: upstream.appending(path: "v1/oauth/token"))
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "content-type")
        r.httpBody = try JSONSerialization.data(withJSONObject: ["grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer", "assertion": note, "federation_rule_id": setup.rule, "organization_id": setup.organization])
        let (d, response) = try await session.data(for: r, delegate: StaysPut())
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        struct Answer: Decodable { var access_token: String; var expires_in: Double }
        guard status == 200, let a = try? JSONDecoder().decode(Answer.self, from: d) else { throw Refused(status: status) }
        return Pass(token: a.access_token, expires: at + a.expires_in)
    }
}
