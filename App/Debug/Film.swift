#if DEBUG
import UIKit

/// `-film 1`: the real app, ready to be filmed for the ad. It leaves out what only a test build shows: the demo label and the
/// test sign-in button, whose job the Continue with Apple button takes over. Every touch is written to `Documents/debug/touches.jsonl`,
/// so the edit can draw a dot where the finger was. Nothing else about the app changes.
enum Film {
    static let on = UserDefaults.standard.bool(forKey: "film")

    static func logTouches() {
        guard on, let a = class_getInstanceMethod(UIApplication.self, #selector(UIApplication.sendEvent(_:))),
              let b = class_getInstanceMethod(UIApplication.self, #selector(UIApplication.film_sendEvent(_:))) else { return }
        method_exchangeImplementations(a, b)
    }

    fileprivate static func log(_ e: UIEvent) {
        for t in e.allTouches ?? [] where t.phase != .stationary {
            let p = t.location(in: nil), at = Date.now.timeIntervalSince1970 - (ProcessInfo.processInfo.systemUptime - t.timestamp)
            let phase = switch t.phase { case .began: "down"; case .moved: "move"; default: "up" }
            let line = Data(String(format: "{\"t\":%.4f,\"phase\":\"%@\",\"x\":%.1f,\"y\":%.1f}\n", at, phase, p.x, p.y).utf8), url = DebugPort.folder.appending(path: "touches.jsonl")
            if let h = try? FileHandle(forWritingTo: url) { _ = try? h.seekToEnd(); try? h.write(contentsOf: line); try? h.close() }
            else { try? FileManager.default.createDirectory(at: DebugPort.folder, withIntermediateDirectories: true); try? line.write(to: url) }
        }
    }
}

extension UIApplication {
    /// The two have traded places, so this calls the real one.
    @objc fileprivate func film_sendEvent(_ e: UIEvent) { if e.type == .touches { Film.log(e) }; film_sendEvent(e) }
}
#endif
