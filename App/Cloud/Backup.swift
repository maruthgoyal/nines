import Foundation
import Observation

/// Copies what they log to their account, so a lost phone doesn't take it with it.
///
/// The phone is what counts: it works offline and never waits for this. Each change is noted in the database
/// together with the change itself (see `RecordStore.isBackedUp`), so closing the app can't lose track of one.
@MainActor @Observable
final class Backup {
    private(set) var problem: String?
    private(set) var lastDone: Date?

    /// Everything's sent, so the coach can be told how things stand now.
    @ObservationIgnored var onSent: (() -> Void)?

    @ObservationIgnored let records: RecordStore
    @ObservationIgnored private let call: (String, String, Data?) async throws -> Data
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private var sending: Task<Void, Never>?
    @ObservationIgnored private var stopped = false

    init(records: RecordStore, call: @escaping (String, String, Data?) async throws -> Data) {
        self.records = records
        self.call = call
        records.isBackedUp = true
        records.onChange = { [weak self] in self?.soon() }
    }

    func stop() {
        stopped = true
        records.onChange = nil
        waiting?.cancel()
    }

    /// A few seconds after the last change, so a workout's taps go together.
    private func soon() {
        waiting?.cancel()
        waiting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { await self?.send() }
        }
    }

    /// Sends everything the server hasn't got. Calls while it's busy wait for the same run.
    func send() async {
        if let s = sending { return await s.value }
        let t = Task { await sendAll() }
        sending = t
        await t.value
        sending = nil
    }

    private func sendAll() async {
        var sent = false
        do {
            while !stopped, case let changes = try records.outgoing(), !changes.isEmpty {
                let rev = try JSON(parsing: await call("POST", "/v1/sync/push", RecordStore.Change.body(changes)))["rev"]?.int ?? 0
                records.sent(changes)
                sent = true
                // Anything another phone saved in between is still to be fetched, so the mark only moves when there's no gap.
                if rev == records.rev + changes.count { records.rev = rev }
            }
            problem = nil
            lastDone = .now
            if sent { onSent?() }
        } catch is CancellationError {} catch { problem = error.spoken }
    }

    /// Brings in what another phone saved. True when something here changed.
    func fetch(upTo newest: Int) async throws -> Bool {
        var changed = false
        while !stopped, records.rev < newest {
            let page = try JSON(parsing: await call("GET", "/v1/sync/pull?since=\(records.rev)", nil))
            let changes = (page["changes"]?.array ?? []).compactMap(RecordStore.Change.init)
            if try records.take(changes) { changed = true }
            guard let rev = page["rev"]?.int, rev > records.rev else { break }
            records.rev = rev
        }
        return changed
    }
}

extension RecordStore {
    /// One record on its way to or from the server. No payload means it was deleted.
    struct Change: Equatable {
        var kind: Kind
        var key: String
        var order: Double
        var payload: Data?
        /// When it was noted, to tell whether it changed again while it was being sent.
        var stamp = 0.0

        init(kind: Kind, key: String, order: Double, payload: Data?, stamp: Double) {
            self.kind = kind; self.key = key; self.order = order; self.payload = payload; self.stamp = stamp
        }
        /// A kind this version doesn't know is left for one that does.
        init?(_ j: JSON) {
            guard let kind = j["kind"]?.string.flatMap(Kind.init), kind.isSynced, let key = j["key"]?.string else { return nil }
            let p = j["payload"]
            self.init(kind: kind, key: key, order: j["order"]?.double ?? 0, payload: p == nil || p == .null ? nil : p!.data, stamp: 0)
        }

        /// The payloads go out exactly as they were saved. So does the order: rounded, texts from the same instant would trade places.
        static func body(_ all: [Change]) -> Data {
            var out = Data(#"{"changes":["#.utf8)
            for (i, c) in all.enumerated() {
                if i > 0 { out.append(contentsOf: ",".utf8) }
                out.append(contentsOf: #"{"kind":"\#(c.kind.rawValue)","key":\#(JSON.string(c.key).text),"order":\#(c.order.isFinite ? "\(c.order)" : "0")"#.utf8)
                if let p = c.payload { out.append(contentsOf: #","payload":"#.utf8); out.append(p) }
                out.append(contentsOf: "}".utf8)
            }
            out.append(contentsOf: "]}".utf8)
            return out
        }
    }
}
