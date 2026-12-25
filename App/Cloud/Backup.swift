import Foundation
import Observation

/// Copies what they log to their account, so a lost phone doesn't take it with it.
///
/// The phone is what counts: it works offline and never waits for this. Each change is noted in the database
/// together with the change itself (see `RecordStore.isBackedUp`), so closing the app can't lose track of one.
///
/// Everything is locked on the phone first (see `Lock`). Nothing goes out until there's a key.
@MainActor @Observable
final class Backup {
    private(set) var problem: String?
    private(set) var lastDone: Date?
    /// The backup is locked, and this phone doesn't have the key to it.
    var needsKey = false

    @ObservationIgnored private(set) var lock: Lock?
    @ObservationIgnored let records: RecordStore
    @ObservationIgnored private let call: (String, String, Data?) async throws -> Data
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private var sending: Task<Void, Never>?
    @ObservationIgnored private var stopped = false

    init(records: RecordStore, lock: Lock? = nil, call: @escaping (String, String, Data?) async throws -> Data) {
        self.records = records
        self.lock = lock
        self.call = call
        records.isBackedUp = true
        records.onChange = { [weak self] in self?.soon() }
    }

    func stop() {
        stopped = true
        records.onChange = nil
        waiting?.cancel()
    }

    /// From now on everything is locked with this one. `isNew` when the server has nothing locked with it yet, so it gets everything.
    func use(_ l: Lock, isNew: Bool) {
        needsKey = false
        lock = l
        // With the same key, everything is on its way already, unless the server has thrown its copy away.
        let all = isNew ? records.lockedWith != l.id || records.waiting == 0 : records.lockedWith != nil && records.lockedWith != l.id
        if all { records.resendAll(from: records.rev) }
        if records.lockedWith != l.id { records.lockedWith = l.id }
    }

    /// The account couldn't be reached. Without a key, or with one these records don't know yet, nothing is even tried, so this is all there is to say why nothing goes out.
    func missed(_ e: Error) { if lock == nil || records.lockedWith != lock?.id, !(e is CancellationError) { problem = e.spoken } }

    /// Asks the server how far it is. The answer comes back only if the server went back to an older copy of itself, and needs everything again.
    ///
    /// What counts is how far this phone was before it asked. A change can go out while the answer is on its way, and then the answer
    /// is only late. An answer from last time says nothing either, so offline there's none.
    func older(_ ask: () async throws -> Int?) async throws -> Int? {
        let seen = records.rev
        guard let newest = try await ask(), newest < seen else { return nil }
        return newest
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
        guard let lock, records.lockedWith == lock.id else { return }
        do {
            while !stopped, case let changes = try records.outgoing(), !changes.isEmpty {
                let rev = try JSON(parsing: await call("POST", "/v1/sync/push", RecordStore.Change.body(changes, lock)))["rev"]?.int ?? 0
                records.sent(changes)
                // Anything another phone saved in between is still to be fetched, so the mark only moves when there's no gap.
                if rev == records.rev + changes.count { records.rev = rev }
            }
            problem = nil
            lastDone = .now
        } catch is CancellationError {} catch let e as ServerError where e.type == "other_lock" {
            // Another phone locked it first, with a key that isn't here yet. The next look at the account finds out which.
            self.lock = nil
        } catch { problem = error.spoken }
    }

    /// Brings in what another phone saved. True when something here changed.
    func fetch(upTo newest: Int) async throws -> Bool {
        var changed = false, bare = Set<String>()
        // What was saved before backups were locked goes out again, locked, unless that has happened already.
        defer { if !bare.isEmpty { records.resend(bare) } }
        while !stopped, records.rev < newest {
            let page = try JSON(parsing: await call("GET", "/v1/sync/pull?since=\(records.rev)", nil))
            let found = page["changes"]?.array ?? []
            // Reading on without the key would leave these out for good.
            if lock == nil, found.contains(where: { $0["kind"]?.string == Lock.kind }) { throw NeedsKey() }
            let changes = found.compactMap { j -> RecordStore.Change? in
                guard let c = RecordStore.Change(j, lock) else { return nil }
                if j["kind"]?.string == Lock.kind { bare.remove(c.id) } else { bare.insert(c.id) }
                return c
            }
            if try records.take(changes) { changed = true }
            guard let rev = page["rev"]?.int, rev > records.rev else { break }
            records.rev = rev
        }
        return changed
    }
}

/// The backup is there, but the key to it isn't on this phone.
struct NeedsKey: LocalizedError { var errorDescription: String? { "Your backup is locked, and its key isn't on this phone yet." } }

extension RecordStore {
    /// One record on its way to or from the server. No payload means it was deleted.
    struct Change: Equatable {
        var kind: Kind
        var key: String
        var order: Double
        var payload: Data?
        var id: String { "\(kind.rawValue)/\(key)" }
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

        /// From the server. Anything saved before backups were locked is still readable, until the locked copy takes its place.
        init?(_ j: JSON, _ lock: Lock?) {
            guard j["kind"]?.string == Lock.kind else { self.init(j); return }
            guard let lock, let name = j["key"]?.string, let box = j["payload"]?.string.flatMap({ Data(base64Encoded: $0) }), let c = lock.open(box, name: name) else { return nil }
            self = c
        }

        /// The payload stays exactly as it was saved. So does the order: rounded, texts from the same instant would trade places.
        var json: Data {
            var out = Data(#"{"kind":"\#(kind.rawValue)","key":\#(JSON.string(key).text),"order":\#(order.isFinite ? "\(order)" : "0")"#.utf8)
            if let payload { out.append(contentsOf: #","payload":"#.utf8); out.append(payload) }
            out.append(contentsOf: "}".utf8)
            return out
        }

        /// All the server gets to see: which key it was, a name for each that means nothing, and the locked box.
        static func body(_ all: [Change], _ lock: Lock) throws -> Data {
            try JSON.obj(["lock": .string(lock.id), "changes": .array(all.map { c -> JSON in
                try ["kind": .string(Lock.kind), "key": .string(lock.name(c)), "order": 0, "payload": .string(lock.seal(c).base64EncodedString())]
            })]).data
        }
    }
}
