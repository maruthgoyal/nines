import AudioToolbox
import BackgroundTasks
import SwiftUI

/// Wires the store, the coach and the phone's services together.
@MainActor @Observable
final class AppModel {
    enum Mode: String { case demo, live }
    enum Sheet: Identifiable, Equatable {
        case settings, food, formCheck(exercise: String?), movement(String), sessionChat
        var id: String { String(describing: self) }
    }

    static let backgroundTask = "com.maruthgoyal.coach.checkin"

    private(set) var mode: Mode?
    private(set) var store: Store
    private(set) var coach: CoachEngine
    private(set) var storageProblem: String?

    var tab = Screen.today
    var sheet: Sheet?
    /// The day opened in the quilt.
    var quiltDay: Day?
    var showSession = false
    /// Text waiting in the composer, set by "ask about this" buttons.
    var composerText = ""

    @ObservationIgnored let health = HealthService()
    @ObservationIgnored let calendar = CalendarService()
    @ObservationIgnored let reminders = Reminders()
    @ObservationIgnored let activity = LiveActivityController()

    init() {
        let saved = Sandbox.mode.flatMap(Mode.init)
        let (records, problem) = Self.open(saved)
        let store = Store(records: records, isDemo: saved == .demo)
        self.store = store
        coach = CoachEngine(store: store, client: DemoModel())
        storageProblem = problem
        mode = saved
        connect()
    }

    private static func open(_ mode: Mode?) -> (RecordStore, String?) {
        guard let mode else { return (try! RecordStore(name: nil), nil) }
        do { return (try RecordStore(name: database(mode)), nil) } catch {
            // Never overwrite a database that won't open. Run in memory and say so.
            return (try! RecordStore(name: nil), "Your saved data wouldn't open, so nothing you do right now will be kept. Your data hasn't been deleted. Restarting the app may fix it.")
        }
    }

    private static func database(_ mode: Mode) -> String {
        if let s = Sandbox.name { return "test-\(s)" }
        return mode == .demo ? "demo" : "coach"
    }

    func start(_ m: Mode) {
        coach.stop()
        if store.activeSession != nil { activity.sync(nil) }
        Sandbox.mode = m.rawValue
        let (records, problem) = Self.open(m)
        store = Store(records: records, isDemo: m == .demo)
        storageProblem = problem
        mode = m
        connect()
        reminders.sync(store.checkIns)
        if !store.profile.onboarded, store.chat.isEmpty { coach.notify("Someone new just opened the app for the first time. Say hi in one or two short texts, then ask your first question.") }
    }

    /// Back to the welcome screen. The other mode's data stays where it is.
    func leave() {
        coach.stop()
        if store.isDemo { store.wipe() }
        activity.sync(nil)
        Sandbox.mode = nil
        store = Store(records: try! RecordStore(name: nil))
        mode = nil
        sheet = nil
        tab = .today
        connect()
    }

