import Foundation
import Observation

/// The single source of truth. Every change a person can make in the UI is a method
/// here, and every method here is reachable from a coach tool.
@MainActor @Observable
final class Store {
    let isDemo: Bool
    @ObservationIgnored let records: RecordStore

    private(set) var profile = Profile()
    private(set) var prefs = Prefs()
    private(set) var plan: Plan?
    private(set) var planVersions: [PlanVersion] = []
    private(set) var entries: [String: LogEntry] = [:]
    private(set) var honestDays: [Day: HonestDay] = [:]
    private(set) var sessions: [Session] = []
    private(set) var foods: [FoodEntry] = []
    /// At most one is active and one is suggested.
    var mealPlans: [MealPlan] = []
    private(set) var measurements: [Measurement] = []
    private(set) var checkIns: [CheckIn] = []
    private(set) var chat: [ChatMessage] = []
    /// Latest numbers from Apple Health, by metric. Read again each time, so never saved.
    private(set) var readings: [String: [Day: Double]] = [:]

    /// The first plan is ready and waiting for a yes.
    var isRevealing: Bool { profile.onboarded && !profile.committed }

    /// Things that happen outside the store when data changes (Live Activity, Health, notifications).
    @ObservationIgnored var onSession: ((Session?) -> Void)?
    @ObservationIgnored var onSessionFinished: ((Session) -> Void)?
    @ObservationIgnored var onFood: ((FoodEntry) -> Void)?
    @ObservationIgnored var onMeals: (() -> Void)?
    @ObservationIgnored var onPlan: (() -> Void)?
    @ObservationIgnored var onSounds: (() -> Void)?
    @ObservationIgnored var onCheckIns: (([CheckIn]) -> Void)?

    init(records: RecordStore, isDemo: Bool = false) {
        self.records = records
        self.isDemo = isDemo
        load()
    }

    var saveError: String? { records.lastError }
    /// Something saved couldn't be read. Stays until they've seen it, and comes back only if there's more.
    var readProblem: String? { records.unread.isSubset(of: seenUnread) ? nil : records.readProblem }
    private var seenUnread = Set(UserDefaults.standard.stringArray(forKey: Store.seenKey) ?? [])
    private static let seenKey = "seen-unreadable" + Sandbox.suffix
    func dismissReadProblem() {
        seenUnread.formUnion(records.unread)
        UserDefaults.standard.set(seenUnread.sorted(), forKey: Self.seenKey)
    }

