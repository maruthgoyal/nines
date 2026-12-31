import Foundation
import Observation

/// Reads the workout out loud and takes "done", "8 reps" or "missed" for an answer.
/// One rule: what's on screen follows the microphone itself, never what the app meant to do.
@MainActor @Observable
final class HandsFree {
    private(set) var isOn = false
    /// What's being said right now.
    private(set) var saying: String?
    /// Asked of the microphone, not remembered.
    private(set) var micOn = false
    /// Someone is talking.
    private(set) var hearsVoice = false
    private(set) var trouble: MicTrouble?
    /// What was just logged by voice, with Undo beside it.
    private(set) var logged: String?
    private(set) var choice: Choice?
    /// Couldn't work out the number for this set, so it stopped asking.
    private(set) var givenUpOn: String?

    struct Choice: Equatable { var setID: String, a: Int, b: Int, weight: Double? }

    @ObservationIgnored private let ears: Ears
    @ObservationIgnored private let mouth: Mouth
    @ObservationIgnored weak var app: AppModel?
    @ObservationIgnored var onMic: () -> Void = {}
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var watch: Task<Void, Never>?
    @ObservationIgnored private var last: Moment?
    @ObservationIgnored private var prefix: String?
    @ObservationIgnored private var tries = 0
    @ObservationIgnored private var forgetAt: Date?
    @ObservationIgnored private var counted = 0
    @ObservationIgnored private var started: String?
    /// The workout isn't in front: a chat or the camera is over it, or it's been put away.
    @ObservationIgnored private var covered = false

    /// The cooking session it reads out, when it isn't a workout.
    private(set) var prepID: String?
    @ObservationIgnored private var lastPrep: PrepMoment?

    /// What the workout is waiting for. Only a new one is worth saying something about.
    private struct Moment: Equatable {
        let set: String?, timer: Session.SetTimer.Kind?, of: String?
        init(_ s: Session) { set = s.current?.id; timer = s.timer?.kind; of = s.timer?.setID }
    }

    init(ears: Ears, mouth: Mouth) {
        self.ears = ears; self.mouth = mouth
        ears.heard = { [weak self] in self?.heard($0) }
        ears.voice = { [weak self] in self?.hearsVoice = $0 }
        ears.changed = { [weak self] in self?.micChanged() }
    }

    static func make() -> HandsFree {
        #if DEBUG
        // `-ears phone`: the real microphone and what iOS asks about it, without a sound.
        if UserDefaults.standard.string(forKey: "ears") == "phone" { return HandsFree(ears: PhoneEars(), mouth: SilentMouth()) }
        // `-ears coach`: the coach's real voice, turned all the way down with `-quiet 1`, and nobody answers.
        if UserDefaults.standard.string(forKey: "ears") == "coach" { return HandsFree(ears: ScriptedEars("coach"), mouth: CoachMouth()) }
        if let kind = UserDefaults.standard.string(forKey: "ears") { return HandsFree(ears: ScriptedEars(kind), mouth: SilentMouth()) }
        // Tests stay silent, and never open the Mac's microphone.
        if Sound.isQuiet || Sandbox.name == "unit" { return HandsFree(ears: ScriptedEars("script"), mouth: SilentMouth()) }
        #endif
        return HandsFree(ears: PhoneEars(), mouth: CoachMouth())
    }

    private var session: Session? { app?.store.activeSession }

    // MARK: On and off

    func start() {
        guard !isOn, let s = session, s.current != nil else { return }
        isOn = true
        trouble = nil
        last = Moment(s)
        say(Self.line(s, app!.store.profile, first: true))
        watch = Task { [weak self] in
            while !Task.isCancelled { self?.look(); try? await Task.sleep(for: .seconds(0.25)) }
        }
    }

    /// Cooking, with hands that are covered in something.
    func start(prep id: String) {
        guard prepID != id || !isOn else { return }
        stop()
        guard let s = app?.store.prep(id), !s.steps.isEmpty else { return }
        isOn = true; prepID = id
        let now = PrepMoment(s)
        lastPrep = now
        say(Self.line(s, now))
        watch = Task { [weak self] in
            while !Task.isCancelled { self?.look(); try? await Task.sleep(for: .seconds(0.25)) }
        }
    }

