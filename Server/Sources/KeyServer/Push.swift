import CryptoKit
import Foundation

/// Sends notifications through Apple. Apple carries what they say, so nothing goes in one but the coach's own text.
public actor Push {
    public struct Setup: Codable, Sendable, Equatable {
        /// The key file from Apple, AuthKey_….p8.
        public var key: String
        public var keyID: String
        public var team: String
        public init(key: String, keyID: String, team: String) { self.key = key; self.keyID = keyID; self.team = team }
    }
    /// One phone, as it describes itself.
    public struct Phone: Codable, Sendable, Equatable {
        public var token: String
        public var topic: String
        /// Copies installed from Xcode use Apple's test service.
        public var sandbox: Bool
        /// The file to play, or none.
        public var sound: String?
        public init(token: String, topic: String, sandbox: Bool, sound: String? = nil) { self.token = token; self.topic = topic; self.sandbox = sandbox; self.sound = sound }
        var isSound: Bool { (32...200).contains(token.count) && token.allSatisfy(\.isHexDigit) && !topic.isEmpty && topic.count < 200 && topic.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || ".-".contains($0)) } }
    }
    public enum Outcome: Sendable, Equatable {
        case sent
        /// That phone doesn't have the app any more, or has a new address.
        case gone
        /// Apple's reason.
        case refused(String)
        case unreachable
    }

    private let setup: Setup
    private let signing: P256.Signing.PrivateKey
    private let service: @Sendable (Bool) -> URL
    private let session = URLSession(configuration: .ephemeral)
    private let now: @Sendable () -> Date
    private var token: (text: String, made: Date)?

    public init(_ setup: Setup, service: @escaping @Sendable (Bool) -> URL = { URL(string: $0 ? "https://api.sandbox.push.apple.com" : "https://api.push.apple.com")! }, now: @escaping @Sendable () -> Date = { .now }) throws {
        self.setup = setup; self.service = service; self.now = now
        signing = try P256.Signing.PrivateKey(pemRepresentation: setup.key)
    }

    public func text(_ body: String, id: String, at: Date, to p: Phone) async -> Outcome {
        // Apple takes 4 KB in all. The app gets the whole text from this Mac.
        var short = body
        while short.utf8.count > 2500 { short = String(short.dropLast(100)) }
        var aps: [String: Any] = ["alert": ["title": "Coach", "body": short], "thread-id": "coach"]
        if let s = p.sound { aps["sound"] = s }
        return await send(["aps": aps, "coach": ["id": id, "at": at.formatted(.iso8601)]], to: p, type: "alert", lasting: 6 * 3600)
    }

    /// Wakes the app without showing anything, so it can send what's new. iOS may put it off or skip it.
    public func nudge(_ p: Phone) async -> Outcome { await send(["aps": ["content-available": 1]], to: p, type: "background", lasting: 60) }

    private func send(_ payload: [String: Any], to p: Phone, type: String, lasting: Double) async -> Outcome {
        guard p.isSound, let body = try? JSONSerialization.data(withJSONObject: payload), let bearer = try? bearer() else { return .refused("Unreadable") }
        var r = URLRequest(url: service(p.sandbox).appending(path: "3/device/\(p.token)"))
        r.httpMethod = "POST"
        r.httpBody = body
        r.timeoutInterval = 20
        r.setValue("bearer \(bearer)", forHTTPHeaderField: "authorization")
        r.setValue(p.topic, forHTTPHeaderField: "apns-topic")
        r.setValue(type, forHTTPHeaderField: "apns-push-type")
        r.setValue(type == "alert" ? "10" : "5", forHTTPHeaderField: "apns-priority")
        r.setValue(String(Int(now().timeIntervalSince1970 + lasting)), forHTTPHeaderField: "apns-expiration")
        guard let (d, response) = try? await session.data(for: r, delegate: StaysPut()), let status = (response as? HTTPURLResponse)?.statusCode else { return .unreachable }
        if status == 200 { return .sent }
        struct Answer: Decodable { var reason: String }
        let reason = (try? JSONDecoder().decode(Answer.self, from: d))?.reason ?? "\(status)"
        if reason == "ExpiredProviderToken" { token = nil }
        return status == 410 || ["BadDeviceToken", "DeviceTokenNotForTopic", "Unregistered"].contains(reason) ? .gone : status >= 500 ? .unreachable : .refused(reason)
    }

    /// Apple wants it renewed at least every hour, and at most every 20 minutes.
    private func bearer() throws -> String {
        if let t = token, now().timeIntervalSince(t.made) < 2400 { return t.text }
        let at = now()
        let t = try JWT.make(kid: setup.keyID, claims: ["iss": setup.team, "iat": Int(at.timeIntervalSince1970)]) { try signing.signature(for: $0).rawRepresentation }
        token = (t, at)
        return t
    }

    /// Asks Apple to deliver to a phone that doesn't exist. A working key gets told so; a wrong one is turned away first.
    public func check(topic: String) async -> String? {
        var refused: [String] = []
        for sandbox in [false, true] {
            switch await send(["aps": ["content-available": 1]], to: Phone(token: String(repeating: "0", count: 64), topic: topic, sandbox: sandbox), type: "background", lasting: 0) {
            case .sent, .gone: if !sandbox { return nil }
            case .refused(let why): refused.append(why)
            case .unreachable: return "Couldn't reach Apple to check the key."
            }
        }
        return refused.count == 2 ? "Apple turned the key down (\(refused[0]))." : "That key only works for copies installed from Xcode (\(refused[0])). TestFlight copies need one for Production."
    }
}
