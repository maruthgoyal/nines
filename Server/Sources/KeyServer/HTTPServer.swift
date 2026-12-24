import Foundation
import Network

public struct HTTPRequest: Sendable {
    public var method: String
    /// As sent, including any query.
    public var path: String
    /// Names in lowercase.
    public var headers: [String: String]
    public var body = Data()
}

/// A small HTTP/1.1 server that only this Mac can reach. One request per connection.
public final class HTTPServer: @unchecked Sendable {
    public typealias Handler = @Sendable (HTTPRequest, HTTPReply) -> Void

    private let listener: NWListener
    private let queue = DispatchQueue(label: "nines-server.http")
    private let handler: Handler

    /// Port 0 picks a free one.
    public init(port: UInt16, handler: @escaping Handler) throws {
        let p = NWParameters.tcp
        // Only 127.0.0.1. Other devices come in through Tailscale, never straight to this port.
        p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port) ?? .any)
        p.allowLocalEndpointReuse = true
        listener = try NWListener(using: p)
        self.handler = handler
    }

    /// Returns the port once it's listening.
    public func start(onFailure: @escaping @Sendable (Error) -> Void = { _ in }) async throws -> UInt16 {
        listener.newConnectionHandler = { [queue, handler] in HTTPReply($0, queue: queue, handler: handler).start() }
        return try await withCheckedThrowingContinuation { c in
            // Only touched on the queue.
            nonisolated(unsafe) var waiting: CheckedContinuation<UInt16, Error>? = c
            @Sendable func finish(_ r: Result<UInt16, Error>) { waiting?.resume(with: r); waiting = nil }
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready: finish(.success(listener.port?.rawValue ?? 0))
                case .failed(let e), .waiting(let e):
                    if waiting == nil { onFailure(e) }
                    listener.cancel()
                    finish(.failure(e))
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    public func stop() { listener.cancel() }
}

/// One connection: reads its request, then carries the answer back. Safe to call from any thread.
public final class HTTPReply: @unchecked Sendable {
    /// What the Claude API itself accepts.
    static let largestBody = 32 * 1024 * 1024
    static let largestHead = 64 * 1024
    static let secondsToArrive = 300.0

    private let connection: NWConnection
    private let queue: DispatchQueue
    private let handler: HTTPServer.Handler
    private var buffer = Data()
    private var request: HTTPRequest?
    private var expected = 0
    private var handled = false, sentHead = false, closed = false
    private var closeAction: (@Sendable () -> Void)?

    init(_ connection: NWConnection, queue: DispatchQueue, handler: @escaping HTTPServer.Handler) {
        self.connection = connection
        self.queue = queue
        self.handler = handler
    }

    // MARK: Answering

    /// Runs once if the other side goes away before the answer is finished.
    public func onClose(_ action: @escaping @Sendable () -> Void) {
        queue.async { if self.closed { action() } else { self.closeAction = action } }
    }

    /// Starts an answer that arrives in pieces.
    public func begin(_ status: Int, _ headers: [String: String]) {
        queue.async {
            guard !self.sentHead, !self.closed else { return }
            self.sentHead = true
            self.write(Self.head(status, headers.merging(["transfer-encoding": "chunked"]) { $1 }))
        }
    }

    public func send(_ data: Data) {
        queue.async {
            guard self.sentHead, !self.closed, !data.isEmpty else { return }
            self.write(Data((String(data.count, radix: 16) + "\r\n").utf8) + data + Data("\r\n".utf8))
        }
    }

    public func end() { queue.async { self.finish(Data("0\r\n\r\n".utf8)) } }

    /// Drops the connection without a proper ending, so a reply that broke off can't pass for a whole one.
    /// Closing isn't enough: URLSession takes a reply that stops between two pieces as finished. So this announces one more and never sends it.
    public func abort() { queue.async { if self.sentHead { self.finish(Data("1\r\n".utf8)) } else { self.close() } } }

    public func answer(_ status: Int, _ headers: [String: String] = [:], _ body: Data = Data()) {
        queue.async {
            guard !self.sentHead else { return }
            self.sentHead = true
            self.finish(Self.head(status, headers.merging(["content-length": String(body.count)]) { $1 }) + body)
        }
    }

    // MARK: The connection

    func start() {
        connection.stateUpdateHandler = { state in
            switch state {
            case .failed, .cancelled: self.close()
            default: break
            }
        }
        connection.start(queue: queue)
        read()
        queue.asyncAfter(deadline: .now() + Self.secondsToArrive) { [weak self] in
            if let self, !handled { close() }
        }
    }

    private func read() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { data, _, done, error in
            guard !self.closed else { return }
            // Once the request is in, reading only serves to notice the other side leaving.
            if let data, !self.handled { self.buffer.append(data); self.parse() }
            if done || error != nil { self.close() } else { self.read() }
        }
    }

    private func parse() {
        if request == nil {
            guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else {
                if buffer.count > Self.largestHead { refuse(431) }
                return
            }
            guard end.lowerBound - buffer.startIndex <= Self.largestHead else { return refuse(431) }
            guard let r = Self.parseHead(buffer[..<end.lowerBound]) else { return refuse(400) }
            buffer = Data(buffer[end.upperBound...])
            if r.headers["transfer-encoding"] != nil { return refuse(411) }
            if let length = r.headers["content-length"] {
                guard !length.isEmpty, length.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(length) else { return refuse(400) }
                guard n <= Self.largestBody else { return refuse(413) }
                expected = n
            }
            request = r
            if r.headers["expect"]?.lowercased() == "100-continue" { write(Data("HTTP/1.1 100 Continue\r\n\r\n".utf8)) }
        }
        guard var r = request, buffer.count >= expected else { return }
        r.body = Data(buffer.prefix(expected))
        buffer = Data()
        handled = true
        handler(r, self)
    }

    static func parseHead(_ data: Data) -> HTTPRequest? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let lines = text.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ", omittingEmptySubsequences: false)
        guard first.count == 3, !first[0].isEmpty, first[1].hasPrefix("/"), first[2].hasPrefix("HTTP/1.") else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { return nil }
            let name = line[..<colon].lowercased()
            // Two values for one name is how a request says one thing to one reader and another to the next.
            guard !name.isEmpty, !name.contains(where: \.isWhitespace), headers[name] == nil else { return nil }
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        return HTTPRequest(method: String(first[0]), path: String(first[1]), headers: headers)
    }

    private func refuse(_ status: Int) {
        handled = true
        buffer = Data()
        answer(status)
    }

    private static func head(_ status: Int, _ headers: [String: String]) -> Data {
        var s = "HTTP/1.1 \(status) \(HTTPURLResponse.localizedString(forStatusCode: status))\r\nconnection: close\r\n"
        for (name, value) in headers.sorted(by: { $0.key < $1.key }) {
            s += "\(name): \(value.filter { !$0.isNewline })\r\n"
        }
        return Data((s + "\r\n").utf8)
    }

    private func write(_ data: Data) {
        connection.send(content: data, completion: .contentProcessed { if $0 != nil { self.close() } })
    }

    private func finish(_ last: Data) {
        guard sentHead, !closed else { return }
        closeAction = nil
        connection.send(content: last, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in self.close() })
    }

    private func close() {
        guard !closed else { return }
        closed = true
        handled = true
        connection.stateUpdateHandler = nil   // it holds on to this object
        connection.cancel()
        let action = closeAction
        closeAction = nil
        action?()
    }
}