    private func connect() {
        let health = health, calendar = calendar
        let services = ToolServices(
            open: { [weak self] in self?.open($0) },
            readHealth: { [weak self] m, d in
                guard self?.store.prefs.healthConnected == true else { throw StoreError("Apple Health isn't connected. Offer the connect_health card.") }
                return try await health.read(m, days: d)
            },
            readCalendar: { try calendar.busy(days: $0) })
        coach = CoachEngine(store: store, client: store.isDemo ? DemoModel() : ClaudeClient(key: { Keychain.claudeKey }), services: services)

        store.onSession = { [weak self] s in
            self?.activity.sync(s, profile: self?.store.profile ?? Profile())
            self?.reminders.syncTimer(s)
        }
        store.onSessionFinished = { [weak self] s in
            guard let self else { return }
            if !store.isDemo, store.prefs.saveWorkoutsToHealth, store.prefs.healthConnected { Task { try? await health.save(s) } }
            coach.notify("They just finished \(s.title): \(s.doneCount) of \(s.totalCount) sets done, \(s.missedCount) missed\(s.note.map { ". Their note: \($0)" } ?? ""). Look at how it went, adjust next time if needed, then one short text.")
        }
        store.onFood = { [weak self] f in
            guard let self, !store.isDemo, store.prefs.healthConnected else { return }
            Task { try? await health.save(f) }
        }
        // A new promise that checks itself may already be met today.
        store.onPlan = { [weak self] in Task { await self?.syncHealth() } }
        store.onCheckIns = { [weak self] c in self?.reminders.sync(c) }
        reminders.onOpen = { [weak self] in self?.tab = .coach }
        reminders.prefs = { [weak self] in self?.store.prefs ?? Prefs() }
        reminders.onArrival = { [weak self] in
            guard let self, mode != nil else { return }
            deliver()
            reminders.sync(store.checkIns)
        }
        store.onSounds = { [weak self] in
            guard let self else { return }
            reminders.sync(store.checkIns)
            reminders.syncTimer(store.activeSession)
        }
        coach.onText = { [weak self] in self?.chime() }

        SessionActions.mark = { [weak self] id, done in self?.mark(id, done ? .done : .missed); await self?.activity.settle() }
        SessionActions.skipRest = { [weak self] in try? self?.store.updateSession { $0.timer = nil }; await self?.activity.settle() }
        SessionActions.startHold = { [weak self] id in try? self?.store.updateSession { if $0.current?.id == id { $0.startHold(leadIn: 3) } }; await self?.activity.settle() }
        activity.sync(store.activeSession, profile: store.profile)
    }

    /// Puts due check-ins in the chat. Quietly when their notification already made its sound.
    private func deliver(quietly: Bool = false) {
        let due = store.deliverCheckIns()
        if !due.isEmpty, !quietly { chime() }
        for c in due {
            if let f = c.followUp { coach.notify("Your check-in \"\(c.message)\" went out. You wanted to follow up on: \(f)") }
        }
    }

    /// The coach's sound, when the app is open but the chat isn't. With the chat in front of them, the text is enough.
    private func chime() {
        guard store.prefs.playsMessageSound, !isChatInFront, UIApplication.shared.applicationState == .active else { return }
        Sound.message.play()
    }
    var isChatInFront: Bool { sheet == .sessionChat || (tab == .coach && sheet == nil && !(showSession && store.activeSession != nil)) }

    func open(_ s: Screen) {
        switch s {
        case .today, .plan, .coach, .progress: sheet = nil; tab = s
        case .workout: if store.activeSession != nil { sheet = nil; showSession = true }
        case .food: sheet = .food
        case .form_check: sheet = .formCheck(exercise: store.activeSession?.current?.exercise.name)
        case .settings: sheet = .settings
        }
    }

    func ask(_ text: String) { composerText = text; tab = .coach }

    // MARK: Session actions shared by the app and the Lock Screen

    func start(_ w: Workout) {
        do { try store.startWorkout(w) } catch { /* one is already running: just show it */ }
        showSession = true
    }

    func mark(_ setID: String, _ status: WorkSet.Status) {
        // A stale button for a set that's already settled does nothing.
        guard store.activeSession?.step(setID)?.set.status == .pending else { return }
        _ = try? store.updateSession { s in
            // Done in the middle of a hold keeps the time actually held.
            if status == .done, let t = s.timer, t.kind == .hold, t.setID == setID { s.stopHold() } else { s.mark(setID, status) }
        }
        status == .done ? Haptics.success() : Haptics.soft()
    }

    func tick() {
        guard let t = store.activeSession?.timer, t.pausedRemaining == nil, t.endsAt <= .now else { return }
        let late = Date.now.timeIntervalSince(t.endsAt) > 2
        if (try? store.updateSession({ $0.settle() })) ?? nil != nil, !late {
            Haptics.success()
            if store.prefs.sounds { Sound.timer.play() }
        }
    }

