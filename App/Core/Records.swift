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
        case profile, prefs, plan, planVersion, entry, honestDay, session, food, measurement, checkIn, chat, wire, thread, queue
    }

    let container: ModelContainer
    private var context: ModelContext { container.mainContext }
    /// Shown in the app: silently losing someone's log would be the worst bug this app could have.
    private(set) var lastError: String?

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

    private func fetch(_ kind: Kind, key: String) -> Record? {
        let k = kind.rawValue
        var d = FetchDescriptor<Record>(predicate: #Predicate { $0.kind == k && $0.key == key })
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    func put<T: Encodable>(_ kind: Kind, key: String, order: Double = 0, _ value: T) {
        do {
            let data = try JSON.encoder.encode(value)
            if let r = fetch(kind, key: key) {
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
        guard let r = fetch(kind, key: key) else { return }
        context.delete(r)
        save()
    }

    func deleteAll(_ kind: Kind) {
        let k = kind.rawValue
        try? context.fetch(FetchDescriptor<Record>(predicate: #Predicate { $0.kind == k })).forEach(context.delete)
        save()
    }

    func wipe() { Kind.allCases.forEach(deleteAll) }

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
        let rows = (try? context.fetch(FetchDescriptor<Record>(predicate: #Predicate { $0.kind == k }, sortBy: [SortDescriptor(\.order)]))) ?? []
        return rows.compactMap { row in
            do { return try JSON.decoder.decode(T.self, from: row.payload) } catch {
                lastError = "One saved \(k) couldn't be read and was left alone."
                return nil
            }
        }
    }

    func one<T: Decodable>(_ kind: Kind, as type: T.Type) -> T? { all(kind, as: type).last }
}

/// Photos, PDFs and text files, kept outside the database.
/// A name for a separate set of everything saved (database, files, key, mode), so a test can't
/// touch the real ones. `-store name` in debug builds; always nil in a release.
enum Sandbox {
    #if DEBUG
    static let name = UserDefaults.standard.string(forKey: "store")
        ?? (ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil ? nil : "unit")
        // iOS sometimes starts the app by itself, without arguments, and a test then lands in that
        // process. While this file exists, such a start opens an empty database instead of the real one.
        ?? (FileManager.default.fileExists(atPath: URL.documentsDirectory.appending(path: "debug/parked").path) ? "parked" : nil)
    /// `-fakekey 1` also hides the real key from reads.
    static let hidesKey = name == "unit" || name == "parked" || UserDefaults.standard.bool(forKey: "fakekey")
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
