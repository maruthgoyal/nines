import AudioToolbox
import BackgroundTasks
import SwiftUI

/// Wires the store, the coach and the phone's services together.
@MainActor @Observable
final class AppModel {
    enum Mode: String { case demo, live }
    enum Sheet: Identifiable, Equatable {
        case settings, food, formCheck(exercise: String?), movement(String), sessionChat, meals(String?), plans, signIn, backupKey
        var id: String { String(describing: self) }
    }

    static let backgroundTask = "com.maruthgoyal.nines.checkin"

    private(set) var mode: Mode?
    private(set) var store: Store
    private(set) var coach: CoachEngine
    private(set) var drills: DrillMaker
    private(set) var storageProblem: String?
    let cloud: Cloud
    let shop: Shop
    /// Only for someone signed in. The demo is never sent anywhere.
    private(set) var backup: Backup?
    /// Lets the coach text first while the app is closed.
    let away: Away

    var tab = Screen.today
    var sheet: Sheet?
    /// The planned meal that whatever is logged next stands in for.
    var replacing: String?
    /// The day opened in the quilt.
    var quiltDay: Day?
    var showSession = false
    /// A finished quilt to show, as soon as nothing else is in front.
    var milestone: Milestone?
    /// The day the practice run is showing.
    var tour: Day?
    /// Text waiting in the composer, set by "ask about this" buttons.
    var composerText = ""

    @ObservationIgnored let health = HealthService()
    @ObservationIgnored let calendar = CalendarService()
    @ObservationIgnored let reminders: Reminders
    @ObservationIgnored let activity = LiveActivityController()
    @ObservationIgnored private lazy var awake = Awake(health.hk)
    @ObservationIgnored private let ring = Ring()
    @ObservationIgnored let prepActivity = PrepActivityController()
    let handsFree: HandsFree
    /// The prep session on screen, and one to open over everything.
    @ObservationIgnored var prepInFront: String?
    var openPrep: String?
    @ObservationIgnored var prepChat = false
    /// A recipe brings its own buttons, where the tabs would be.
    var onRecipe = false
    /// What was connected where their things just came from. iOS asks again on each phone and for each app.
    var again: Again?
    /// A file opened with this app, until it's been read.
    var incoming: URL?

    init(handsFree: HandsFree? = nil, reminders: Reminders? = nil, away: Away? = nil) {
        self.handsFree = handsFree ?? .make()
        self.reminders = reminders ?? Reminders()
        let cloud = Cloud()
        self.cloud = cloud
        shop = Shop(cloud: cloud)
        self.away = away ?? Away { [cloud] in try await cloud.call($0, $1, $2) }
        // A phone restored from a backup has the data but not the sign-in, so they sign in again and it's all there.
        let saved = Sandbox.mode.flatMap(Mode.init).flatMap { $0 == .live && cloud.me == nil ? nil : $0 }
        let (records, problem) = Self.open(saved, cloud.me)
        let store = Store(records: records, isDemo: saved == .demo)
        self.store = store
        coach = CoachEngine(store: store, client: DemoModel())
        drills = DrillMaker(store: store, client: nil)
        storageProblem = problem
        mode = saved
        connect()
    }

    private static func open(_ mode: Mode?, _ me: Me?) -> (RecordStore, String?) {
        guard let mode else { return (try! RecordStore(name: nil), nil) }
        // Each account on this phone has its own database and files.
        let name = mode == .demo ? "demo" : "account-\(me?.id ?? "none")"
        if Sandbox.name == nil { AttachmentFiles.use(name) }
        do { return (try RecordStore(name: Sandbox.name.map { "test-\($0)" } ?? name), nil) } catch {
            // Never overwrite a database that won't open. Run in memory and say so.
            return (try! RecordStore(name: nil), "Your saved data wouldn't open, so nothing you do right now will be kept. Your data hasn't been deleted. Restarting the app may fix it.")
        }
    }

