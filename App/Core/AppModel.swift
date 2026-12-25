import AudioToolbox
import BackgroundTasks
import SwiftUI

/// Wires the store, the coach and the phone's services together.
@MainActor @Observable
final class AppModel {
    enum Mode: String { case demo, live }
    enum Sheet: Identifiable, Equatable {
        case settings, food, formCheck(exercise: String?), movement(String), sessionChat, meals(String?)
        var id: String { String(describing: self) }
    }

    static let backgroundTask = "com.maruthgoyal.coach.checkin"

    private(set) var mode: Mode?
    private(set) var store: Store
    private(set) var coach: CoachEngine
    private(set) var drills: DrillMaker
    private(set) var storageProblem: String?

    var tab = Screen.today
    var sheet: Sheet?
    /// The planned meal that whatever is logged next stands in for.
    var replacing: String?
    /// The day opened in the quilt.
    var quiltDay: Day?
    var showSession = false
    /// The day the practice run is showing.
    var tour: Day?
    /// Text waiting in the composer, set by "ask about this" buttons.
    var composerText = ""

    @ObservationIgnored let health = HealthService()
    @ObservationIgnored let calendar = CalendarService()
    @ObservationIgnored let reminders = Reminders()
    let mac = MacLink()
    @ObservationIgnored let activity = LiveActivityController()
    @ObservationIgnored let prepActivity = PrepActivityController()
    let handsFree: HandsFree
    /// The prep session on screen, and one to open over everything.
    @ObservationIgnored var prepInFront: String?
    var openPrep: String?
    @ObservationIgnored var prepChat = false
    /// A recipe brings its own buttons, where the tabs would be.
    var onRecipe = false
    /// Since when this phone keeps quiet. Kept outside the saved records.
    private(set) var remindersOff = RemindersOff.since

    init(handsFree: HandsFree? = nil) {
        self.handsFree = handsFree ?? .make()
        let saved = Sandbox.mode.flatMap(Mode.init)
        let (records, problem) = Self.open(saved)
        let store = Store(records: records, isDemo: saved == .demo)
        self.store = store
        coach = CoachEngine(store: store, client: DemoModel())
        drills = DrillMaker(store: store, client: nil)
        storageProblem = problem
        mode = saved
        MoveOut.delete()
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
        prepActivity.sync(nil, in: nil)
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
        handsFree.stop()
        if store.isDemo { store.wipe() }
        activity.sync(nil)
        prepActivity.sync(nil, in: nil)
        openPrep = nil; replacing = nil
        Sandbox.mode = nil
        store = Store(records: try! RecordStore(name: nil))
        mode = nil
        sheet = nil
        tour = nil
        tab = .today
        connect()
    }