    private func load() {
        profile = records.one(.profile, as: Profile.self) ?? Profile()
        prefs = records.one(.prefs, as: Prefs.self) ?? Prefs()
        plan = records.one(.plan, as: Plan.self)
        // Without their profile they'd be sent through setup again. Everything else is still there, so they go on.
        if records.isUnreadable(.profile, key: "me"), plan != nil || records.isUnreadable(.plan, key: "current") { profile.onboarded = true; profile.committed = true }
        plan?.commitments.fillCloths()
        planVersions = records.all(.planVersion, as: PlanVersion.self)
        entries = Dictionary(records.all(.entry, as: LogEntry.self).map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        honestDays = Dictionary(records.all(.honestDay, as: HonestDay.self).map { ($0.day, $0) }, uniquingKeysWith: { $1 })
        sessions = records.all(.session, as: Session.self)
        foods = records.all(.food, as: FoodEntry.self)
        mealPlans = records.all(.mealPlan, as: MealPlan.self)
        measurements = records.all(.measurement, as: Measurement.self)
        checkIns = records.all(.checkIn, as: CheckIn.self)
        chat = records.all(.chat, as: ChatMessage.self)
        drills = [:]; drawn = [:]
        for d in records.all(.drill, as: Drill.self) { take(d) }
    }

    // MARK: Exercises the coach drew

    /// By the exercise's plain name.
    private(set) var drills: [String: Drill] = [:]
    private var drawn: [String: Movement] = [:]

    private func take(_ d: Drill) {
        let k = Drill.key(d.name)
        drills[k] = d
        drawn[k] = d.movement
    }
    func saveDrill(_ d: Drill) {
        records.put(.drill, key: Drill.key(d.name), d)
        take(d)
    }
    /// By an exercise's name, or the id of the movement made for it.
    func drill(_ name: String) -> Drill? { drills[Drill.key(name)] ?? (name.hasPrefix("made-") ? drills.values.first { $0.id == name } ?? drills[String(name.dropFirst(5).prefix { $0 != "-" })] : nil) }
    /// Where the name comes up: the workout that's running first, then the plan.
    func exercise(named n: String) -> Exercise? {
        let k = Drill.key(n)
        return ((activeSession?.blocks.flatMap(\.exercises) ?? []) + (plan?.workouts.flatMap(\.exercises) ?? [])).flatMap(\.versions).first { Drill.key($0.name) == k }
    }
    /// Its cloth in the workout that's running, or teal.
    func cloth(of name: String, showing id: String? = nil) -> Cloth {
        guard let s = activeSession, let e = s.blocks.flatMap(\.exercises).first(where: { Drill.key($0.name) == Drill.key(name) || (id != nil && demo($0)?.id == id) }) else { return .teal }
        return s.cloths[e.id] ?? .teal
    }
    /// The app's own demo, or the one the coach made.
    func demo(_ e: Exercise) -> Movement? { e.demo ?? drawn[Drill.key(e.name)] }
    func demo(_ name: String) -> Movement? { MovementLibrary.movement(name) ?? MovementLibrary.match(name: name) ?? drill(name).flatMap { drawn[Drill.key($0.name)] } }

    // MARK: Person

    func updateProfile(_ change: (inout Profile) -> Void) {
        change(&profile)
        records.put(.profile, key: "me", profile)
    }
    func updatePrefs(_ change: (inout Prefs) -> Void) {
        let before = prefs
        change(&prefs)
        records.put(.prefs, key: "me", prefs)
        if before.sounds != prefs.sounds || before.playsMessageSound != prefs.playsMessageSound { onSounds?() }
    }

    // MARK: Plan

    var commitments: [Commitment] { plan?.commitments ?? [] }
    func commitment(_ id: String) -> Commitment? { commitments.first { $0.id == id } }
    func workout(_ id: String) -> Workout? { plan?.workouts.first { $0.id == id } }

    /// Every plan change is versioned, so the coach can be bold and you can go back.
    func changePlan(reason: String, versioned: Bool = true, byHand: Bool = false, _ change: (inout Plan) throws -> Void) rethrows {
        var next = plan ?? Plan(title: "Your plan", summary: "")
        try change(&next)
        next.commitments.fillCloths()
        guard next != plan else { return }
        if versioned, let plan {
            let v = PlanVersion(reason: reason, plan: plan, byHand: byHand ? true : nil)
            planVersions.append(v)
            records.put(.planVersion, key: v.id, order: v.date.timeIntervalSince1970, v)
            while planVersions.count > 30 { records.delete(.planVersion, key: planVersions.removeFirst().id) }
        }
        plan = next
        records.put(.plan, key: "current", next)
        onPlan?()
    }

    /// How a promise looks, not what it is, so this doesn't make a new version of the plan.
    func chooseCloth(_ cloth: Cloth, for commitmentID: String) {
        guard var next = plan else { return }
        next.commitments.choose(cloth, for: commitmentID)
        plan = next
        records.put(.plan, key: "current", next)
    }

    /// Restores content from an old version while keeping the record of what was promised since.
    func restorePlan(_ versionID: String, today: Day = .today, byHand: Bool = false) throws {
        guard let v = planVersions.first(where: { $0.id == versionID }) else { throw StoreError("No plan version with id \(versionID).") }
        changePlan(reason: "Before going back to an earlier plan", byHand: byHand) { p in
            var old = v.plan
            for i in old.commitments.indices {
                let wanted = old.commitments[i].schedule(on: today)
                // Whatever was planned to start or change later still does.
                let later = old.commitments[i].phases.filter { $0.from > today }
                if let live = p.commitments.first(where: { $0.id == old.commitments[i].id }) {
                    old.commitments[i].phases = live.phases.filter { $0.from < today }
                    old.commitments[i].cloth = live.cloth
                    if wanted != nil || !old.commitments[i].phases.isEmpty { old.commitments[i].setSchedule(wanted, from: today) }
                    old.commitments[i].phases += later
                }
            }
            for c in p.commitments where !old.commitments.contains(where: { $0.id == c.id }) {
                var c = c
                c.setSchedule(nil, from: today)
                old.commitments.append(c)
            }
            // What was planned from here on comes back. What was planned before stays, and so does today once it's settled.
            let settled = Set((p.sessions ?? []).filter { $0.day == today && entry($0.promiseID, on: today) != nil }.map(\.promiseID))
            func isPast(_ s: PlannedSession) -> Bool { s.day < today || (s.day == today && settled.contains(s.promiseID)) }
            old.sessions = (p.sessions ?? []).filter(isPast) + (old.sessions ?? []).filter { !isPast($0) }
            old.settleSessions(today: today)
            p = old
        }
    }

    // MARK: Reliability

    func engine(today: Day = .today) -> ReliabilityEngine { ReliabilityEngine(commitments: commitments, entries: entries.values, today: today) }

    /// Promises due on a day, plus anything already logged that day.
    func due(on day: Day, today: Day = .today) -> [(commitment: Commitment, outcome: Occurrence.Outcome)] { due(on: day, of: commitments, today: today) }

    private func due(on day: Day, of commitments: [Commitment], today: Day = .today) -> [(commitment: Commitment, outcome: Occurrence.Outcome)] {
        let e = ReliabilityEngine(commitments: commitments, entries: entries.values, today: today)
        return commitments.compactMap { c in
            if let o = e.occurrences(of: c, in: day...day).first { return (c, o.outcome) }
            if let l = entries["\(c.id)@\(day.key)"] {
                // "Three times a week" can go in another day, so today isn't a miss yet.
                if l.status == .missed, case .timesPerWeek? = c.schedule(on: day) { return (c, .excused) }
                return (c, l.status == .excused ? .excused : l.status == .missed ? .honestMiss : .kept(l.credit))
            }
            return nil
        }
    }

    func entry(_ commitmentID: String, on day: Day) -> LogEntry? { entries["\(commitmentID)@\(day.key)"] }

    func log(_ commitmentID: String, on day: Day = .today, _ status: LogEntry.Status, fraction: Double? = nil, note: String? = nil, source: String = "you", seconds: Int? = nil, meters: Double? = nil) {
        let e = LogEntry(commitmentID: commitmentID, day: day, status: status, fraction: fraction, note: note, source: source, seconds: seconds, meters: meters)
        entries[e.id] = e
        records.put(.entry, key: e.id, order: e.day.date.timeIntervalSince1970, e)
        if source != "honest" { forget(commitmentID, on: day) }
    }
    func clearLog(_ commitmentID: String, on day: Day) {
        let id = "\(commitmentID)@\(day.key)"
        // Taken back by hand, so Apple Health shouldn't put it right back.
        if entries[id]?.source == "health" { updatePrefs { $0.letGo = Array((($0.letGo ?? []) + [id]).suffix(40)) } }
        entries[id] = nil
        records.delete(.entry, key: id)
        forget(commitmentID, on: day)
    }

    // MARK: Saying what isn't happening

    /// What one tap on "Today's cooked" would miss: everything still open, or never filled in on a day that's over.
    /// A workout under way is left out. It has its own Missed and Finish.
    func missable(on day: Day, today: Day = .today) -> [DayPiece] {
        pieces(on: day, today: max(day, today)).filter { ($0.outcome == .pending || $0.outcome == .unlogged) && entry($0.id, on: day) == nil && !isRunning($0.commitment) }
    }
    func isRunning(_ c: Commitment) -> Bool {
        guard let s = activeSession else { return false }
        if let p = s.promiseID { return p == c.id }
        guard c.isWorkout else { return false }
        return c.workoutID == nil || c.workoutID == s.workoutID
    }

    /// Puts open promises on the record as honest misses: all of them, or only the ones named. Nothing already settled is touched.
    /// Returns what this call changed, so undo can put back exactly that.
    @discardableResult
    func ownBadDay(on day: Day = .today, only: [String]? = nil, note: String? = nil) -> [String] {
        let ids = missable(on: day).map(\.id).filter { only?.contains($0) ?? true }
        guard !ids.isEmpty || (only == nil && honestDays[day] == nil) || note != nil else { return [] }
        for id in ids { log(id, on: day, .missed, source: "honest") }
        var h = honestDays[day] ?? HonestDay(day: day)
        if let note { h.note = note }
        h.createdEntries += ids
        save(h)
        return ids
    }

    /// Everything the button changed, or only some of it.
    func undoBadDay(on day: Day = .today, only: [String]? = nil) {
        guard let h = honestDays[day] else { return }
        for id in h.createdEntries where entry(id, on: day)?.source == "honest" && only?.contains(id) ?? true { clearLog(id, on: day) }
        if only == nil { drop(h) }
    }

    /// What's still missed from that tap. Empty means the button is back.
    func cooked(on day: Day = .today) -> [String] { (honestDays[day]?.createdEntries ?? []).filter { entry($0, on: day)?.source == "honest" } }

    /// Taking the last one back takes the whole tap back.
    private func forget(_ id: String, on day: Day) {
        guard var h = honestDays[day], h.createdEntries.contains(id) else { return }
        h.createdEntries.removeAll { $0 == id }
        if h.createdEntries.isEmpty, h.note == nil { drop(h) } else { save(h) }
    }
    private func save(_ h: HonestDay) {
        honestDays[h.day] = h
        records.put(.honestDay, key: h.id, order: h.day.date.timeIntervalSince1970, h)
    }
    private func drop(_ h: HonestDay) {
        honestDays[h.day] = nil
        records.delete(.honestDay, key: h.id)
    }

    // MARK: Workout sessions

    var activeSession: Session? { sessions.last { $0.isActive } }
    func session(_ id: String) -> Session? { sessions.first { $0.id == id } }

    @discardableResult
    func startWorkout(_ workout: Workout) throws -> Session {
        if let a = activeSession { throw StoreError("\(a.title) is already running. Finish or discard it first.") }
        var s = Session(workout: workout)
        s.promiseID = planned(workout, on: s.day)?.promiseID
        s.recall { lastSets(named: $0) }
        sessions.append(s)
        persist(s)
        onSession?(s)
        return s
    }

    /// Only the active session can change this way; finished ones are history.
    @discardableResult
    func updateSession<T>(_ change: (inout Session) throws -> T) throws -> T {
        guard let i = sessions.lastIndex(where: \.isActive) else { throw StoreError("There's no workout running right now.") }
        var s = sessions[i]
        let r = try change(&s)
        s.recall { lastSets(named: $0) }
        if s != sessions[i] {
            sessions[i] = s
            persist(s)
            onSession?(s)
        }
        return r
    }

    @discardableResult
    func finishSession(note: String? = nil, now: Date = .now) throws -> Session {
        guard let i = sessions.lastIndex(where: \.isActive) else { throw StoreError("There's no workout running right now.") }
        sessions[i].endedAt = now
        sessions[i].timer = nil
        if let note { sessions[i].note = note }
        let s = sessions[i]
        persist(s)
        // Its own promise, or else today's open workout promise: doing a different session still counts as training.
        var kept = commitments.filter { c in c.isActive(on: s.day) && (s.promiseID.map { $0 == c.id } ?? (s.workoutID != nil && c.workoutID == s.workoutID && plan?.planned(c.id, on: s.day)?.workoutID == nil)) }
        if kept.isEmpty {
            let open = due(on: s.day, today: s.day).filter { $0.commitment.isWorkout && $0.outcome == .pending }.map(\.commitment)
            // With two sports in a day, the one they did.
            let match = open.first { c in sport(of: c, on: s.day).map { mine in s.blocks.flatMap(\.exercises).contains { $0.sport.map { Sport.same($0, mine) } == true } } == true }
            kept = [match ?? open.first].compactMap { $0 }
        }
        let effort = s.effort
        for c in kept {
            // An outline has one set: how much of it was done says more than that it was done.
            let asked = plan?.planned(c.id, on: s.day)
            let other = s.blocks.flatMap(\.exercises).contains { ($0.using ?? ExerciseOption.planned) != ExerciseOption.planned }
            // Another version keeps it in full.
            let share = s.promiseID == nil || asked?.workoutID != nil || other ? nil : asked?.fraction(meters: effort.meters, seconds: effort.seconds)
            let r = s.doneCount > 0 && share != nil ? PlannedSession.credit(share) : (s.credit, s.credit == .partial ? s.fraction : nil)
            log(c.id, on: s.day, r.0, fraction: r.1, source: "workout", seconds: effort.seconds, meters: effort.meters)
        }
        onSession?(nil)
        onSessionFinished?(s)
        return s
    }

    func discardSession() {
        guard let i = sessions.lastIndex(where: \.isActive) else { return }
        records.delete(.session, key: sessions[i].id)
        sessions.remove(at: i)
        onSession?(nil)
    }

    func deleteSession(_ id: String) {
        if activeSession?.id == id { return discardSession() }
        sessions.removeAll { $0.id == id }
        records.delete(.session, key: id)
    }

    /// Adds a finished session as it is. Demo history uses this.
    func importSession(_ s: Session) {
        guard !s.isActive else { return }
        sessions.append(s)
        sessions.sort { $0.startedAt < $1.startedAt }
        persist(s)
    }

    /// How a workout felt, during it or after. Everything else about a finished one stays as it was.
    func feel(_ f: Felt, session id: String, set: String? = nil) throws {
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { throw StoreError("No session with id \(id).") }
        var s = sessions[i]
        guard s.feel(f, set: set) else { throw StoreError("No set with id \(set ?? "") in that session.") }
        sessions[i] = s
        persist(s)
        if s.isActive { onSession?(s) }
    }

    private func persist(_ s: Session) { records.put(.session, key: s.id, order: s.startedAt.timeIntervalSince1970, s) }

    /// The last time this exercise was finished, for "last time" hints.
    func lastSets(named name: String, before: Date = .now) -> [WorkSet] {
        for s in sessions.reversed() where !s.isActive && s.startedAt < before {
            if let e = s.blocks.flatMap(\.exercises).first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                let done = e.sets.filter { $0.status == .done }
                if !done.isEmpty { return done }
            }
        }
        return []
    }