    /// After signing in: brings back what's in their account, then opens it.
    func enter() async throws {
        // Another phone may have locked the backup since this one last asked.
        if cloud.me?.consented == true { try? await cloud.refresh() }
        guard let me = cloud.me else { return }
        backup?.stop()
        let opened = Self.open(.live, me), isNewHere = opened.0.rev == 0
        if opened.1 == nil {
            let b = Backup(records: opened.0, call: { [cloud] in try await cloud.call($0, $1, raw: $2) })
            defer { b.stop() }
            do {
                if me.lock != nil { unlock(b, me) }
                if b.needsKey { throw NeedsKey() }
                _ = try await b.fetch(upTo: me.rev)
                if me.lock == nil { unlock(b, me) }
            } catch {
                // With their things already here they can go on, and the rest follows later.
                if opened.0.rev == 0 { throw error }
            }
        }
        start(.live, opened)
        if isNewHere, opened.0.rev > 0 { connectAgain() }
        Task { [shop] in await shop.collect() }
    }

    /// Finds the key to the backup, or makes one if nothing is locked yet. `me` has to be fresh: an old answer may not know about a key yet.
    private func unlock(_ b: Backup, _ me: Me) {
        guard me.consented, b.lock == nil || b.lock?.id != me.lock else { return }
        let mine = Locks.all(me.id)
        if let id = me.lock {
            if let l = mine.first(where: { $0.id == id }) { b.use(l, isNew: false) } else { b.needsKey = true }
        } else {
            let l = b.lock ?? mine.first { $0.id == b.records.lockedWith } ?? mine.first ?? Lock()
            if Locks.keep(l, for: me.id) { b.use(l, isNew: true) }
        }
    }

    /// What they saved for a day like this.
    func unlock(code: String) async throws {
        guard let l = Lock(code: code) else { throw StoreError("That isn't a recovery code. Check it letter by letter.") }
        try await cloud.refresh()
        guard let me = cloud.me, me.lock == l.id else { throw StoreError("That code belongs to another backup.") }
        guard Locks.keep(l, for: me.id) else { throw StoreError("Couldn't save the key to the Keychain. Try again.") }
        try await openBackup()
    }

    /// The key may have come through iCloud Keychain by now.
    func openBackup() async throws {
        guard mode == .live else { return try await enter() }
        await sync()
        if backup?.needsKey == true { throw NeedsKey() }
    }

    /// Without the key nobody can open the old backup. A new one starts with what's on this phone.
    func startBackupOver() async throws {
        try await cloud.dropBackup()
        try await openBackup()
    }

    /// Everything stays on this phone, under their account, for when they come back.
    func signOut() {
        backup?.stop()
        away.forget()
        cloud.signOut()
        leave()
    }

    func deleteAccount() async throws {
        let id = cloud.me?.id
        try await cloud.delete()
        if let id { Locks.forget(id) }
        backup?.stop()
        away.forget()
        store.wipe()
        leave()
    }

    func start(_ m: Mode, _ opened: (RecordStore, String?)? = nil) {
        coach.stop()
        if store.activeSession != nil { activity.sync(nil) }
        awake.sync(nil, allowed: false)
        prepActivity.sync(nil, in: nil)
        Sandbox.mode = m.rawValue
        let (records, problem) = opened ?? Self.open(m, cloud.me)
        store = Store(records: records, isDemo: m == .demo)
        storageProblem = problem
        mode = m
        connect()
        reminders.sync(store.checkIns)
        if !store.profile.onboarded, store.chat.isEmpty { coach.notify("Someone new just opened the app for the first time. Say hi in one or two short texts, then ask your first question.") }
    }

    /// Back to the welcome screen. What's saved for an account stays where it is.
    func leave() {
        coach.stop()
        handsFree.stop()
        CoachMouth.forget()
        if store.isDemo { store.wipe() }
        reminders.clear()
        // Nor the ones that were still to come, on a phone that nobody is signed in on.
        reminders.sync([])
        activity.sync(nil)
        awake.sync(nil, allowed: false)
        prepActivity.sync(nil, in: nil)
        openPrep = nil; replacing = nil; milestone = nil
        Sandbox.mode = nil
        store = Store(records: try! RecordStore(name: nil))
        mode = nil
        sheet = nil
        tour = nil
        tab = .today
        connect()
    }