    private func connect() {
        let health = health, calendar = calendar
        let services = ToolServices(
            open: { [weak self] in self?.open($0) },
            readHealth: { [weak self] m, d in
                guard self?.store.prefs.healthConnected == true else { throw StoreError("Apple Health isn't connected. Offer the connect_health card.") }
                return try await health.read(m, days: d, home: self?.store.profile.distance ?? .km)
            },
            readCalendar: { try calendar.busy(days: $0) },
            animate: { [weak self] name, complaint in
                guard let self else { return }
                if complaint != nil { drills.again(name, complaint: complaint) } else if let e = store.exercise(named: name) { drills.want(e, now: true) } else { drills.want(.init(name: name), now: true) }
            })
        let claude = ClaudeClient(key: { Keychain.claudeKey }, server: .shared)
        coach = CoachEngine(store: store, client: store.isDemo ? DemoModel() : claude, services: services)
        drills.stop()
        drills = DrillMaker(store: store, client: store.isDemo || mode == nil ? nil : claude)

        store.onSession = { [weak self] s in
            self?.handsFree.follow(s)
            self?.syncActivity(s)
            self?.reminders.syncTimer(s)
            // Anything without an animation gets one while they train.
            if let s { self?.drills.prepare(s) }
        }
        store.onSessionFinished = { [weak self] s in
            guard let self else { return }
            if !store.isDemo, store.prefs.saveWorkoutsToHealth, store.prefs.healthConnected { Task { try? await health.save(s) } }
            coach.notify("They just finished \(s.title): \(s.doneCount) of \(s.totalCount) sets done, \(s.missedCount) missed\(s.note.map { ". Their note: \($0)" } ?? "")\(s.saidFelt.isEmpty ? "" : ". How it felt: \(s.saidFelt.joined(separator: "; "))"). Look at how it went, adjust next time if needed, then one short text.")
        }
        store.onFood = { [weak self] f in
            guard let self, !store.isDemo, store.prefs.healthConnected else { return }
            Task { try? await health.save(f) }
        }
        // A new promise that checks itself may already be met today.
        store.onPlan = { [weak self] in Task { await self?.syncHealth(); await self?.offerSport() } }
        store.onCheckIns = { [weak self] c in self?.reminders.sync(c) }
        reminders.onOpen = { [weak self] in self?.tab = .coach }
        reminders.prefs = { [weak self] in self?.store.prefs ?? Prefs() }
        reminders.isOff = { [weak self] in self?.remindersOff != nil }
        mac.isOff = { [weak self] in self?.remindersOff != nil }
        reminders.onArrival = { [weak self] in
            guard let self, mode != nil else { return }
            deliver()
            reminders.sync(store.checkIns)
        }
        store.onMeals = { [weak self] in self?.syncPrep() }
        records(store)
        reminders.onText = { [weak self] t in self?.takeIn([t]) }
        mac.store = { [weak self] in self.flatMap { $0.mode == nil ? nil : $0.store } }
        mac.isOpen = { [weak self] in self?.isInFront ?? false }
        mac.onTexts = { [weak self] in self?.takeIn($0) }
        PushDelegate.onToken = { [weak self] in self?.mac.pushToken = $0 }
        PushDelegate.onNudge = { [weak self] in await self?.freshen() }
        reminders.isPrepInFront = { [weak self] in self?.prepInFront != nil }
        reminders.onOpenPrep = { [weak self] in
            guard let self, prepInFront == nil, let s = store.activePrep else { return }
            sheet = nil; tour = nil; showSession = false
            openPrep = s.id
        }
        PrepActions.done = { [weak self] id in await self?.prep { $0.finish(id) } }
        PrepActions.seen = { [weak self] id in await self?.prep { $0.heard(id) } }
        PrepActions.more = { [weak self] id in await self?.prep { $0.more(id, minutes: 5) } }
        syncPrep()
        store.onSounds = { [weak self] in
            guard let self else { return }
            reminders.sync(store.checkIns)
            reminders.syncTimer(store.activeSession)
            reminders.syncPrep(store.activePrep)
        }
        coach.onText = { [weak self] in self?.chime() }

        SessionActions.mark = { [weak self] id, done in self?.mark(id, done ? .done : .missed); await self?.settleLockScreen() }
        SessionActions.skipRest = { [weak self] in try? self?.store.updateSession { $0.timer = nil }; await self?.settleLockScreen() }
        SessionActions.startHold = { [weak self] id in try? self?.store.updateSession { if $0.current?.id == id { $0.startTimer() } }; await self?.settleLockScreen() }
        SessionActions.pause = { [weak self] in try? self?.store.updateSession { if $0.timer?.isPaused == true { $0.resumeTimer() } else { $0.pauseTimer() } }; await self?.settleLockScreen() }
        handsFree.app = self
        handsFree.onMic = { [weak self] in if let s = self?.store.activeSession { self?.syncActivity(s) } }
        syncActivity(store.activeSession)
        if let s = store.activeSession { drills.prepare(s) }
    }

    private func records(_ store: Store) { store.records.onChange = store.isDemo ? nil : { [weak self] in self?.mac.changed() } }

    /// Texts the coach sent from the Mac, into the chat. Each can come twice: as a notification and from the Mac itself.
    private func takeIn(_ texts: [MacLink.Text]) {
        guard mode != nil, !store.isDemo else { return }
        var added = false
        for t in texts {
            // Only the Mac's copy has the note, and it may come second.
            // It's for when they open the app: iOS would cut the coach off in the background. Until then the Mac keeps it.
            if let n = t.note, isInFront, mac.isNew(t.id + "-note") {
                mac.tookIn(t.id + "-note")
                coach.notify("You looked in from their Mac while the app was closed, and left yourself this note: \(n)\nSee if it still makes sense. If you change something, say so in one short text.")
            }
            guard mac.isNew(t.id) else { continue }
            mac.tookIn(t.id)
            for (i, b) in CoachEngine.bubbles(t.text).enumerated() {
                store.insertChat(ChatMessage(id: i == 0 ? t.id : "\(t.id)-\(i)", role: .coach, text: b, at: t.at.addingTimeInterval(Double(i) / 1000), fromMac: true))
                added = true
            }
        }
        // With the app open there was no banner.
        if added { chime() }
    }

