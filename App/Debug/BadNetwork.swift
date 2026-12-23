#if DEBUG
import Foundation

/// `-net offline|cut|busy|badkey|nocredit|refusal`: Claude's side of the connection goes wrong, without a real request being sent.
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
        switch Self.mode {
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
}
#endif
