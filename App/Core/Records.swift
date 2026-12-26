import Foundation
import Observation
import SwiftData

/// One row of anything. The coach shapes the data, so the database stays generic:
/// a kind, a key, and a JSON payload decoded into the models above.
@Model
final class Record {
    #Unique<Record>([\.kind, \.key])
    #Index<Record>([\.kind, \.order])
    var kind: String
    var key: String
    var order: Double
    var payload: Data

    init(kind: String, key: String, order: Double, payload: Data) {
        self.kind = kind; self.key = key; self.order = order; self.payload = payload
    }
}

@MainActor @Observable
final class RecordStore {
    enum Kind: String, CaseIterable {
        case profile, prefs, plan, planVersion, entry, honestDay, session, food, measurement, checkIn, chat, wire, thread, queue, drill, mealPlan, milestone
        /// Untouched copies of records that couldn't be read, made just before something new took their place.
        case unreadable
        /// Changes the server hasn't got yet, by "kind/key", and how far this phone has read what's there.
        case outbox, rev

        /// The coach's working notes stay on the phone.
        var isSynced: Bool {
            switch self {
            case .wire, .thread, .queue, .unreadable, .outbox, .rev: false
            default: true
            }
        }
    }

    let container: ModelContainer
    private var context: ModelContext { container.mainContext }
    /// Shown in the app: silently losing someone's log would be the worst bug this app could have.
    private(set) var lastError: String?
    /// Records on disk that this version can't read, as "kind/key". They're left where they are.
    private(set) var unreadable: Set<String> = []
    /// The same since the app opened, also once something new has taken their place. A whole kind that couldn't be fetched is "kind/".
    private(set) var unread: Set<String> = []
    @ObservationIgnored private var unfetched: Set<String> = []
    @ObservationIgnored private var aside: Set<String> = []

    /// `name` nil keeps everything in memory (tests).
    init(name: String?) throws {
        let config: ModelConfiguration
        if let name {
            let dir = URL.applicationSupportDirectory
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            config = ModelConfiguration(name, url: dir.appending(path: "\(name).store"), cloudKitDatabase: .none)
        } else {
            config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        }
        container = try ModelContainer(for: Record.self, configurations: config)
        container.mainContext.autosaveEnabled = false
    }