    private var isInFront: Bool { UIApplication.shared.applicationState == .active }

    /// The Mac asked for what's new. iOS gives this about half a minute, with the app closed or the phone locked.
    private func freshen() async {
        guard mode != nil, !store.isDemo else { return }
        store.settleChecks()
        await syncHealth()
        await mac.send()
    }

    /// iOS gives the app a few seconds more when it's put away, so the Mac has the latest.
    func putAway() {
        guard mode == .live else { return }
        mac.used()
        guard CoachServer.host != nil else { return }
        var id = UIBackgroundTaskIdentifier.invalid
        let end = { if id != .invalid { UIApplication.shared.endBackgroundTask(id); id = .invalid } }
        id = UIApplication.shared.beginBackgroundTask { end() }
        Task { await mac.send(); end() }
    }

    /// For whoever has moved to the new app. Nothing is deleted, so turning them on again puts every one back.
    func stopReminders(_ off: Bool) {
        guard off != (remindersOff != nil) else { return }
        remindersOff = off ? .now : nil
        RemindersOff.since = remindersOff
        deliver(quietly: true)
        reminders.sync(store.checkIns)
        if !store.isDemo { Task { await mac.send() } }
    }
    /// It would text first, and hasn't answered since it was asked not to.
    var macMayStillText: Bool {
        guard let off = remindersOff, CoachServer.host != nil, store.prefs.proactive, store.prefs.notifications else { return false }
        return (mac.reach?.at ?? .distantPast) < off
    }

    /// Stops using the Mac, and erases what it has.
    func leaveMac() { mac.forget(); CoachServer.host = nil }

    /// With the phone locked, the card says when the microphone is on. Without a card nothing would, so it goes off.
    func awayChanged(_ away: Bool) {
        // The cooking card doesn't show the microphone, so it never listens with the phone locked.
        if handsFree.prepID != nil { return handsFree.cover(away || prepChat) }
        if !activity.isShowing { handsFree.cover(away || sheet != nil || !showSession) }
    }

    private func syncPrep() {
        let s = store.activePrep
        prepActivity.sync(s, in: store.mealPlan)
        reminders.syncPrep(s)
    }
    /// The card and the alerts are up to date, so the app can go back to sleep.
    private func settleLockScreen() async {
        await activity.settle()
        await prepActivity.settle()
        await reminders.settle()
    }
    /// From the Lock Screen.
    private func prep(_ change: (inout PrepSession) -> Void) async {
        if let s = store.activePrep { try? store.changePrep(s.id, change) }
        await settleLockScreen()
    }

    private func syncActivity(_ s: Session?) { activity.sync(s, profile: store.profile, micOn: handsFree.micOn) }