    // MARK: Food

    func foods(on day: Day) -> [FoodEntry] { foods.filter { $0.day == day }.sorted { $0.at < $1.at } }
    func nutrients(on day: Day) -> [String: Double] { foods(on: day).reduce(into: [:]) { $0.merge($1.nutrients, uniquingKeysWith: +) } }

    func saveFood(_ f: FoodEntry) {
        let isNew = !foods.contains { $0.id == f.id }
        let oldDay = foods.first { $0.id == f.id }?.day
        foods.removeAll { $0.id == f.id }
        foods.append(f)
        records.put(.food, key: f.id, order: f.at.timeIntervalSince1970, f)
        runFoodChecks(on: f.day)
        if let oldDay, oldDay != f.day { runFoodChecks(on: oldDay) }
        if isNew { onFood?(f) }
    }
    func deleteFood(_ id: String) {
        guard let f = foods.first(where: { $0.id == id }) else { return }
        foods.removeAll { $0.id == id }
        records.delete(.food, key: id)
        runFoodChecks(on: f.day)
    }

    // MARK: Promises that check themselves

    func runFoodChecks(on day: Day, today: Day = .today) {
        let totals = nutrients(on: day), any = !foods(on: day).isEmpty
        for c in commitments where c.check?.source == "food" {
            apply(c, value: any ? totals[c.check!.metric] ?? 0 : nil, on: day, today: today)
        }
    }