    private func fetch(_ kind: Kind, key: String) throws -> Record? {
        let k = kind.rawValue
        var d = FetchDescriptor<Record>(predicate: #Predicate { $0.kind == k && $0.key == key })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    func isUnreadable(_ kind: Kind, key: String) -> Bool { unreadable.contains("\(kind.rawValue)/\(key)") || unfetched.contains(kind.rawValue) }

    /// Nothing the app couldn't read is ever overwritten or deleted without a copy.
    private func setAside(_ r: Record) {
        let id = "\(r.kind)/\(r.key)"
        guard unreadable.contains(id) || (unfetched.contains(r.kind) && !aside.contains(id)) else { return }
        context.insert(Record(kind: Kind.unreadable.rawValue, key: "\(id)/\(newID())", order: Date.now.timeIntervalSince1970, payload: r.payload))
        aside.insert(id)
        unreadable.remove(id)
    }

    // MARK: Backup

    /// Notes every change for the server, in the same save as the change itself.
    @ObservationIgnored var isBackedUp = false
    @ObservationIgnored var onChange: (() -> Void)?

    private func note(_ kind: String, _ key: String) throws {
        guard isBackedUp, Kind(rawValue: kind)?.isSynced == true else { return }
        let id = "\(kind)/\(key)", now = Date.now.timeIntervalSinceReferenceDate
        // Two changes in the same instant still get different stamps.
        if let r = try fetch(.outbox, key: id) { r.order = max(now, r.order.nextUp) } else { context.insert(Record(kind: Kind.outbox.rawValue, key: id, order: now, payload: Data())) }
        onChange?()
    }

    /// The most the server takes for one record, before it's locked. Nothing the app makes comes near it.
    static let largest = 500_000

    var waiting: Int {
        let k = Kind.outbox.rawValue
        return (try? context.fetchCount(FetchDescriptor<Record>(predicate: #Predicate { $0.kind == k }))) ?? 0
    }

    /// The oldest changes that still have to be sent, as many as fit in one go.
    func outgoing() throws -> [Change] {
        let k = Kind.outbox.rawValue
        var d = FetchDescriptor<Record>(predicate: #Predicate { $0.kind == k }, sortBy: [SortDescriptor(\.order)])
        d.fetchLimit = 400
        var out: [Change] = [], size = 0
        for n in try context.fetch(d) {
            guard let cut = n.key.firstIndex(of: "/"), let kind = Kind(rawValue: String(n.key[..<cut])) else { context.delete(n); continue }
            let key = String(n.key[n.key.index(after: cut)...])
            guard let r = try fetch(kind, key: key) else { out.append(Change(kind: kind, key: key, order: 0, payload: nil, stamp: n.order)); continue }
            guard r.payload.count <= Self.largest else { context.delete(n); continue }
            size += r.payload.count
            if size > 4_000_000, !out.isEmpty { break }
            out.append(Change(kind: kind, key: key, order: r.order, payload: r.payload, stamp: n.order))
        }
        return out
    }

    /// Everything that belongs in the backup, for their own copy.
    func everything() throws -> [Change] {
        try context.fetch(FetchDescriptor<Record>(sortBy: [SortDescriptor(\.kind), SortDescriptor(\.order)])).compactMap { r in
            guard let k = Kind(rawValue: r.kind), k.isSynced else { return nil }
            return Change(kind: k, key: r.key, order: r.order, payload: r.payload, stamp: 0)
        }
    }

    /// The server has these. One that changed again since stays noted.
    func sent(_ all: [Change]) {
        for c in all { if let n = try? fetch(.outbox, key: "\(c.kind.rawValue)/\(c.key)"), n.order == c.stamp { context.delete(n) } }
        save()
    }

    /// Changes from another phone. What was changed here and not sent yet is newer, so it stays.
    func take(_ all: [Change]) throws -> Bool {
        var changed = false
        for c in all where try fetch(.outbox, key: "\(c.kind.rawValue)/\(c.key)") == nil {
            let r = try fetch(c.kind, key: c.key)
            if let p = c.payload {
                if let r {
                    guard r.payload != p || r.order != c.order else { continue }
                    r.payload = p; r.order = c.order
                } else { context.insert(Record(kind: c.kind.rawValue, key: c.key, order: c.order, payload: p)) }
            } else if let r { context.delete(r) } else { continue }
            changed = true
        }
        try context.save()
        return changed
    }

    /// The server went back to an older copy of itself, or the backup gets a new key, so it gets everything again.
    func resendAll(from newest: Int) {
        resend(nil)
        rev = newest
    }
    /// These, by "kind/key", or everything.
    func resend(_ ids: Set<String>?) {
        let was = isBackedUp
        isBackedUp = true
        let notes = Set(((try? context.fetch(FetchDescriptor<Record>())) ?? []).filter { Kind(rawValue: $0.kind)?.isSynced == true && ids?.contains("\($0.kind)/\($0.key)") != false }.map { [$0.kind, $0.key] })
        for n in notes { try? note(n[0], n[1]) }
        isBackedUp = was
        save()
    }

    /// Puts what came from another app in place of everything here, all or nothing. The backup hears about each change.
    func replaceAll(with rows: [Move.Row]) throws {
        let new = Dictionary(rows.filter { Kind(rawValue: $0.kind)?.isSynced == true }.map { ("\($0.kind)/\($0.key)", $0) }, uniquingKeysWith: { $1 })
        do {
            for r in try context.fetch(FetchDescriptor<Record>()) where r.kind != Kind.outbox.rawValue && r.kind != Kind.rev.rawValue && new["\(r.kind)/\(r.key)"] == nil {
                try note(r.kind, r.key)
                context.delete(r)
            }
            for n in new.values {
                if let r = try fetch(Kind(rawValue: n.kind)!, key: n.key) { r.payload = n.payload; r.order = n.order } else { context.insert(Record(kind: n.kind, key: n.key, order: n.order, payload: n.payload)) }
                try note(n.kind, n.key)
            }
            try context.save()
        } catch { context.rollback(); throw error }
        unreadable = []; unread = []; unfetched = []; aside = []
    }

    /// The key that everything here has gone out with, or is waiting to. Nothing until the first time.
    var lockedWith: String? {
        get { (try? fetch(.rev, key: "lock")).map { String(decoding: $0.payload, as: UTF8.self) } }
        set {
            let id = Data((newValue ?? "").utf8)
            if let r = try? fetch(.rev, key: "lock") { r.payload = id } else { context.insert(Record(kind: Kind.rev.rawValue, key: "lock", order: 0, payload: id)) }
            save()
        }
    }

    /// How much of the account's changes this phone has seen.
    var rev: Int {
        get { (try? fetch(.rev, key: "me")).map { Int($0.order) } ?? 0 }
        set {
            if let r = try? fetch(.rev, key: "me") { r.order = Double(newValue) } else { context.insert(Record(kind: Kind.rev.rawValue, key: "me", order: Double(newValue), payload: Data())) }
            save()
        }
    }

    // MARK: Changing things

    func put<T: Encodable>(_ kind: Kind, key: String, order: Double = 0, _ value: T) {
        do {
            let data = try JSON.encoder.encode(value)
            if let r = try fetch(kind, key: key) {
                setAside(r)
                r.payload = data
                r.order = order
            } else {
                context.insert(Record(kind: kind.rawValue, key: key, order: order, payload: data))
            }
            try note(kind.rawValue, key)
            guard !holding else { return }
            try context.save()
            if lastError != nil { lastError = nil }
        } catch {
            lastError = "Couldn't save: \(error.localizedDescription)"
        }
    }

    func delete(_ kind: Kind, key: String) {
        guard let r = try? fetch(kind, key: key) else { return }
        setAside(r)
        context.delete(r)
        try? note(kind.rawValue, key)
        save()
    }

    func deleteAll(_ kind: Kind) {
        let k = kind.rawValue
        try? context.fetch(FetchDescriptor<Record>(predicate: #Predicate { $0.kind == k })).forEach { setAside($0); context.delete($0); try? note(k, $0.key) }
        save()
    }

    /// Everything on this phone, the copies too: erasing means erasing. The server isn't told.
    func wipe() {
        isBackedUp = false
        unreadable = []; unread = []; unfetched = []; aside = []
        Kind.allCases.forEach(deleteAll)
    }

    private var holding = false
    /// Many changes, one save at the end.
    func together(_ work: () -> Void) {
        holding = true
        work()
        holding = false
        save()
    }

    private func save() {
        guard !holding else { return }
        do { try context.save(); if lastError != nil { lastError = nil } } catch { lastError = "Couldn't save: \(error.localizedDescription)" }
    }

    func all<T: Decodable>(_ kind: Kind, as type: T.Type) -> [T] {
        let k = kind.rawValue
        let rows: [Record]
        do { rows = try context.fetch(FetchDescriptor<Record>(predicate: #Predicate { $0.kind == k }, sortBy: [SortDescriptor(\.order)])) } catch {
            unfetched.insert(k); unread.insert(k + "/")
            return []
        }
        return rows.compactMap { row in
            do { return try JSON.decoder.decode(T.self, from: row.payload) } catch {
                let id = "\(k)/\(row.key)"
                if !unreadable.contains(id) { unreadable.insert(id); unread.insert(id) }
                return nil
            }
        }
    }

    /// What couldn't be read, in words. Unlike a failed save, saving something else doesn't clear it.
    var readProblem: String? {
        let names = Kind.allCases.compactMap { k -> String? in
            let ids = unread.filter { $0.hasPrefix(k.rawValue + "/") }
            guard !ids.isEmpty else { return nil }
            return ids.contains(k.rawValue + "/") ? k.words.many : ids.count == 1 ? k.words.one : "\(ids.count) \(k.words.many)"
        }
        // Three kinds can share one name.
        let once = names.enumerated().filter { !names[..<$0.offset].contains($0.element) }.map(\.element)
        guard !once.isEmpty else { return nil }
        return "Part of what's saved couldn't be read: \(once.formatted(.list(type: .and))). Nothing was deleted. The saved copy is still on this phone."
    }

    func one<T: Decodable>(_ kind: Kind, as type: T.Type) -> T? { all(kind, as: type).last }
}

extension RecordStore.Kind {
    /// One of them, and several, the way a person would say it.
    fileprivate var words: (one: String, many: String) {
        switch self {
        case .profile: ("your profile", "your profile")
        case .prefs: ("your settings", "your settings")
        case .plan: ("your plan", "your plan")
        case .planVersion: ("an earlier plan", "earlier plans")
        case .entry: ("something you logged", "things you logged")
        case .honestDay: ("a day you closed early", "days you closed early")
        case .session: ("a workout", "workouts")
        case .food: ("a meal", "meals")
        case .measurement: ("a measurement", "measurements")
        case .checkIn: ("a check-in", "check-ins")
        case .chat: ("a chat message", "chat messages")
        case .drill: ("an exercise animation", "exercise animations")
        case .mealPlan: ("a meal plan", "meal plans")
        case .milestone: ("a milestone quilt", "milestone quilts")
        case .wire, .thread, .queue, .unreadable, .outbox, .rev: ("the coach's working notes", "parts of the coach's working notes")
        }
    }
}

/// A name for a separate set of everything saved (database, files, sign-in, mode), so a test can't
/// touch the real ones. `-store name` in debug builds; always nil in a release.
enum Sandbox {
    #if DEBUG
    static let name = UserDefaults.standard.string(forKey: "store")
        ?? (ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil ? nil : "unit")
        // iOS sometimes starts the app by itself, without arguments, and a test then lands in that
        // process. While this file exists, such a start opens the database it names,
        // or an empty one, instead of the real one.
        ?? (try? String(contentsOf: parked, encoding: .utf8)).map { $0.isEmpty ? "parked" : $0 }
    static let parked = URL.documentsDirectory.appending(path: "debug/parked")
    #else
    static let name: String? = nil
    #endif
    static let suffix = name.map { "-test-\($0)" } ?? ""

    static var mode: String? {
        get {
            // A launch argument wins, but the real app's saved mode must never leak into a test.
            guard name != nil else { return UserDefaults.standard.string(forKey: "mode") }
            return UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["mode"] as? String ?? UserDefaults.standard.string(forKey: "mode" + suffix)
        }
        set { UserDefaults.standard.set(newValue, forKey: "mode" + suffix) }
    }
}

/// Photos, PDFs and text files, kept outside the database.
enum AttachmentFiles {
    private static let folder = Locked(make("attachments" + Sandbox.suffix))
    static var directory: URL { folder.value }

    /// Each account on this phone has its own, and so does the demo.
    static func use(_ name: String) { folder.value = make("attachments-" + name) }
    private static func make(_ name: String) -> URL {
        let d = URL.applicationSupportDirectory.appending(path: name)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static func url(_ id: String) -> URL { directory.appending(path: id) }
    static func data(_ id: String) -> Data? { try? Data(contentsOf: url(id)) }

    static func delete(_ ids: some Sequence<String>) { for id in ids { try? FileManager.default.removeItem(at: url(id)) } }
    static func deleteAll() { delete((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []) }

    static func save(_ data: Data, kind: Attachment.Kind, name: String, mime: String) throws -> Attachment {
        let a = Attachment(kind: kind, name: name, mime: mime)
        try data.write(to: url(a.id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return a
    }
}