    private var claude: ClaudeClient { ClaudeClient(token: cloud.currentToken, isDirect: cloud.me?.direct == true) }

    private func connect() {
        backup?.stop()
        backup = nil
        if mode == .live, storageProblem == nil, let id = cloud.me?.id {
            let known = cloud.me?.lock ?? store.records.lockedWith
            backup = Backup(records: store.records, call: { [cloud] method, path, body in
                // Someone else may have signed in since. Their account never gets this person's data.
                guard cloud.me?.id == id else { throw CancellationError() }
                return try await cloud.call(method, path, raw: body)
            })
            if let known, let l = Locks.all(id).first(where: { $0.id == known }) { backup?.use(l, isNew: false) }
        }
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
        let claude = claude
        coach = CoachEngine(store: store, client: store.isDemo ? DemoModel() : claude, services: services)
        coach.isWorthKeeping = { [weak self] in self?.store.activeSession != nil }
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
        store.onLog = { [weak self] in self?.lookForMilestone(after: 1.8) }
        store.onFood = { [weak self] f in
            guard let self, !store.isDemo, store.prefs.healthConnected else { return }
            Task { try? await health.save(f) }
        }
        // A new promise that checks itself may already be met today.
        store.onPlan = { [weak self] in Task { await self?.syncHealth(); await self?.offerSport() } }
        store.onCheckIns = { [weak self] c in self?.reminders.sync(c) }
        reminders.onOpen = { [weak self] in self?.tab = .coach }
        reminders.prefs = { [weak self] in self?.store.prefs ?? Prefs() }
        reminders.onArrival = { [weak self] in
            guard let self, mode != nil else { return }
            deliver()
            reminders.sync(store.checkIns)
        }
        store.onMeals = { [weak self] in self?.syncPrep() }
        away.store = { [weak self] in self.flatMap { $0.mode == .live && $0.backup != nil ? $0.store : nil } }
        away.isOpen = { [weak self] in self?.isInFront ?? false }
        away.mayThink = { [weak self] in self.map { !$0.cloud.isExpired && $0.cloud.me?.consented == true && $0.cloud.me?.isOut == false && !$0.coach.isWorking } ?? false }
        away.client = store.isDemo || mode == nil ? nil : claude
        away.post = { [weak self] in self?.reminders.post($0) }
        PushDelegate.onNudge = { [weak self] in await self?.nudged() }
        PushDelegate.onToken = { [weak self] in self?.away.pushToken = $0 }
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
        awake.onTime = { [weak self] in self?.tick() }
        awake.onEnd = { [weak self] in self?.ring.play() }
        awake.onSoon = { [weak self] in
            guard let self, canRing, ring.prepare() else { return false }
            // Only now, with the app surely awake: if it had been closed, the alert would still ring.
            reminders.syncTimer(store.activeSession, silently: true)
            await reminders.settle()
            return true
        }
        handsFree.app = self
        handsFree.onMic = { [weak self] in if let s = self?.store.activeSession { self?.syncActivity(s) } }
        syncActivity(store.activeSession)
        reminders.syncTimer(store.activeSession)
        if let s = store.activeSession { drills.prepare(s) }
    }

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

    /// Hands-free says it out loud instead.
    private var canRing: Bool { store.prefs.sounds && !handsFree.isOn }

    private func syncActivity(_ s: Session?) {
        ring.cancel()
        activity.sync(s, profile: store.profile, micOn: handsFree.micOn)
        awake.sync(s, allowed: !store.isDemo && store.prefs.healthConnected && health.canSaveWorkouts)
    }

    /// Puts due check-ins in the chat. Quietly when their notification already made its sound.
    private func deliver(quietly: Bool = false) {
        away.tidy()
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
        if !isInFront { reminders.timerRang() }
        let rang = ring.isReady && !late
        if rang { ring.play() }
        if (try? store.updateSession({ $0.settle() })) ?? nil != nil, !late {
            Haptics.success()
            // Out of sight, the notification or the ring already made its sound.
            if !rang, !ring.isRinging, store.prefs.sounds, isInFront || !store.prefs.notifications {
                if canRing, ring.prepare() { ring.play() } else { Sound.timer.play() }
            }
        }
    }