    func runHealthCheck(metric: String, values: [Day: Double], today: Day = .today) {
        readings[metric, default: [:]].merge(values) { $1 }
        for c in commitments where c.check?.source == "health" && c.check?.metric == metric {
            for (day, v) in values { apply(c, value: v, on: day, today: today) }
        }
    }

    private func apply(_ c: Commitment, value: Double?, on day: Day, today: Day) {
        // What a person or the coach said always beats a sensor.
        // Except a miss they called early: getting there after all makes it kept.
        let called = entry(c.id, on: day).map { $0.source == "honest" && $0.status == .missed } ?? false
        if let e = entry(c.id, on: day), e.source != "auto", !called { return }
        guard let check = c.check, c.isActive(on: day) else { return }
        if called {
            guard let value, let min = check.min, value >= min, check.max == nil || (day < today && value <= check.max!) else { return }
        }
        guard let value else { return clearLog(c.id, on: day) }
        let over = check.max.map { value > $0 } ?? false
        let reached = check.min.map { value >= $0 } ?? true
        let dayDone = day < today
        // A ceiling can only be confirmed once the day is over; going past it is known right away.
        if over { log(c.id, on: day, .missed, note: Fmt.number(value), source: "auto") }
        else if reached && (check.max == nil || dayDone) { log(c.id, on: day, .kept, note: Fmt.number(value), source: "auto") }
        else if dayDone { log(c.id, on: day, .missed, note: Fmt.number(value), source: "auto") }
        else { clearLog(c.id, on: day) }
    }