    /// Puts due check-ins in the chat. Quietly when their notification already made its sound.
    private func deliver(quietly: Bool = false) {
        guard remindersOff == nil else { return }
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
        // Whatever they tapped comes first. The practice run is offered again next time.
        tour = nil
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
            if status == .done, let t = s.timer, t.kind != .rest, t.setID == setID { if t.kind == .hold { s.stopHold() } else { s.stopCount() } } else { s.mark(setID, status) }
        }
        status == .done ? Haptics.success() : Haptics.soft()
    }

    /// What their watch has for this workout: the same sport, at the same time, or earlier today when they're logging it late.
    func recorded(_ sport: String, for s: Session, late: Bool) async -> Effort? {
        guard store.prefs.healthConnected, !store.isDemo, let all = try? await health.efforts(days: 2) else { return nil }
        let mine = Effort.once(all.filter { !$0.ours }.flatMap { [$0] + ($0.parts ?? []) }).filter { Sport.same($0.sport, sport) && $0.day == s.day }
        return late ? mine.last : mine.last { $0.overlaps(s.startedAt, .now) }
    }

    /// Keeps how something felt. Pain goes to the coach straight away, the rest with the finished workout.
    func feel(_ f: Felt, set setID: String? = nil, _ more: (inout Session) -> Void = { _ in }) {
        _ = try? store.updateSession { $0.feel(f, set: setID); more(&$0) }
        guard f.what.caseInsensitiveCompare("pain") == .orderedSame, f.score ?? 1 > 0, let s = store.activeSession else { return }
        let step = setID.flatMap(s.step)
        coach.notify("In the middle of \(s.title)\(step.map { ", after set \($0.number) of \($0.exercise.name)" } ?? ""), they said: \(f.line). If something should change, change it now and say so in one short text. If not, a few kind words at most.")
    }

    func tick() {
        guard let t = store.activeSession?.timer, t.kind != .count, t.pausedRemaining == nil, t.endsAt <= .now else { return }
        let late = Date.now.timeIntervalSince(t.endsAt) > 2
        if (try? store.updateSession({ $0.settle() })) ?? nil != nil, !late {
            Haptics.success()
            if store.prefs.sounds { Sound.timer.play() }
        }
    }

    // MARK: The practice run

    /// Today, or the next day that has promises. Waits when a workout is under way.
    func startTour() {
        guard store.activeSession == nil, store.profile.committed, let day = (0...13).map(Day.today.adding).first(where: { !store.pieces(on: $0).isEmpty }) else { return }
        sheet = nil
        tab = .today
        withAnimation(.reveal) { tour = day }
    }
    /// Finished, skipped or turned down: it isn't offered again. Settings can still start it.
    func endTour() {
        if store.profile.toured != true { store.updateProfile { $0.toured = true } }
        withAnimation(.reveal) { tour = nil }
    }

    // MARK: Saying what isn't happening

    /// "Can't" on a piece, or "Miss it" in its menu.
    func miss(_ id: String, on day: Day = .today) {
        note(id, on: day) { store.log(id, on: day, .missed, source: store.entry(id, on: day) == nil ? "honest" : "you") }
        Haptics.soft()
    }
    /// Taps on a missed piece, its Undo, and "Clear".
    func takeBack(_ id: String, on day: Day = .today) {
        note(id, on: day) { store.clearLog(id, on: day) }
        Haptics.soft()
    }

    @ObservationIgnored private var cooking: Task<Void, Never>?

    /// "Today's cooked": open pieces drop in one after another, with one soft tap for the lot.
    @discardableResult
    func cook(_ day: Day = .today, gently: Bool) -> [String] {
        let ids = store.missable(on: day).map(\.id)
        guard !ids.isEmpty else { return [] }
        Haptics.soft()
        cooking?.cancel()
        func drop(_ id: String) { note(id, on: day, cooked: true) { store.ownBadDay(on: day, only: [id]) } }
        guard !gently else { ids.forEach(drop); return ids }
        drop(ids[0])
        cooking = Task {
            for id in ids.dropFirst() {
                try? await Task.sleep(for: .milliseconds(60))
                if Task.isCancelled { return }
                drop(id)
            }
        }
        return ids
    }
    func uncook(_ ids: [String], on day: Day = .today) {
        cooking?.cancel()
        for id in ids where store.entry(id, on: day)?.source == "honest" { note(id, on: day) { store.clearLog(id, on: day) } }
        Haptics.soft()
    }

    /// Misses called and taken back since the coach last heard, with how each stood before.
    @ObservationIgnored private var called: [String: Bool] = [:]
    @ObservationIgnored private var calledCooked = false
    @ObservationIgnored private var telling: Task<Void, Never>?
    #if DEBUG
    static var tellAfter = 5.0
    #else
    static let tellAfter = 5.0
    #endif

    /// The coach hears once, a little after the last tap, so three quick taps don't make three replies
    /// and one taken straight back makes none. Another day's gaps are filled in without a word.
    private func note(_ id: String, on day: Day, cooked: Bool = false, _ change: () -> Void) {
        let missed = { self.store.entry(id, on: day)?.status == .missed }
        let before = missed()
        change()
        guard day == .today, missed() != before else { return }
        if called[id] == nil { called[id] = before }
        if cooked { calledCooked = true }
        telling?.cancel()
        let asked = Date.now
        telling = Task {
            try? await Task.sleep(for: .seconds(Self.tellAfter))
            // Left behind by a phone that went to sleep: the next snapshot has it anyway.
            if Task.isCancelled { return }
            tell(day, fresh: Date.now.timeIntervalSince(asked) < 120)
        }
    }

    private func tell(_ day: Day, fresh: Bool) {
        let all = called, cooked = calledCooked
        called = [:]; calledCooked = false
        guard fresh, day == .today else { return }
        func names(_ before: Bool) -> String {
            all.filter { $0.value == before && (store.entry($0.key, on: day)?.status == .missed) != before }.keys.compactMap { store.commitment($0)?.title }.sorted().joined(separator: ", ")
        }
        let out = names(false), back = names(true)
        guard !out.isEmpty || !back.isEmpty else { return }
        var said: [String] = []
        if !out.isEmpty { said.append(cooked ? "They tapped '\(HonestDay.label)'. Now logged as missed: \(out)." : "They tapped Can't on: \(out). Logged as missed.") }
        if !back.isEmpty { said.append("They took a miss back on: \(back).") }
        let open = store.missable(on: day).map(\.commitment.title).joined(separator: ", ")
        said.append(open.isEmpty ? "Nothing else is open today." : "Still open today: \(open).")
        said.append("One or two short, kind texts at most. Don't ask why, and don't ask about food.\(cooked ? " You may point out one easy promise they could still take back tonight, such as bedtime." : "")")
        coach.notify(said.joined(separator: " "))
    }

    // MARK: Connections

    func connectHealth() async -> String? {
        do {
            try await health.connect()
            if await health.sharesNothing() {
                store.updatePrefs { $0.healthConnected = false }
                return "Health isn't sharing anything yet. In the Health app, tap your picture, then Apps, and turn on what your coach can see."
            }
            // That asked for everything there is.
            store.updatePrefs { $0.healthConnected = true; $0.askedForSport = true }
            await syncHealth()
            return nil
        } catch { return error.localizedDescription }
    }
    func connectNotifications() async -> Bool {
        let ok = await reminders.connect()
        store.updatePrefs { $0.notifications = ok }
        // Timers already running were turned away before.
        if ok { syncPrep() }
        if ok, !store.isDemo, CoachServer.host != nil { UIApplication.shared.registerForRemoteNotifications() }
        reminders.sync(store.checkIns)
        return ok
    }
    func connectCalendar() async -> Bool {
        let ok = await calendar.connect()
        store.updatePrefs { $0.calendarConnected = ok }
        return ok
    }

    /// Whoever connected Health before it could share distance and heart rate gets one card about it, once there's a sport in the plan.
    private func offerSport() async {
        guard store.prefs.healthConnected, store.prefs.askedForSport == nil, !store.isDemo, store.hasSport, await health.hasMoreToAsk(), store.prefs.askedForSport == nil else { return }
        store.updatePrefs { $0.askedForSport = false }
        store.appendChat(ChatMessage(role: .coach, text: "Want me to see how far and how hard your training was? Health can share that too.", link: .connect("sport")))
    }

    func syncHealth() async {
        guard store.prefs.healthConnected, !store.isDemo else { return }
        for name in Set(store.commitments.compactMap { $0.check?.source == "health" ? $0.check?.metric : nil }) {
            guard let m = HealthMetric(rawValue: name), let v = try? await health.daily(m, days: 7), !v.isEmpty else { continue }
            store.runHealthCheck(metric: name, values: v)
        }
        if let all = try? await health.efforts(days: 7) { store.keep(all) }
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
        if !store.isDemo {
            if !background { mac.used() }
            takeIn(await reminders.arrived())
            if allowed, CoachServer.host != nil { UIApplication.shared.registerForRemoteNotifications() }
        }
        await syncHealth()
        deliver(quietly: true)
        // The demo coach shares this app's alerts, and iOS can drop them. Book them again.
        reminders.sync(store.checkIns)
        if background { await reminders.settle() }
        // Opening the app never waits for the Mac.
        if !store.isDemo { if background { await mac.send(within: 6) } else { Task { await mac.send() } } }
        // The Mac looks in at better moments than iOS allows here.
        if background, mac.isLookingAfterThem { return }
        guard remindersOff == nil, !store.isDemo, store.profile.onboarded, store.prefs.proactive, store.activeSession == nil, !coach.isWorking, Keychain.claudeKey != nil || CoachServer.host != nil else { return }
        let last = store.prefs.lastHeartbeat ?? .distantPast
        guard Day(containing: last) != .today, !background || Calendar.current.component(.hour, from: .now) >= 7 else { return }
        store.updatePrefs { $0.lastHeartbeat = .now }
        let before = store.chat.count
        coach.notify("A new day. Look at yesterday, today's promises and recent recovery if it's connected. Adjust the plan if something should change. If any promise is slipping, make it easier to keep. Only text if it's worth it.")
        if background {
            await coach.settle()
            if let m = store.chat.dropFirst(before).last(where: { $0.role == .coach && !$0.text.isEmpty }) { reminders.post(m.text); await reminders.settle() }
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