    /// A while after the app is opened, so it's out of the way of everything else.
    func warmUp() {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard let self, let app, app.store.prefs.hasVoice, app.store.profile.onboarded, app.isInFront else { return }
            mouth.warmUp()
        }
    }

    /// Both the talking and the microphone, at once.
    func stop() {
        guard isOn else { return mouth.letGo() }
        isOn = false
        prepID = nil; lastPrep = nil
        job?.cancel(); watch?.cancel()
        mouth.hush(); mouth.letGo(); ears.rest()
        saying = nil; logged = nil; choice = nil; givenUpOn = nil; trouble = nil; prefix = nil; last = nil; forgetAt = nil; tries = 0; counted = 0
        refresh()
    }

    func settingsChanged() {
        guard isOn, let p = app?.store.prefs else { return }
        if !p.hasVoice { stop() } else if !p.listens { ears.close(); refresh() }
    }

    func cover(_ now: Bool) {
        guard now != covered else { return }
        covered = now
        guard isOn else { return }
        if now { job?.cancel(); mouth.hush(); saying = nil; ears.close(); refresh() } else { listen() }
    }

    /// Call on every change to the workout.
    func follow(_ s: Session?) {
        guard prepID == nil else { return }
        guard let s, s.isActive else { started = nil; return stop() }
        // Once per workout, so turning it off keeps it off.
        if started != s.id {
            started = s.id
            if app?.store.prefs.hasVoice == true { mouth.prepare() }
            if !isOn, let p = app?.store.prefs, p.hasVoice, p.voiceAlways == true { return start() }
        }
        guard isOn else { return }
        guard s.current != nil else {
            // The microphone never stays on after the last set.
            let bye = [prefix, "That's every set. Nice work."].compactMap { $0 }.joined(separator: " ")
            prefix = nil; choice = nil; last = nil
            return covered ? stop() : say(bye) { [weak self] in self?.stop() }
        }
        let now = Moment(s)
        guard now != last else { return }
        let before = last
        last = now
        choice = nil; tries = 0; givenUpOn = nil; counted = 0
        let line = Self.line(s, app!.store.profile, first: false, restOver: before?.timer == .rest && now.timer == nil && now.set == before?.set)
        say([prefix, line].compactMap { $0 }.joined(separator: " "))
        prefix = nil
    }

    // MARK: Talking and listening take turns

    private func say(_ line: String, then after: (() -> Void)? = nil) {
        job?.cancel()
        mouth.hush(); ears.close()
        guard !covered, !line.isEmpty else { saying = nil; refresh(); after?(); return }
        saying = line
        refresh()
        job = Task { [weak self] in
            await self?.mouth.say(line)
            guard !Task.isCancelled, let self else { return }
            saying = nil
            if let after { after() } else { await open() }
        }
    }

    private func listen() {
        job?.cancel()
        job = Task { [weak self] in await self?.open() }
    }

    private func open() async {
        if logged != nil, forgetAt == nil { forgetAt = .now.addingTimeInterval(5) }
        guard isOn, !covered, app?.store.prefs.listens == true, isWaiting else { trouble = nil; return refresh() }
        let problem = await ears.open()
        guard !Task.isCancelled else { return }
        trouble = problem
        refresh()
    }

    /// There's something to say "done" to.
    private var isWaiting: Bool { prepID == nil ? session?.current != nil : lastPrep.map { $0.step != nil } ?? false }

    private func refresh() {
        let now = ears.isOn
        if !now { hearsVoice = false }
        guard now != micOn else { return }
        micOn = now
        onMic()
    }

    /// A call started or ended, or headphones were plugged in.
    private func micChanged() {
        refresh()
        guard isOn, saying == nil, !micOn else { return }
        trouble = app?.store.prefs.listens == true ? .busy : nil
        listen()
    }

    private func look() {
        // Keeps timers moving while the phone is locked and the workout isn't drawn.
        if prepID == nil { app?.tick() }
        // The coach can change these too.
        settingsChanged()
        refresh()
        if let t = forgetAt, t < .now { logged = nil; forgetAt = nil }
        if prepID != nil { return followPrep() }
        // The last five seconds of a hold, out loud. The microphone stays off between the numbers.
        guard !covered, let t = session?.timer, t.kind == .hold, t.pausedRemaining == nil, t.startedAt <= .now else { return }
        let n = Int(t.remaining(at: .now).rounded(.up))
        if (1...5).contains(n), n != counted, t.length > 6 {
            counted = n
            job?.cancel(); mouth.hush(); ears.close()
            saying = "\(n)"
            refresh()
            job = Task { [weak self] in await self?.mouth.say("\(n)") }
        }
    }

    // MARK: What they said

    private var moment: Spoken.Moment? {
        if prepID != nil { return lastPrep.flatMap { $0.step == nil ? nil : $0.bell ? .ringing : .step } }
        guard let s = session, let step = s.current else { return nil }
        if let c = choice { return .choosing(c.a, c.b) }
        if let t = s.timer { return t.kind == .rest ? .rest : .holding }
        if step.set.isHold || step.countsUp { return .hold }
        let set = s.shown(step), w = set.actualWeight ?? set.weight ?? 0
        return .set(reps: set.actualReps, weight: w > 0 ? w : nil, counted: set.reps != nil || set.isOpenEnded)
    }

    private func heard(_ words: String) {
        if prepID != nil { return heardCooking(words) }
        guard isOn, saying == nil, let app, let s = session, let step = s.current, let moment else { return }
        // One of the other versions, by its name.
        if s.timer?.kind != .hold, s.timer?.kind != .count, let o = step.exercise.spokenChoice(words) {
            if o.id != step.exercise.using ?? ExerciseOption.planned {
                prefix = "\(o.label)."
                _ = try? app.store.updateSession { $0.use(o.id, for: step.exercise.id) }
                follow(app.store.activeSession)
            }
            return
        }
        guard let said = Spoken.read(words, at: moment) else {
            if choice != nil { ask() }
            return
        }
        switch said {
        case .done(let reps, let weight):
            if s.timer?.kind == .hold || s.timer?.kind == .count { prefix = "Done."; app.mark(step.id, .done); return }
            log(step, reps: reps, weight: weight ?? choice?.weight)
        case .missed:
            logged = "Set \(step.number) missed"; forgetAt = nil; prefix = "Missed."
            app.mark(step.id, .missed)
        case .start: try? app.store.updateSession { $0.startTimer() }
        case .skipRest: try? app.store.updateSession { $0.timer = nil }
        case .moreRest: try? app.store.updateSession { $0.extendTimer(by: 30) }; say("30 more seconds.")
        case .undo: undo()
        case .again: say(Self.line(s, app.store.profile, first: true))
        case .skipStep: break
        case .stop: stop()
        case .unsure(let a, let b, let weight):
            guard givenUpOn != step.id else { return }
            choice = .init(setID: step.id, a: a, b: b, weight: weight)
            ask()
        }
    }

    /// Asks twice. After that they can tap it.
    private func ask() {
        guard let c = choice else { return }
        tries += 1
        if tries > 2 { choice = nil; givenUpOn = c.setID; say("Tap it instead.") } else { say("Was that \(c.a) or \(c.b)?") }
    }

    /// One of the two, tapped.
    func choose(_ reps: Int) {
        guard let c = choice, let step = session?.current, step.id == c.setID else { return }
        log(step, reps: reps, weight: c.weight)
    }

    private func log(_ step: Session.Step, reps: Int?, weight: Double?) {
        guard let app, let s = session else { return }
        if reps != nil || weight != nil { try? app.store.updateSession { $0.adjust(step.id, reps: reps, weight: weight) } }
        let set = s.step(step.id).map(s.shown) ?? step.set, r = reps ?? set.actualReps, w = weight ?? set.actualWeight ?? set.weight ?? 0
        let what = r.map { w > 0 ? "\($0) at \(PlateStack.weight(w))" : "\($0) reps" }
        logged = what.map { "\($0) logged" } ?? "Set \(step.number) logged"; forgetAt = nil
        prefix = what.map { "\($0)." } ?? "Done."
        app.mark(step.id, .done)
    }

    func undo() {
        guard let app else { return }
        if let id = prepID { logged = nil; forgetAt = nil; prefix = "Back a step."; try? app.store.changePrep(id) { $0.back() }; return followPrep() }
        logged = nil; forgetAt = nil; prefix = "Undone."
        try? app.store.updateSession { $0.undo() }
    }

    // MARK: Cooking

    /// Ringing comes with time and not with a change, so this is also asked four times a second.
    private func followPrep() {
        guard isOn, let id = prepID else { return }
        guard let s = app?.store.prep(id), s.finishedAt == nil else { return stop() }
        let now = PrepMoment(s)
        guard now != lastPrep else { return }
        lastPrep = now
        let line = [prefix, Self.line(s, now)].compactMap { $0 }.joined(separator: " ")
        prefix = nil
        if now.step == nil, !now.timers { say(line) { [weak self] in self?.stop() } } else { say(line) }
    }

    private func heardCooking(_ words: String) {
        guard isOn, saying == nil, let app, let id = prepID, let s = app.store.prep(id), let moment, let step = s.steps.first(where: { $0.id == lastPrep?.step }), let said = Spoken.read(words, at: moment) else { return }
        func change(_ run: (inout PrepSession) -> Void) { try? app.store.changePrep(id, run); followPrep() }
        switch said {
        case .done:
            if moment == .ringing { change { $0.heard(step.id) } } else {
                logged = "\(step.title), done"; forgetAt = nil
                prefix = step.minutes.map { "\($0) minutes, starting now." }
                change { $0.finish(step.id) }
            }
        case .skipStep: logged = "\(step.title), skipped"; forgetAt = nil; prefix = "Skipped."; change { $0.skip(step.id) }
        case .moreRest: prefix = "5 more minutes."; change { $0.more(step.id, minutes: 5) }
        case .undo: undo()
        case .again: say(Self.line(s, lastPrep!))
        case .stop: stop()
        case .missed, .start, .skipRest, .unsure: break
        }
    }

    // MARK: What it says: short, and only what helps

    static func line(_ s: Session, _ p: Profile, first: Bool, restOver: Bool = false) -> String {
        guard let step = s.current else { return "" }
        let set = s.shown(step), stack = p.loading(set, of: step.exercise)?.stack, unit = set.weightUnit ?? "kg"
        if let t = s.timer {
            if t.kind == .count { return "Go. Say done when you finish." }
            guard t.kind == .rest else { return "Hold for \(seconds(Int(t.length.rounded())))." }
            var out = ["Rest \(seconds(Int(t.length.rounded())))."]
            if s.step(t.setID)?.exercise.id != step.exercise.id { out.append("Next, \(step.exercise.name).") }
            switch p.plateChange(in: s, after: t.setID) {
            case nil, "Same plates": break
            case let change? where change.hasPrefix("Add") || change.hasPrefix("Take"): out.append(change + ".")
            default: out.append(plates(stack, unit))
            }
            return out.joined(separator: " ")
        }
        var out: [String] = restOver ? ["Rest over."] : []
        let new = step.number == 1 || first
        if new { out.append(step.exercise.name + ".") }
        if !new || step.number > 1 { out.append("Set \(step.number).") }
        out.append(target(set) + ".")
        // During a rest it already said what to load.
        if new, !restOver, let stack { out.append(plates(stack, unit)) }
        return out.joined(separator: " ")
    }

    private static func plates(_ s: PlateStack?, _ unit: String) -> String { s.map { $0.spoken(unit).replacingOccurrences(of: #" [0-9.]+ (pound|kilo) bar\.$"#, with: "", options: .regularExpression) } ?? "" }

    private static func target(_ s: WorkSet) -> String {
        let w = s.actualWeight ?? s.weight ?? 0
        var out = s.actualReps.map { $0 == 1 ? "1 rep" : "\($0) reps" } ?? (s.isHold ? "Hold for \(seconds(s.seconds ?? 0)). Say start" : s.isOpenEnded ? "As many as you can" : s.headline)
        if w > 0 { out += " at \(PlateStack.weight(w))" }
        if let side = s.side { out += ", \(side)" }
        return out
    }

    private static func seconds(_ n: Int) -> String {
        let m = n / 60, r = n % 60, mins = m == 1 ? "1 minute" : "\(m) minutes"
        return n < 60 || n == 90 ? "\(n) seconds" : r == 0 ? mins : "\(mins) \(r)"
    }
}
