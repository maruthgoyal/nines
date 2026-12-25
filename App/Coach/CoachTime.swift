import Foundation

/// How much coach time they have left is kept by our server. When chats go straight to Claude, it doesn't see them, so the app asks before each reply,
/// and says afterwards how many tokens it took. What couldn't be said yet, offline or with the app closed, is said later.
actor CoachTime {
    static let shared = CoachTime()

    struct Start: Sendable { var id: String, user: String }

    private let key: String, saved: UserDefaults
    private var sending: Task<Void, Never>?
    private var over: Set<String> = []

    init(saved: UserDefaults = .standard) { self.saved = saved; key = "coachTime" + Sandbox.suffix }

    /// Reports by the ID of the reply they're about, oldest first.
    private var waiting: [String] {
        get { saved.stringArray(forKey: key) ?? [] }
        set { saved.set(newValue.suffix(200).map { $0 }, forKey: key) }
    }

    func start(_ request: JSON, _ server: Server) async throws -> Start {
        await send(server)
        let most = request["max_tokens"]?.int ?? 32000, tokens = Self.tokens(request)
        // The coach starts a fresh thread when it reads this.
        guard tokens <= 300_000 else { throw ClaudeError.http(status: 400, type: "invalid_request_error", message: "prompt is too long for one message.") }
        do {
            let j = try JSON(parsing: await server.call("POST", "/v1/coach/start", ["model": request["model"] ?? "", "input_tokens": .num(tokens), "max_tokens": .num(most)]))
            guard let id = j["id"]?.string, let user = j["user"]?.string else { throw ClaudeError.incomplete }
            return Start(id: id, user: user)
        } catch let e as ServerError { throw ClaudeError.http(status: e.status, type: e.type, message: e.message) }
    }

    /// Written down first, so closing the app in the middle of a reply doesn't lose it. The newest word on a reply counts,
    /// until the last one: a count from the middle of the reply can get here after it.
    func note(_ s: Start, _ model: JSON?, _ usage: JSON, trouble: String? = nil, why: String? = nil, isLast: Bool = false) {
        guard isLast || !over.contains(s.id) else { return }
        if isLast { over.insert(s.id) }
        let report = JSON.obj(["id": .string(s.id), "model": model, "usage": usage, "trouble": trouble.map(JSON.string), "why": why.map(JSON.string)])
        waiting = waiting.filter { !$0.contains(s.id) } + [report.text]
    }

    func send(_ server: Server) async {
        if let sending { return await sending.value }
        let t = Task {
            // Looked up each time, so one written down meanwhile goes too.
            var tried: Set<String> = []
            while let r = waiting.first(where: { !tried.contains($0) }) {
                tried.insert(r)
                do { try await server.call("POST", "/v1/coach/done", raw: Data(r.utf8)) } catch {
                    // Our side has to be able to read these. One it never will mustn't hold up the rest.
                    guard let e = error as? ServerError, [400, 413].contains(e.status) else { return }
                }
                waiting = waiting.filter { $0 != r }
            }
        }
        sending = t
        await t.value
        sending = nil
    }

    /// Guesses high at how much Claude has to read, to see whether there's room for it.
    static func tokens(_ j: JSON) -> Int {
        switch j {
        case .string(let s): s.utf8.count / 3 + 1
        case .array(let a): a.reduce(0) { $0 + tokens($1) }
        case .object(let m):
            // A picture, or a document of a length nobody knows here.
            if j["type"] == "base64", let media = j["media_type"]?.string { media.hasPrefix("image/") ? 5000 : 100_000 } else { m.reduce(0) { $0 + tokens($1.value) + $1.key.utf8.count / 3 } }
        default: 1
        }
    }
}
