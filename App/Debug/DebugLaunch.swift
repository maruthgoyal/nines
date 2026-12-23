#if DEBUG
import SwiftUI

/// Lets screenshots and manual checks jump to a screen:
/// `simctl launch <device> com.maruthgoyal.coach -demo main -screen progress`
/// Only ever touches the demo database.
enum DebugLaunch {
    private static func arg(_ name: String) -> String? { UserDefaults.standard.string(forKey: name) }

    static func prepare() {
        if arg("store") != nil { ClaudeClient.onUsage = DebugPort.record }
        guard let d = arg("demo") else { return }
        if arg("store") == nil { UserDefaults.standard.set(d == "welcome" ? nil : "demo", forKey: "mode") }
    }

    @MainActor static func run(_ app: AppModel) async {
        guard let d = arg("demo"), app.store.isDemo || d == "welcome" else { return }
        if d == "welcome" { return }
        app.coach.stop()
        app.store.wipe()
        if d == "interview" { app.start(.demo); return }
        app.store.updateProfile { $0.name = "Sam"; $0.goals = [.init(title: "Get stronger", why: "Keep up with my kids")]; $0.facts = [.init(text: "Trains in a full gym")]; $0.onboarded = true }
        let tools = Toolbox(store: app.store, services: ToolServices(open: { app.open($0) }))
        let r = await tools.call("set_plan", DemoData.plan)
        if d == "reveal" { print("plan:", r); return }
        DemoData.seedHistory(app.store)
        app.store.updateProfile { $0.committed = true }
        guard let s = arg("screen") else { return }
        if s.hasPrefix("session") {
            app.start(app.store.workout(arg("workout") ?? "full-a")!)
            let n = Int(arg("sets") ?? "0") ?? 0
            for i in 0..<n { if let c = app.store.activeSession?.current { try? app.store.updateSession { $0.mark(c.id, i == 2 ? .missed : .done); $0.timer = nil } } }
            if s == "session-rest" { try? app.store.updateSession { $0.startRest(seconds: 90) } }
            if s == "session-hold" { try? app.store.updateSession { $0.startHold() } }
            if s == "session-chat" { try? await Task.sleep(for: .seconds(1)); app.sheet = .sessionChat }
            if s == "session-min" { app.showSession = false }
        } else if s.hasPrefix("movement:") { app.sheet = .movement(String(s.dropFirst(9))) }
        else if let screen = Screen(rawValue: s) { app.open(screen) }
        if let t = arg("say") { try? await Task.sleep(for: .seconds(1)); app.coach.send(t) }
    }
}
#endif