    func ownBadDay() {
        store.ownBadDay()
        Haptics.soft()
        coach.notify("They tapped '\(HonestDay.label)'. Today's open food promises are logged as honest misses. One short, kind text. No questions about what they ate.")
    }

    // MARK: Connections

    func connectHealth() async -> String? {
        do {
            try await health.connect()
            if await health.sharesNothing() {
                store.updatePrefs { $0.healthConnected = false }
                return "Health isn't sharing anything yet. In the Health app, tap your picture, then Apps, and turn on what your coach can see."
            }
            store.updatePrefs { $0.healthConnected = true }
            await syncHealth()
            return nil
        } catch { return error.localizedDescription }
    }
    func connectNotifications() async -> Bool {
        let ok = await reminders.connect()
        store.updatePrefs { $0.notifications = ok }
        reminders.sync(store.checkIns)
        return ok
    }
    func connectCalendar() async -> Bool {
        let ok = await calendar.connect()
        store.updatePrefs { $0.calendarConnected = ok }
        return ok
    }

    func syncHealth() async {
        guard store.prefs.healthConnected, !store.isDemo else { return }
        for name in Set(store.commitments.compactMap { $0.check?.source == "health" ? $0.check?.metric : nil }) {
            guard let m = HealthMetric(rawValue: name), let v = try? await health.daily(m, days: 7), !v.isEmpty else { continue }
            store.runHealthCheck(metric: name, values: v)
        }
        if let v = try? await health.daily(.body_weight_kg, days: 90) {
            let lb = store.profile.weightUnit == "lb"
            for (day, kg) in v {
                let id = "health-weight-\(day.key)", value = lb ? kg * 2.20462 : kg
                if let old = store.measurements.first(where: { $0.id == id }), abs(old.value - value) < 0.01 { continue }
                store.saveMeasurement(Measurement(id: id, name: "body weight", value: value, unit: lb ? "lb" : "kg", at: day.date, source: "Apple Health"))
            }
        }
    }

    // MARK: Thinking ahead

    /// Called whenever the app comes forward, and by iOS in the background when it allows.
    func wake(background: Bool = false) async {
        guard mode != nil else { return }
        let allowed = await reminders.isAllowed()
        if store.prefs.notifications != allowed { store.updatePrefs { $0.notifications = allowed } }
        guard store.profile.onboarded else { return }
        tick()
        store.settleChecks()
        await syncHealth()
        deliver(quietly: true)
        // The demo coach shares this app's alerts, and iOS can drop them. Book them again.
        reminders.sync(store.checkIns)
        guard !store.isDemo, store.profile.onboarded, store.prefs.proactive, store.activeSession == nil, !coach.isWorking, Keychain.claudeKey != nil else { return }
        let last = store.prefs.lastHeartbeat ?? .distantPast
        guard Day(containing: last) != .today, !background || Calendar.current.component(.hour, from: .now) >= 7 else { return }
        store.updatePrefs { $0.lastHeartbeat = .now }
        let before = store.chat.count
        coach.notify("A new day. Look at yesterday, today's promises and recent recovery if it's connected. Adjust the plan if something should change. If any promise is slipping, make it easier to keep. Only text if it's worth it.")
        if background {
            await coach.settle()
            if let m = store.chat.dropFirst(before).last(where: { $0.role == .coach && !$0.text.isEmpty }) { reminders.post(m.text) }
        }
    }

    static func scheduleBackgroundWake() {
        let r = BGAppRefreshTaskRequest(identifier: backgroundTask)
        var next = Calendar.current.date(bySettingHour: 7, minute: 15, second: 0, of: .now)!
        if next <= .now { next = Calendar.current.date(byAdding: .day, value: 1, to: next)! }
        r.earliestBeginDate = next
        try? BGTaskScheduler.shared.submit(r)
    }
}
