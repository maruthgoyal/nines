#if DEBUG
import Foundation

/// `-net offline|cut|busy|signedout|trialover|monthover|limit|refusal`: the coach's side of the connection goes wrong, without a real request being sent.
///
/// `-net script` answers with the demo coach through the real live client, so the whole live path can be tried without an account.
/// `-fail offline@3,hang@5` makes the 3rd and 5th different request go wrong until the person tries again.
/// `-split 1` finishes setup in two steps, the plan first, so it can go wrong in between.
/// `-stream 1` sends it the way the real API does: uneven pieces, pauses, thinking, searches. In `REPLIES`, `{"type":"pause","seconds":2}`
/// waits, `{"type":"break"}` drops the connection the first time, and `{"type":"decline"}` ends the reply as declined.
/// `REPLIES` in the environment is a JSON list of replies, each a list of content blocks, used before the demo coach's own.
/// `DRAWN` is the same for the requests that make an animation. Without any left, those never get one.
final class BadNetwork: URLProtocol {
    static let mode = UserDefaults.standard.string(forKey: "net")

    override class func canInit(with request: URLRequest) -> Bool { mode != nil && request.url?.path() == "/v1/messages" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        func head(_ status: Int) { client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed) }
        func body(_ s: String) { client?.urlProtocol(self, didLoad: Data(s.utf8)) }
        func fail(_ status: Int, _ type: String, _ message: String) {
            head(status); body(#"{"type":"error","error":{"type":"\#(type)","message":"\#(message)"}}"#); client?.urlProtocolDidFinishLoading(self)
        }
        func event(_ json: String) -> String { "event: x\ndata: \(json)\n\n" }
        let start = event(#"{"type":"message_start","message":{"usage":{"input_tokens":1}}}"#)
        var mode = Self.mode, whole = ""
        if mode == "script" {
            let r = Script.answer(request, event: event)
            mode = r.problem; whole = r.body
            if mode == nil, UserDefaults.standard.bool(forKey: "stream") {
                head(200); body(start)
                for p in r.pieces {
                    Thread.sleep(forTimeInterval: p.wait)
                    if p.event == "break" { client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost)); return }
                    body(p.event)
                }
                client?.urlProtocolDidFinishLoading(self)
                return
            }
        }
        switch mode {
        case nil:
            head(200); body(start + whole); client?.urlProtocolDidFinishLoading(self)
        case "hang":
            head(200); body(start + String(whole.prefix(whole.count / 2)))   // and then nothing, until the app is closed
        case "break":
            head(200); body(start + String(whole.prefix(whole.count / 2))); Thread.sleep(forTimeInterval: 0.3)
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
        case "busy": fail(529, "overloaded_error", "Your coach is swamped right now. Try again in a minute.")
        case "signedout": fail(401, "authentication_error", "Sign in again.")
        case "trialover": fail(402, "plan_needed", "The free trial on this phone is used up. Pick a plan to keep going.")
        case "monthover": fail(402, "budget_reached", "Your coach has done all it can this month. It's back on January 1.")
        case "limit": fail(403, "coach_resting", "Your coach is out of time for this month. It's back by January 1, maybe sooner. Nothing you wrote is lost.")
        case "refusal":
            head(200); body(start + event(#"{"type":"message_delta","delta":{"stop_reason":"refusal"},"usage":{"output_tokens":1}}"#) + event(#"{"type":"message_stop"}"#))
            client?.urlProtocolDidFinishLoading(self)
        case "cut":
            head(200)
            body(start + event(#"{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#) + event(#"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Alright, here's what I'd do with"}}"#))
            Thread.sleep(forTimeInterval: 2)
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
        default: client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
        }
    }

    private enum Script {
        nonisolated(unsafe) private static var seen: [String] = [], tries: [String: Int] = [:]
        nonisolated(unsafe) private static var replies = ProcessInfo.processInfo.environment["REPLIES"].flatMap { try? JSON(parsing: $0) }?.array ?? []
        nonisolated(unsafe) private static var drawn = ProcessInfo.processInfo.environment["DRAWN"].flatMap { try? JSON(parsing: $0) }?.array ?? []
        nonisolated(unsafe) private static var given: [String: JSON] = [:]
        private static let lock = NSLock()
        private static let problems: [Int: String] = Dictionary(uniqueKeysWithValues: (UserDefaults.standard.string(forKey: "fail") ?? "").split(separator: ",").compactMap {
            let p = $0.split(separator: "@"); return p.count == 2 ? Int(p[1]).map { ($0, String(p[0])) } : nil
        })

        static func answer(_ r: URLRequest, event: (String) -> String) -> (problem: String?, body: String, pieces: [(wait: Double, event: String)]) {
            guard let request = try? JSON(parsing: r.sentBody) else { return ("offline", "", []) }
            lock.lock(); defer { lock.unlock() }
            let id = request["messages"]?.text ?? ""
            if !seen.contains(id) { seen.append(id) }
            tries[id, default: 0] += 1
            // The app quietly tries a dropped connection three times before it says anything.
            let problem = problems[seen.firstIndex(of: id)! + 1].flatMap { tries[id]! <= ($0 == "break" ? 3 : 1) ? $0 : nil }
            var content: JSON
            let messages = request["messages"]?.array ?? []
            if let g = given[id] { content = g }
            else if request["tools"]?.array?.contains(where: { $0["name"]?.string == "animate" }) == true { content = drawn.isEmpty ? [["type": "text", "text": "I can't."]] : drawn.removeFirst() }
            else if !replies.isEmpty {
                content = replies.removeFirst()
                // `FIRST_ID` stands for the first id in what the app just answered.
                if let m = messages.last?.text.replacingOccurrences(of: "\\", with: "").firstMatch(of: /"id": ?"([^"]+)"/), let c = try? JSON(parsing: content.text.replacingOccurrences(of: "FIRST_ID", with: String(m.1))) { content = c }
            } else { content = .array(DemoModel().content(for: messages)) }
            if UserDefaults.standard.bool(forKey: "split"), given[id] == nil {
                func calls(_ c: JSON?) -> [String] { c?.array?.compactMap { $0["type"]?.string == "tool_use" ? $0["name"]?.string : nil } ?? [] }
                let before = calls(messages.dropLast().last?["content"]), now = calls(content)
                if now.contains("finish_onboarding") { content = .array((content.array ?? []).filter { $0["name"]?.string != "finish_onboarding" }) }
                else if before.contains("set_plan"), !before.contains("finish_onboarding") { content = [["type": "tool_use", "id": "demo_finish", "name": "finish_onboarding", "input": [:]]] }
            }
            given[id] = content
            var out = "", pieces: [(wait: Double, event: String)] = []
            let first = tries[id] == 1
            var blocks = content.array ?? []
            let declined = blocks.contains { $0["type"]?.string == "decline" }
            if UserDefaults.standard.bool(forKey: "stream") { pieces = Self.pieces(blocks, first: first, event: event) }
            blocks.removeAll { ["pause", "break", "decline"].contains($0["type"]?.string ?? "") }
            for (i, b) in blocks.enumerated() {
                func send(_ j: JSON) { out += event(j.text) }
                if b["type"]?.string == "tool_use" {
                    var empty = b; empty["input"] = [:]
                    send(["type": "content_block_start", "index": .num(i), "content_block": empty])
                    send(["type": "content_block_delta", "index": .num(i), "delta": ["type": "input_json_delta", "partial_json": .string((b["input"] ?? [:]).text)]])
                } else {
                    send(["type": "content_block_start", "index": .num(i), "content_block": ["type": "text", "text": ""]])
                    send(["type": "content_block_delta", "index": .num(i), "delta": ["type": "text_delta", "text": b["text"] ?? ""]])
                }
                send(["type": "content_block_stop", "index": .num(i)])
            }
            let stop = blocks.contains { $0["type"]?.string == "tool_use" } ? "tool_use" : "end_turn"
            out += event((["type": "message_delta", "delta": ["stop_reason": .string(stop)]] as JSON).text) + event(#"{"type":"message_stop"}"#)
            pieces.append((0.05, event((["type": "message_delta", "delta": ["stop_reason": .string(declined ? "refusal" : stop)]] as JSON).text) + event(#"{"type":"message_stop"}"#)))
            return (problem, out, pieces)
        }

        /// Uneven but the same every time, so two builds can be compared.
        private static func pieces(_ blocks: [JSON], first: Bool, event: (String) -> String) -> [(wait: Double, event: String)] {
            var out: [(wait: Double, event: String)] = [(0.6, event(#"{"type":"ping"}"#))], n = 7, i = 0
            func next(_ m: Int) -> Int { n = (n * 73 + 41) % 1009; return n % m }
            func send(_ wait: Double, _ j: JSON) { out.append((wait, event(j.text))) }
            for b in blocks {
                let type = b["type"]?.string ?? ""
                switch type {
                case "pause": out.append((b["seconds"]?.double ?? 1, event(#"{"type":"ping"}"#))); continue
                case "break": if first { out.append((0.2, "break")); return out }; continue
                case "decline": continue
                case "text", "thinking":
                    let key = type, whole = Array(b[key]?.string ?? "")
                    send(0.05, ["type": "content_block_start", "index": .num(i), "content_block": .obj(["type": .string(type), key: ""])])
                    var at = 0
                    while at < whole.count {
                        let k = min(whole.count - at, 2 + next(28))
                        send([0.02, 0.03, 0.05, 0.09, 0.03, 0.3][next(6)], ["type": "content_block_delta", "index": .num(i), "delta": .obj(["type": .string(type + "_delta"), key: .string(String(whole[at..<at + k]))])])
                        at += k
                    }
                    if let c = b["citation"] { send(0.02, ["type": "content_block_delta", "index": .num(i), "delta": ["type": "citations_delta", "citation": c]]) }
                case "tool_use", "server_tool_use":
                    var empty = b; empty["input"] = [:]
                    send(0.15, ["type": "content_block_start", "index": .num(i), "content_block": empty])
                    let raw = Array((b["input"] ?? [:]).text)
                    for at in stride(from: 0, to: raw.count, by: 24) { send(0.06, ["type": "content_block_delta", "index": .num(i), "delta": ["type": "input_json_delta", "partial_json": .string(String(raw[at..<min(raw.count, at + 24)]))]]) }
                default: send(0.8, ["type": "content_block_start", "index": .num(i), "content_block": b])
                }
                send(0.02, ["type": "content_block_stop", "index": .num(i)])
                i += 1
            }
            return out
        }
    }
}
#endif