    /// Settles recent days whose ceilings couldn't be judged while they were still going.
    func settleChecks(today: Day = .today) {
        for i in 0...7 { runFoodChecks(on: today.adding(-i), today: today) }
    }

    // MARK: Measurements

    func saveMeasurement(_ m: Measurement) {
        measurements.removeAll { $0.id == m.id }
        measurements.append(m)
        measurements.sort { $0.at < $1.at }
        records.put(.measurement, key: m.id, order: m.at.timeIntervalSince1970, m)
    }
    func deleteMeasurement(_ id: String) {
        measurements.removeAll { $0.id == id }
        records.delete(.measurement, key: id)
    }

    // MARK: Check-ins

    func saveCheckIn(_ c: CheckIn) {
        checkIns.removeAll { $0.id == c.id }
        checkIns.append(c)
        checkIns.sort { $0.at < $1.at }
        records.put(.checkIn, key: c.id, order: c.at.timeIntervalSince1970, c)
        onCheckIns?(checkIns)
    }
    func deleteCheckIn(_ id: String) {
        checkIns.removeAll { $0.id == id }
        records.delete(.checkIn, key: id)
        onCheckIns?(checkIns)
    }

    /// Moves due check-ins into the chat. Returns the ones that want the coach to follow up.
    func deliverCheckIns(now: Date = .now) -> [CheckIn] {
        var due: [CheckIn] = []
        for c in checkIns where !c.delivered && c.at <= now {
            due.append(c)
            appendChat(ChatMessage(role: .coach, text: c.message, at: c.at))
            var c = c
            if let every = c.repeatDays, every > 0 {
                while c.at <= now { c.at = Calendar.current.date(byAdding: .day, value: every, to: c.at)! }
            } else {
                c.delivered = true
            }
            saveCheckIn(c)
        }
        return due
    }

