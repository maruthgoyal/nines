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
        case profile, prefs, plan, planVersion, entry, honestDay, session, food, measurement, checkIn, chat, wire, thread, queue, drill, mealPlan
        /// Untouched copies of records that couldn't be read, made just before something new took their place.
        case unreadable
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
    /// Told after anything they'd notice was saved or removed.
    @ObservationIgnored var onChange: (() -> Void)?
    private func tell(_ kind: Kind) { if ![.wire, .thread, .queue, .drill, .unreadable].contains(kind) { onChange?() } }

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

    func put<T: Encodable>(_ kind: Kind, key: String, order: Double = 0, _ value: T) {
        defer { tell(kind) }
        do {
            let data = try JSON.encoder.encode(value)
            if let r = try fetch(kind, key: key) {
                setAside(r)
                r.payload = data
                r.order = order
            } else {
                context.insert(Record(kind: kind.rawValue, key: key, order: order, payload: data))
            }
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
        save()
        tell(kind)
    }

    func deleteAll(_ kind: Kind) {
        let k = kind.rawValue
        try? context.fetch(FetchDescriptor<Record>(predicate: #Predicate { $0.kind == k })).forEach { setAside($0); context.delete($0) }
        save()
    }

    /// Everything, the copies too: erasing means erasing.
    func wipe() {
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

    /// For when nothing may be missing: says so if it can't.
    func saveAll() throws { if context.hasChanges { try context.save(); lastError = nil } }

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
        case .wire, .thread, .queue, .unreadable: ("the coach's working notes", "parts of the coach's working notes")
        }
    }
}

/// A name for a separate set of everything saved (database, files, key, mode), so a test can't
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
    /// `-fakekey 1` also hides the real key from reads.
    static let hidesKey = name == "unit" || (name != nil && UserDefaults.standard.string(forKey: "store") == nil) || UserDefaults.standard.bool(forKey: "fakekey")
    #else
    static let name: String? = nil
    static let hidesKey = false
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
    static let directory: URL = {
        let d = URL.applicationSupportDirectory.appending(path: "attachments" + Sandbox.suffix)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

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
