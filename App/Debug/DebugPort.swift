#if DEBUG
import Foundation
#if os(iOS)
import UIKit
#endif

/// Lets test scripts talk to the running app through files in its own Documents/debug folder:
/// put a command in in.json, read what happened from out.json. Never handles the API key.
/// Only on when the app is launched against a test database (`-store name`).
enum DebugPort {
    static let folder = URL.documentsDirectory.appending(path: "debug")

    /// Token counts only, one line per request, for adding up what live tests cost.
    static func record(_ usage: JSON?) {
        guard let usage else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "usage.jsonl"), line = Data((usage.text + "\n").utf8)
        if let h = try? FileHandle(forWritingTo: url) { defer { try? h.close() }; _ = try? h.seekToEnd(); try? h.write(contentsOf: line) }
        else { try? line.write(to: url) }
    }

    /// An animation's whole conversation, pictures included, for looking over what the coach drew.
    static func keep(_ name: String, _ talk: [JSON]) {
        guard Sandbox.name != nil, Sandbox.name != "unit" else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSON.array(talk).data.write(to: folder.appending(path: "draw-\(name).json"))
    }

    @MainActor static func run(_ app: AppModel) async {
        guard Sandbox.name != nil else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let inbox = folder.appending(path: "in.json"), outbox = folder.appending(path: "out.json")
        while !Task.isCancelled {
            if let d = try? Data(contentsOf: inbox), let c = try? JSON(parsing: d) {
                try? FileManager.default.removeItem(at: inbox)
                let out = await handle(c, app)
                try? out.data.write(to: outbox, options: .atomic)
            }
            try? await Task.sleep(for: .milliseconds(150))
        }
    }

    @MainActor private static func handle(_ c: JSON, _ app: AppModel) async -> JSON {
        let before = app.store.chat.count
        func rows() -> [CoachEngine.WireRow] { app.store.records.all(.wire, as: CoachEngine.WireRow.self) }
        let known = Set(rows().map { "\($0.thread)-\($0.index)" })
        var result: JSON = .null
        var isError = false
        if let t = c["say"]?.string {
            let files = (c["files"]?.array ?? []).compactMap(\.string).compactMap { try? Media.file(folder.appending(path: $0)) }
            app.coach.send(t, attachments: files, hidden: c["hidden"]?.string)
        }
        if let e = c["event"]?.string { app.coach.notify(e) }
        if let n = c["tool"]?.string {
            let r = await app.coach.toolbox.call(n, c["input"] ?? [:])
            result = r.outcome.result; isError = r.isError
        }
        switch c["health"]?.string {
        case "seed": do { try await app.health.seedSamples(); result = "seeded" } catch { result = .string(error.localizedDescription) }
        case "run": do { try await app.health.seedRun(); result = "seeded" } catch { result = .string(error.localizedDescription) }
        case "connect": result = .string(await app.connectHealth() ?? "connected")
        case "save":
            do {
                try await app.health.save(FoodEntry(at: .now, title: "Save test", detail: nil, nutrients: ["kcal": 321, "protein_g": 21], estimated: true))
                if let w = app.store.sessions.last { try await app.health.save(w) }
                result = "saved"
            } catch { result = .string("\(error)") }
        case "clear": try? await app.health.removeSamples(); result = "cleared"
        default: break
        }
        if let v = c["calendar"]?.string { do { try app.calendar.seed(clear: v == "clear"); result = "ok" } catch { result = .string(error.localizedDescription) } }
        if let n = c["fill"]?.int {
            let photo = c["photo"]?.string.flatMap { try? Media.file(folder.appending(path: $0)) }
            for i in 0..<n { app.store.appendChat(ChatMessage(role: i % 3 == 0 ? .user : .coach, text: i % 3 == 0 ? "Old question \(i)" : "Old answer \(i), long enough that it wraps onto a second line in the bubble", attachments: i % 9 == 0 ? [photo].compactMap { $0 } : [], link: i % 14 == 4 ? .movement("goblet-squat") : nil)) }
        }
        #if os(iOS)
        switch c["trace"]?.string {
        case "start": ScrollTrace.shared.start { app.coach.shownCharacters }
        case "stop": ScrollTrace.shared.stop(into: folder)
        case "up": ScrollTrace.shared.up()
        default: break
        }
        #endif
        #if os(iOS)
        if let t = c["type"]?.string { app.composerText = t }
        if c["hide_keyboard"]?.bool == true { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
        #endif
        if c["pending"]?.bool == true { result = .array(await app.reminders.pending().map(JSON.string)) }
        if let s = c["screen"]?.string {
            app.sheet = nil
            if s.hasPrefix("movement:") { app.sheet = .movement(String(s.dropFirst(9))) }
            else if s == "session_chat" { app.sheet = .sessionChat }
            else if s == "hide_session" { app.showSession = false }
            else if let v = Screen(rawValue: s) { app.open(v) }
        }
        if c["wake"]?.bool == true { app.store.updatePrefs { $0.lastHeartbeat = nil }; await app.wake() }
        if c["wait"]?.bool != false { await app.coach.settle() }
        let added = app.store.chat.dropFirst(before).map { m -> JSON in
            .obj(["role": .string(m.role.rawValue), "text": .string(m.text), "options": m.question.map { .array($0.options.map(JSON.string)) }, "multiple": m.question.map { .bool($0.multiple) }])
        }
        func new(_ all: [CoachEngine.WireRow]) -> [JSON] {
            let fresh = all.filter { !known.contains("\($0.thread)-\($0.index)") }.sorted { $0.index < $1.index }
            return fresh.flatMap { $0.message["content"]?.array ?? [] }
        }
        // Every tool the coach called since the message, with any refusal it got back.
        let calls = new(rows()).compactMap { (b: JSON) -> JSON? in
            switch b["type"]?.string {
            case "tool_use", "server_tool_use": return .string((b["name"]?.string ?? "?") + " " + String((b["input"]?.text ?? "").prefix(220)))
            case "tool_result" where b["is_error"]?.bool == true: return .string("  refused: " + String((b["content"]?.text ?? "").prefix(300)))
            default: return nil
            }
        }
        return .obj(["calls": .array(calls), "chat": .array(Array(added)), "result": result, "is_error": .bool(isError), "failure": app.coach.failure.map(JSON.string),
                     "onboarded": .bool(app.store.profile.onboarded), "open_question": .bool(app.store.openQuestion != nil),
                     "snapshot": c["snapshot"]?.bool == true ? .string(Snapshot(store: app.store).brief) : nil])
    }
}
#endif