    // MARK: Chat

    /// What the coach last said on a day, for Today: up to two texts, and none from before their own last message.
    /// Texts from another day, or about a day that has since been planned differently, stay in the chat only.
    func latestTexts(on day: Day) -> [ChatMessage] {
        let run = chat.filter { $0.role != .activity }.suffix(8).reversed().prefix { $0.role == .coach && Day(containing: $0.at) == day }
        let off = tookOff(day)
        return run.filter { !$0.text.isEmpty && (off == nil || $0.at > off!) && !isOutdated($0, on: day) }.prefix(2).reversed()
    }

    /// The plan changed after a text, and other things are due now than when it was said.
    /// A text from just before the coach's own change is about that change, so it stays.
    private func isOutdated(_ m: ChatMessage, on day: Day) -> Bool {
        let later = planVersions.filter { $0.date > m.at }
        guard let then = later.first?.plan, later.contains(where: { $0.byHand == true || $0.date.timeIntervalSince(m.at) > 600 }) else { return false }
        func due(_ p: Plan?) -> Set<[String?]> { Set(self.due(on: day, of: p?.commitments ?? []).map { d in
            let s = p?.planned(d.commitment.id, on: day)
            return [d.commitment.id, s?.workoutID ?? d.commitment.workoutID, s?.title, s?.outline]
        }) }
        return due(then) != due(plan)
    }

