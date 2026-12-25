import Foundation
import SwiftData

/// One file with everything saved, to take from the personal app to the public one. This file is the same in both.
///
/// First a line that says what it is. Then, for each thing, a line of JSON about it and its bytes.
/// The last line counts them, so a file that was cut off is noticed.
enum Move {
    static let ending = "ninesmove"
    private static let title = Data("Nines move 1\n".utf8)
    /// The coach's working notes and what's between a phone and a server stay behind. The coach reads up from the chat.
    static let staysBehind: Set<String> = ["wire", "thread", "queue", "unreadable", "outbox", "rev"]

    struct Row: Equatable, Sendable { var kind: String, key: String, order: Double, payload: Data }
    struct Contents: Sendable {
        var rows: [Row] = []
        /// Photos and files, waiting in a folder of their own.
        var files: [URL] = []
        func count(_ kind: String) -> Int { rows.count { $0.kind == kind } }
    }
    private struct About: Codable { var kind: String?, key: String?, order: Double?, file: String?, size: Int?, count: Int? }

    struct Problem: LocalizedError { var errorDescription: String? { "This file can't be read, so nothing was changed. Make a new one in your other Nines and try again." } }

    static func write(_ rows: [Row], files: [URL], to url: URL) throws {
        try Data().write(to: url, options: [.completeFileProtectionUntilFirstUserAuthentication])
        let out = try FileHandle(forWritingTo: url)
        defer { try? out.close() }
        func add(_ about: About, _ bytes: Data = Data()) throws { try out.write(contentsOf: JSONEncoder().encode(about) + Data("\n".utf8) + bytes) }
        try out.write(contentsOf: title)
        for r in rows { try add(About(kind: r.kind, key: r.key, order: r.order, size: r.payload.count), r.payload) }
        for f in files {
            try autoreleasepool {
                let d = try Data(contentsOf: f, options: .mappedIfSafe)
                try add(About(file: f.lastPathComponent, size: d.count), d)
            }
        }
        try add(About(count: rows.count + files.count))
    }

    /// Reads all of it before anything is changed. Photos and files go into `folder`.
    static func read(_ url: URL, into folder: URL) throws -> Contents {
        // Read from the disk as it's needed: with years of photos it can be bigger than the memory.
        guard let all = try? Data(contentsOf: url, options: .alwaysMapped), all.starts(with: title) else { throw Problem() }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var at = title.count, found = Contents(), files: [String: URL] = [:], seen = 0
        while at < all.count {
            guard let end = all[at..<min(all.count, at + 10_000)].firstIndex(of: 0x0A), let about = try? JSONDecoder().decode(About.self, from: all[at..<end]) else { throw Problem() }
            at = end + 1
            if let count = about.count {
                guard count == seen, at == all.count else { throw Problem() }
                found.files = Array(files.values)
                return found
            }
            guard let size = about.size, size >= 0, size <= all.count - at else { throw Problem() }
            let bytes = all[at..<at + size]
            at += size; seen += 1
            if let name = about.file {
                guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/") else { throw Problem() }
                let to = folder.appending(path: name)
                try bytes.write(to: to, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                files[name] = to
            } else if let kind = about.kind, let key = about.key {
                if !staysBehind.contains(kind) { found.rows.append(Row(kind: kind, key: key, order: about.order ?? 0, payload: Data(bytes))) }
            } else { throw Problem() }
        }
        throw Problem()
    }
}

extension RecordStore {
    /// What goes along in a move, just as it's saved.
    func toMove() throws -> [Move.Row] {
        try container.mainContext.fetch(FetchDescriptor<Record>(sortBy: [SortDescriptor(\.kind), SortDescriptor(\.order)]))
            .filter { !Move.staysBehind.contains($0.kind) }.map { Move.Row(kind: $0.kind, key: $0.key, order: $0.order, payload: $0.payload) }
    }
}
