#if DEBUG
import Foundation

/// `-net offline|cut|busy|badkey|nocredit|refusal`: Claude's side of the connection goes wrong, without a real request being sent.
///
/// `-net script` answers with the demo coach through the real live client, so the whole live path can be tried without a key.
/// `-fail offline@3,hang@5` makes the 3rd and 5th different request go wrong until the person tries again.
/// `-split 1` finishes setup in two steps, the plan first, so it can go wrong in between.
/// `REPLIES` in the environment is a JSON list of replies, each a list of content blocks, used before the demo coach's own.
final class BadNetwork: URLProtocol {
    static let mode = UserDefaults.standard.string(forKey: "net")

    override class func canInit(with request: URLRequest) -> Bool { mode != nil && request.url?.host == "api.anthropic.com" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        func head(_ status: Int) { client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed) }
        func body(_ s: String) { client?.urlProtocol(self, didLoad: Data(s.utf8)) }
        func fail(_ status: Int, _ message: String) {
            head(status); body(#"{"type":"error","error":{"type":"made_up","message":"\#(message)"}}"#); client?.urlProtocolDidFinishLoading(self)
        }
        func event(_ json: String) -> String { "event: x\ndata: \(json)\n\n" }
        let start = event(#"{"type":"message_start","message":{"usage":{"input_tokens":1}}}"#)
        var mode = Self.mode, whole = ""
        if mode == "script" {
            let r = Script.answer(request, event: event)
            mode = r.problem; whole = r.body
        }
        switch mode {
        case nil:
            head(200); body(start + whole); client?.urlProtocolDidFinishLoading(self)
        case "hang":
            head(200); body(start + String(whole.prefix(whole.count / 2)))   // and then nothing, until the app is closed
        case "break":
            head(200); body(start + String(whole.prefix(whole.count / 2))); Thread.sleep(forTimeInterval: 0.3)
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
        case "busy": fail(529, "Overloaded")
        case "badkey": fail(401, "invalid x-api-key")
        case "nocredit": fail(400, "Your credit balance is too low to access the Anthropic API.")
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
        nonisolated(unsafe) private static var given: [String: JSON] = [:]
        private static let lock = NSLock()
        private static let problems: [Int: String] = Dictionary(uniqueKeysWithValues: (UserDefaults.standard.string(forKey: "fail") ?? "").split(separator: ",").compactMap {
            let p = $0.split(separator: "@"); return p.count == 2 ? Int(p[1]).map { ($0, String(p[0])) } : nil
        })

        static func answer(_ r: URLRequest, event: (String) -> String) -> (problem: String?, body: String) {
            var data = r.httpBody ?? Data()
            if let s = r.httpBodyStream {
                s.open(); defer { s.close() }
                var buffer = [UInt8](repeating: 0, count: 65536)
                while case let n = s.read(&buffer, maxLength: buffer.count), n > 0 { data.append(contentsOf: buffer[0..<n]) }
            }
            guard let request = try? JSON(parsing: data) else { return ("offline", "") }
            lock.lock(); defer { lock.unlock() }
            let id = request["messages"]?.text ?? ""
            if !seen.contains(id) { seen.append(id) }
            tries[id, default: 0] += 1
            // The app quietly tries a dropped connection three times before it says anything.
            let problem = problems[seen.firstIndex(of: id)! + 1].flatMap { tries[id]! <= ($0 == "break" ? 3 : 1) ? $0 : nil }
            var content: JSON
            let messages = request["messages"]?.array ?? []
            if let g = given[id] { content = g }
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
            var out = ""
            let blocks = content.array ?? []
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
            return (problem, out)
        }
    }
}
#endif
