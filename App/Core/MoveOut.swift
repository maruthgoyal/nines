import Foundation

/// Makes the file that takes everything saved here to the new Nines.
enum MoveOut {
    static let file = FileManager.default.temporaryDirectory.appending(path: "Nines." + Move.ending)

    @MainActor static func make(_ records: RecordStore, files folder: URL = AttachmentFiles.directory, to url: URL = file) async throws {
        try records.saveAll()
        let rows = try records.toMove()
        try await Task.detached(priority: .userInitiated) {
            do {
                // The other side takes plain files with plain names only.
                let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: .skipsHiddenFiles)
                    .filter { try $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true }
                try Move.write(rows, files: files, to: url)
            } catch { delete(url); throw error }
        }.value
    }

    /// Everything about them is in it, so it never stays longer than it's needed.
    static func delete(_ url: URL = file) { try? FileManager.default.removeItem(at: url) }

    static func problem(_ error: Error) -> String {
        var e: NSError? = error as NSError
        while let now = e {
            if (now.domain == NSCocoaErrorDomain && now.code == NSFileWriteOutOfSpaceError) || (now.domain == NSPOSIXErrorDomain && now.code == Int(ENOSPC)) {
                return "There isn't enough free space on this iPhone to make the file. Free some up and try again."
            }
            e = now.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return "The file couldn't be made. Everything here is still as it was. Try again."
    }
}

/// Whether this phone keeps quiet, for whoever has moved to the new Nines. Not with the saved records:
/// it would go along in the file and silence the new app too.
enum RemindersOff {
    private static let key = "remindersOff" + Sandbox.suffix
    static var since: Date? {
        get { UserDefaults.standard.object(forKey: key) as? Date }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}