    /// The app's own words for Today while the coach has said nothing that fits.
    func dayLine(on day: Day) -> String? {
        let due = due(on: day)
        guard !due.isEmpty else { return nil }   // the screen already says so
        if isOff(day, due) { return "A day off. Nothing counts today." }
        let open = due.filter { $0.outcome == .pending }.map(\.commitment)
        guard !open.isEmpty else { return "Nothing left for today." }
        guard let train = open.first(where: \.isWorkout) else {
            let many = open.count > 1
            return due.contains { $0.commitment.isWorkout } ? (many ? "\(open.count) things left today." : "One thing left today.")
                : (many ? "No workout today, \(open.count) things left." : "No workout today, one thing left.")
        }
        let title = plan?.planned(train.id, on: day)?.title ?? train.workoutID.flatMap(workout)?.title ?? train.title
        return "\(title) today" + (open.count == 1 ? "." : open.count == 2 ? ", and one more thing." : ", and \(open.count - 1) more things.")
    }

    private func isOff(_ day: Day, _ due: [(commitment: Commitment, outcome: Occurrence.Outcome)]) -> Bool {
        due.allSatisfy { $0.outcome == .excused && entry($0.commitment.id, on: day)?.status != .missed }
    }

    /// When they marked the whole day as not counting, by hand. What was said before that no longer fits.
    /// Telling the coach instead needs nothing here: their message already ends the older texts.
    private func tookOff(_ day: Day) -> Date? {
        let due = due(on: day)
        guard !due.isEmpty, isOff(day, due) else { return nil }
        return due.compactMap { entry($0.commitment.id, on: day) }.filter { $0.source == "you" }.map(\.loggedAt).max()
    }

    /// The question waiting for an answer. Later texts from the coach don't take its choices away.
    var openQuestion: ChatMessage? {
        guard let i = chat.lastIndex(where: { $0.question != nil }), chat[i].question?.answered == false,
              !chat[i...].contains(where: { $0.role == .user }) else { return nil }
        return chat[i]
    }

    func appendChat(_ m: ChatMessage) {
        chat.append(m)
        records.put(.chat, key: m.id, order: m.at.timeIntervalSince1970, m)
    }
    /// A text the coach sent while the app was closed. It goes where it belongs by time.
    func insertChat(_ m: ChatMessage) {
        guard !chat.contains(where: { $0.id == m.id }) else { return }
        let i = chat.lastIndex { $0.at <= m.at }.map { $0 + 1 } ?? 0
        chat.insert(m, at: i)
        records.put(.chat, key: m.id, order: m.at.timeIntervalSince1970, m)
    }
    func updateChat(_ id: String, persist: Bool = true, _ change: (inout ChatMessage) -> Void) {
        guard let i = chat.lastIndex(where: { $0.id == id }) else { return }
        change(&chat[i])
        if persist { records.put(.chat, key: id, order: chat[i].at.timeIntervalSince1970, chat[i]) }
    }
    func removeChat(_ id: String) {
        chat.removeAll { $0.id == id }
        records.delete(.chat, key: id)
    }

    // MARK: Everything

    func wipe() {
        discardSession()
        // Files are shared by both modes, so clearing the demo only removes what the demo added.
        if isDemo { AttachmentFiles.delete(chat.flatMap(\.attachments).map(\.id) + foods.compactMap(\.attachmentID)) } else { AttachmentFiles.deleteAll() }
        records.wipe()
        load()
        onCheckIns?([])
        // Takes the cooking card and its timers down too.
        onMeals?()
    }
}

struct StoreError: LocalizedError, Equatable {
    let errorDescription: String?
    init(_ s: String) { errorDescription = s }
}