    // MARK: Milestones

    @ObservationIgnored private var looking: Task<Void, Never>?
    /// Tests that aren't about it shouldn't have a celebration in the way.
    private static var celebrates: Bool {
        #if DEBUG
        Sandbox.name == nil || UserDefaults.standard.bool(forKey: "celebrate")
        #else
        true
        #endif
    }

    /// The piece lands first, and one taken straight back finishes nothing.
    private func lookForMilestone(after seconds: Double) {
        guard Self.celebrates, mode != nil, store.profile.committed else { return }
        looking?.cancel()
        looking = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            if let m = store.sewMilestones().last {
                coach.notify("They just finished a milestone quilt: \(m.title), \(Fmt.percent(m.rate)) kept over \(m.kind.days) days.\(m.wins.isEmpty ? "" : " The app shows them: \(m.wins.map(\.spoken).joined(separator: "; ")).") The app is celebrating it on screen. One short text that's personal to how they got here, or [quiet].")
            }
            if isInFront, let m = store.milestones.last(where: { !$0.seen }) { milestone = m }
        }
    }
    func endMilestone() { store.sawMilestones(); milestone = nil }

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

    // MARK: Moving in from the personal app

    /// Connections that were on in the other app. iOS asks again for each app.
    struct Again: Equatable { var health = false, calendar = false, notifications = false; var any: Bool { health || calendar || notifications } }

    /// Puts everything from the other app in place of what's in this account, here and in the backup.
    func moveIn(_ c: Move.Contents) throws {
        guard mode == .live, storageProblem == nil else { throw StoreError("Sign in first, then open the file again.") }
        let fm = FileManager.default, folder = AttachmentFiles.directory
        // They wait in a temporary place, which iOS may have emptied. Then nothing here is touched.
        guard c.files.allSatisfy({ fm.fileExists(atPath: $0.path) }) else { throw StoreError("The file isn't ready any more, so nothing was changed. Open it again.") }
        coach.stop()
        handsFree.stop()
        // Files first: nothing points at them until the rest is in.
        for f in c.files {
            let to = folder.appending(path: f.lastPathComponent)
            try? fm.removeItem(at: to)
            try fm.moveItem(at: f, to: to)
        }
        try store.records.replaceAll(with: c.rows)
        let kept = Set(c.files.map(\.lastPathComponent))
        AttachmentFiles.delete(((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !kept.contains($0) })
        sheet = nil; showSession = false; tour = nil; openPrep = nil; replacing = nil; tab = .today
        start(.live, (store.records, nil))
        connectAgain()
    }

    /// Their settings say what's connected, but this phone or app hasn't been asked yet. Left as they are, nothing would come in and nothing would say so.
    private func connectAgain() {
        let had = store.prefs, a = Again(health: had.healthConnected, calendar: had.calendarConnected, notifications: had.notifications)
        if a.any { store.updatePrefs { $0.healthConnected = false; $0.calendarConnected = false; $0.notifications = false } }
        again = a
    }

    func connect(_ a: Again) async {
        if a.notifications { _ = await connectNotifications() }
        if a.health { _ = await connectHealth() }
        if a.calendar { _ = await connectCalendar() }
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
        if ok, mode == .live { UIApplication.shared.registerForRemoteNotifications() }
        // Timers already running were turned away before.
        if ok { syncPrep() }
        reminders.sync(store.checkIns)
        return ok
    }
    func connectCalendar() async -> Bool {
        let ok = await calendar.connect()
        store.updatePrefs { $0.calendarConnected = ok }
        return ok
    }

    /// Whatever was switched off in iPhone Settings since isn't connected any more. Until the app knows, there's no way to connect it again.
    private func noticeWhatIsOff() async {
        if store.prefs.calendarConnected, !calendar.isAllowed { store.updatePrefs { $0.calendarConnected = false } }
        if store.prefs.healthConnected, await health.sharesNothing() { store.updatePrefs { $0.healthConnected = false } }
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

    // MARK: The account

    /// Asks how the account stands, brings in what another phone saved, and sends what this one did.
    func sync() async {
        guard mode == .live, let backup, !cloud.isExpired else { return }
        var isFresh = false, older: Int?
        do { older = try await backup.older { [cloud] in try await cloud.refresh(); return cloud.me?.rev }; isFresh = true } catch { backup.missed(error) }
        if isFresh, let me = cloud.me, me.lock != nil { unlock(backup, me) }
        guard !backup.needsKey else { return }
        if let older { backup.records.resendAll(from: older) }
        // Never underneath a workout, or while the coach is changing things.
        if let me = cloud.me, me.consented, me.rev > store.records.rev, store.activeSession == nil, store.activePrep == nil, !coach.isWorking,
           (try? await backup.fetch(upTo: me.rev)) == true {
            // They may have written to the coach in the meantime. It finishes first.
            await coach.settle()
            if backup === self.backup {
                store = Store(records: store.records)
                connect()
            }
        }
        // The first key comes last, so what another phone changed isn't covered with what's here.
        if isFresh, let me = cloud.me, me.lock == nil, let b = self.backup { unlock(b, me) }
        await self.backup?.send()
    }

    private var isInFront: Bool { UIApplication.shared.applicationState == .active }

    /// The coach looks in, its texts are with iOS, and the server hears when to knock next.
    func lookIn(closing: Bool = false) async { await away.look(closing: closing); await reminders.settle(); await away.send() }

    /// The server nudged the app so the coach can look in. iOS gives half a minute, and closes apps that take longer.
    func nudged() async {
        guard mode == .live, !away.isOpen() else { return }
        let look = Task { await syncHealth(); await lookIn(); await backup?.send() }
        let limit = Task { try? await Task.sleep(for: .seconds(25)); if !Task.isCancelled { look.cancel() } }
        await look.value
        limit.cancel()
    }

    /// The last changes still get out when the app is put away.
    func putAway() {
        guard let backup else { return }
        away.used()
        var id = UIBackgroundTaskIdentifier.invalid
        func end() { if id != .invalid { UIApplication.shared.endBackgroundTask(id); id = .invalid } }
        // What has to get out goes first. The coach may still be answering the last thing they said, and iOS only gives this half a minute.
        let work = Task {
            await backup.send(); await away.send()
            await coach.settle()
            if !Task.isCancelled { await lookIn(closing: true) }
            end()
        }
        id = UIApplication.shared.beginBackgroundTask { MainActor.assumeIsolated { work.cancel(); end() } }
    }

    /// They have a plan now, or a fresh sign-in, so the coach picks up where it stopped.
    func resumeCoach() {
        drills.forgiveAll()
        if coach.fix != nil { coach.retry() }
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
            if !background {
                await noticeWhatIsOff()
                away.used()
                if let n = away.takeNote() { coach.notify("You looked in while the app was closed, and left yourself this note: \(n)\nSee if it still makes sense. If you change something, say so in one short text.") }
                // Getting a pass takes a moment, so it's here before the first message is.
                if cloud.me?.consented == true { Task { try? await claude.pass?.token() } }
            }
            if allowed, !cloud.isExpired { UIApplication.shared.registerForRemoteNotifications() }
        }
        await syncHealth()
        if !background { lookForMilestone(after: 0.6) }
        deliver(quietly: true)
        // The demo coach shares this app's alerts, and iOS can drop them. Book them again.
        reminders.sync(store.checkIns)
        if background { await reminders.settle() }
        await sync()
        if !store.isDemo, !cloud.isExpired { await CoachTime.shared.send(cloud.server) }
        // Opening the app never waits for this.
        if background { await away.send() } else { Task { await away.send() } }
        // The nudges come at better moments than iOS allows here. One of them may have got lost, though.
        if background, away.isLookingAfterThem { return await lookIn() }
        guard !store.isDemo, store.profile.onboarded, store.prefs.proactive, store.activeSession == nil, !coach.isWorking, !cloud.isExpired, cloud.me?.isOut == false else { return }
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
