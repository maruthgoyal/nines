#if DEBUG
import SwiftUI
import UserNotifications

/// Lets screenshots and manual checks jump to a screen:
/// `simctl launch <device> com.maruthgoyal.nines -demo main -screen progress`
/// Only ever touches the demo database.
enum DebugLaunch {
    private static func arg(_ name: String) -> String? { UserDefaults.standard.string(forKey: name) }

    /// `-motionless 1`: changes happen at once, so a test doesn't wait for them to finish.
    static let motionless = Sandbox.name != nil && UserDefaults.standard.bool(forKey: "motionless")

    @MainActor static func prepare() {
        guard Sandbox.name != nil else { return }
        ClaudeClient.onUsage = DebugPort.record
        if motionless { UIView.setAnimationsEnabled(false) }
        // Someone made up is signed in before the app looks.
        if FakeServer.isOn, Sandbox.mode == "live", UserDefaults.standard.bool(forKey: "filled") || UserDefaults.standard.bool(forKey: "fresh") { Cloud.pretend() }
        // A coach text left on the Lock Screen by the test before would land in this one's chat.
        if UserDefaults.standard.bool(forKey: "filled") { UNUserNotificationCenter.current().removeAllDeliveredNotifications() }
        // Nobody's signed in at the start of `-mode none`, whoever the test before this one left.
        if FakeServer.isOn, Sandbox.mode == "none" { Keychain.set(nil) }
        // `-reopen 1`: when iOS starts the app by itself, for a button on the Lock Screen, it opens this same database.
        if let name = arg("store") {
            if UserDefaults.standard.bool(forKey: "reopen") {
                try? FileManager.default.createDirectory(at: Sandbox.parked.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? name.write(to: Sandbox.parked, atomically: true, encoding: .utf8)
                Sandbox.mode = Sandbox.mode
            } else if let old = try? String(contentsOf: Sandbox.parked, encoding: .utf8), !old.isEmpty { try? FileManager.default.removeItem(at: Sandbox.parked) }
        }
        // `-stall 1.5`: the app freezes for that long, over and over, like on a phone that's busy.
        let stall = UserDefaults.standard.double(forKey: "stall")
        if stall > 0 { Timer.scheduledTimer(withTimeInterval: stall + 0.2, repeats: true) { _ in Thread.sleep(forTimeInterval: stall) } }
    }

    @MainActor static func run(_ app: AppModel) async {
        // `-fakekey 1 -filled 1`: a set-up person in live mode with a made-up account.
        if Sandbox.name != nil, FakeServer.isOn, UserDefaults.standard.bool(forKey: "filled"), !app.store.isDemo {
            app.store.wipe()
            // Erasing turns the backup off, because it normally comes with leaving.
            app.store.records.isBackedUp = true
            app.store.updatePrefs { $0.proactive = false }
            app.store.updateProfile { $0.name = "Sam"; $0.facts = ["Trains at home", "Bad left knee", "Hates mornings"].map { .init(text: $0) }; $0.onboarded = true; $0.committed = true; $0.toured = true }
            _ = await Toolbox(store: app.store, services: ToolServices(open: { _ in })).call("set_plan", DemoData.plan)
            app.store.saveCheckIn(CheckIn(at: .now.addingTimeInterval(86400), message: "Made up"))
            for i in 0..<UserDefaults.standard.integer(forKey: "chatfill") { app.store.appendChat(ChatMessage(role: i % 3 == 0 ? .user : .coach, text: i % 3 == 0 ? "Old question \(i)" : "Old answer \(i), long enough that it wraps onto a second line")) }
            // `-ahead 1`: they want texts, and one the coach left with iOS shows after the next full minute.
            if UserDefaults.standard.bool(forKey: "ahead") {
                app.store.updatePrefs { $0.proactive = true }
                app.store.saveCheckIn(CheckIn(id: Away.ahead + "1", at: Date(timeIntervalSinceReferenceDate: ((Date.now.timeIntervalSinceReferenceDate + 90) / 60).rounded(.up) * 60), message: "Shoes by the door?"))
            }
            // `-exercise name`: a workout of just that one, for what happens while its animation is made.
            if let name = arg("exercise") { app.start(Workout(id: "one", title: "One exercise", blocks: [Block(title: "Main", role: "main", exercises: [Exercise(name: name, sets: (0..<3).map { _ in WorkSet(reps: 8, rest: 90) })])])) }
            // `-movein 1`: a file from the personal app is opened, from someone called Robin with one message.
            if UserDefaults.standard.bool(forKey: "movein"), let r = try? RecordStore(name: nil) {
                let old = Store(records: r), file = URL.temporaryDirectory.appending(path: "Nines.\(Move.ending)")
                old.updateProfile { $0.name = "Robin"; $0.onboarded = true; $0.committed = true; $0.toured = true }
                old.updatePrefs { $0.proactive = false; $0.calendarConnected = true }
                old.appendChat(ChatMessage(role: .coach, text: "Moved along with you"))
                try? Move.write(r.toMove(), files: [], to: file)
                app.incoming = file
            }
            if let s = arg("screen"), s.hasPrefix("movement:") { app.sheet = .movement(String(s.dropFirst(9))) }
            if let s = arg("screen"), let v = Screen(rawValue: s) { app.open(v) }
            return
        }
        // `-net script -fresh 1`: someone new in live mode, answered by the scripted coach. Leave out `-fresh` to relaunch as them.
        if Sandbox.name != nil, FakeServer.isOn, BadNetwork.mode == "script", UserDefaults.standard.bool(forKey: "fresh"), !app.store.isDemo {
            app.coach.stop()
            app.store.wipe()
            app.start(.live)
            return
        }
        // Never without a test database: this wipes what it opens.
        guard Sandbox.name != nil, let d = arg("demo"), app.store.isDemo || d == "welcome" else { return }
        if d == "welcome" { return }
        app.coach.stop()
        app.store.wipe()
        if d == "interview" { app.start(.demo); return }
        app.store.updateProfile { $0.name = "Sam"; $0.goals = [.init(title: "Get stronger", why: "Keep up with my kids")]; $0.facts = [.init(text: "Trains in a full gym")]; $0.onboarded = true }
        let tools = Toolbox(store: app.store, services: ToolServices(open: { app.open($0) }))
        let r = await tools.call("set_plan", DemoData.plan)
        if d == "reveal" { print("plan:", r); return }
        DemoData.seedHistory(app.store)
        app.store.updateProfile { $0.committed = true; $0.toured = arg("tour") == "ask" ? nil : arg("tour") != "run" }
        if arg("tour") == "run" { app.startTour(); return }
        if let m = arg("meals") { await DemoMeals.fill(app.store, m) }
        if let r = arg("road") { DemoRoad.fill(app.store, r) }
        // `-set versions -sets 2 -screen rest`: one of the newer kinds of set, so many done, and resting or counting. `-so 6138` is how long it's been.
        if let k = arg("set") {
            DemoRoad.start(app.store, k)
            if let w = arg("wordy") { LongText.fillSession(app.store, atLimits: w == "limits") }
            for _ in 0..<(Int(arg("sets") ?? "0") ?? 0) { if let c = app.store.activeSession?.current { try? app.store.updateSession { $0.mark(c.id, .done, seconds: c.countsUp ? 207 : nil); if $0.current != nil { $0.timer = nil } } } }
            let so = UserDefaults.standard.double(forKey: "so")
            if arg("screen") == "count" { try? app.store.updateSession { $0.startCount(now: .now.addingTimeInterval(-so)) } }
            if arg("screen") == "howfar" { try? app.store.updateSession { $0.startCount(now: .now.addingTimeInterval(-so)); $0.stopCount() } }
            if arg("screen") == "rest" { try? app.store.updateSession { $0.startRest(seconds: 90) } }
            app.showSession = true
            return
        }
        // `-long 1`: a plan written before the coach's text had limits.
        if UserDefaults.standard.bool(forKey: "long") { LongText.fill(app.store) }
        // `-wordy limits|old`: every text the coach writes, as long as it may be or as long as it once could.
        if let w = arg("wordy") { LongText.fillAll(app.store, atLimits: w == "limits") }
        // `-weekly 4`: they train so many times a week, on any days.
        let weekly = UserDefaults.standard.integer(forKey: "weekly")
        if weekly > 0 { app.store.changePlan(reason: "Train on any days", versioned: false) { p in for i in p.commitments.indices where p.commitments[i].isWorkout { p.commitments[i].plannedFrom = nil; p.commitments[i].setSchedule(.timesPerWeek(weekly), from: .today) }; p.settleSessions(today: .today) } }
        // `-rest 1`: nothing is due today. `-rest new`: and nothing was ever kept. `-rest text`: and the coach said something. `-rest tomorrow`: nothing is due then.
        if let r = arg("rest") {
            let off = Day.today.adding(r == "tomorrow" ? 1 : 0)
            app.store.changePlan(reason: "Rest today", versioned: false) { p in
                p.sessions?.removeAll { $0.day >= .today && $0.day.weekday == off.weekday }; p.settleSessions(today: .today)
                for i in p.commitments.indices where p.commitments[i].plannedFrom == nil {
                    var days = Set(1...7)
                    if case .weekdays(let d)? = p.commitments[i].schedule(on: .today) { days = d }
                    p.commitments[i].setSchedule(.weekdays(days.subtracting([off.weekday])), from: .today)
                }
            }
            for c in app.store.commitments { app.store.clearLog(c.id, on: off) }
            // What the sample coach said was about a day with a workout.
            for m in app.store.chat where Day(containing: m.at) == .today { app.store.removeChat(m.id) }
            if r == "new" {
                for f in app.store.foods { app.store.deleteFood(f.id) }
                for c in app.store.commitments { for n in 0..<60 { app.store.clearLog(c.id, on: Day.today.adding(-n)) } }
                // It all began today, so nothing has come due yet either.
                app.store.changePlan(reason: "New", versioned: false) { p in for i in p.commitments.indices { p.commitments[i].phases = p.commitments[i].phases.suffix(1) } }
            }
            if r == "text" { app.store.appendChat(ChatMessage(role: .coach, text: "Nothing on today. Put your feet up.")) }
        }
        // `-changed 1`: the coach changed something this week. Its reason belongs under What changed, further down Plan.
        if UserDefaults.standard.bool(forKey: "changed") { app.store.changePlan(reason: "Moved your legs to Friday since Thursday's your late one.") { $0.summary += " " } }
        // `-changed day`: the coach gave their next training day another workout.
        if arg("changed") == "day" {
            app.store.changePlan(reason: "Swapped one day for the other workout.") { p in
                guard let i = p.sessions?.firstIndex(where: { $0.day > .today }), let other = p.workouts.first(where: { $0.id != p.sessions![i].workoutID }) else { return }
                p.sessions![i].title = other.title; p.sessions![i].workoutID = other.id
            }
        }
        // `-avoid "nuts, dairy"`: an allergy they only mention once there's a plan.
        if let a = arg("avoid") { app.store.updateProfile { $0.avoid = Avoid.split([.init(name: a, allergy: true)]) } }
        // `-began 10`: they started ten days ago, so there's nothing from before.
        if let b = arg("began").flatMap(Int.init) {
            let first = Day.today.adding(-b)
            app.store.changePlan(reason: "Began", versioned: false) { p in
                for i in p.commitments.indices {
                    p.commitments[i].phases[0].from = first
                    if p.commitments[i].phases.count > 1, p.commitments[i].phases[1].from <= first { p.commitments[i].phases.removeFirst() }
                }
            }
            for c in app.store.commitments { for n in b + 1..<90 { app.store.clearLog(c.id, on: Day.today.adding(-n)) } }
            for s in app.store.sessions where s.day < first { app.store.deleteSession(s.id) }
            for m in app.store.measurements where Day(containing: m.at) < first { app.store.deleteMeasurement(m.id) }
            for f in app.store.foods where f.day < first { app.store.deleteFood(f.id) }
            for m in app.store.chat where Day(containing: m.at) < first { app.store.removeChat(m.id) }
            sewAgain(app.store)
        }
        // `-quilt 1`: the first promise came due ten days ago. Weekends are off, and one day was missed.
        if UserDefaults.standard.bool(forKey: "quilt") {
            let first = Day.today.adding(-10)
            app.store.changePlan(reason: "Quilt", versioned: false) { p in
                p.sessions = nil
                for i in p.commitments.indices { p.commitments[i].plannedFrom = nil; p.commitments[i].phases = [.init(from: first, schedule: .weekdays(Set(1...5)))] }
            }
            for c in app.store.commitments { for n in 0..<90 { app.store.clearLog(c.id, on: Day.today.adding(-n)) } }
            for f in app.store.foods { app.store.deleteFood(f.id) }
            let due = (1...10).map { Day.today.adding(-$0) }.filter { $0.weekday <= 5 }
            for (i, d) in due.enumerated() { for c in app.store.commitments { app.store.log(c.id, on: d, i == 2 ? .missed : .kept) } }
        }
        // `-log walk:kept,protein:missed`: how today went so far.
        for l in (arg("log") ?? "").split(separator: ",").map({ $0.split(separator: ":").map(String.init) }) where l.count == 2 {
            if let s = LogEntry.Status(rawValue: l[1]) { app.store.log(l[0], on: .today, s, fraction: s == .partial ? 0.5 : nil) }
        }
        // `-attach 1`: they sent a photo, then a file. Both are drawn here.
        if UserDefaults.standard.bool(forKey: "attach") {
            let plate = UIGraphicsImageRenderer(size: .init(width: 900, height: 700)).image { c in
                UIColor(red: 0.8, green: 0.7, blue: 0.55, alpha: 1).setFill(); c.fill(.init(x: 0, y: 0, width: 900, height: 700))
                for (r, u) in [(CGRect(x: 170, y: 70, width: 560, height: 560), UIColor.white), (.init(x: 260, y: 170, width: 230, height: 200), .systemOrange), (.init(x: 430, y: 300, width: 220, height: 220), .systemGreen), (.init(x: 280, y: 370, width: 180, height: 160), .systemBrown)] { u.setFill(); c.cgContext.fillEllipse(in: r) }
            }
            let pdf = FileManager.default.temporaryDirectory.appending(path: "Blood test.pdf")
            try? UIGraphicsPDFRenderer(bounds: .init(x: 0, y: 0, width: 400, height: 560)).pdfData { c in c.beginPage(); ("Made up" as NSString).draw(at: .init(x: 40, y: 40)) }.write(to: pdf)
            if let a = try? Media.photo(plate, name: "Lunch") { app.store.appendChat(ChatMessage(role: .user, text: "Lunch", attachments: [a])) }
            app.store.appendChat(ChatMessage(role: .coach, text: "Looks like about 40 g of protein. Nice plate."))
            if let a = try? Media.file(pdf) { app.store.appendChat(ChatMessage(role: .user, text: "And my blood test from last week", attachments: [a])) }
            app.store.appendChat(ChatMessage(role: .coach, text: "Got it. Iron's a bit low, so we'll work some lentils in."))
        }
        // `-almost 1`: they began six days ago and kept everything. Only today's walk is still open.
        if UserDefaults.standard.bool(forKey: "almost") {
            let first = Day.today.adding(-6)
            app.store.changePlan(reason: "Almost", versioned: false) { p in
                p.sessions = nil
                for i in p.commitments.indices { p.commitments[i].plannedFrom = nil; p.commitments[i].check = nil; p.commitments[i].phases = [.init(from: first, schedule: .weekdays(Set(1...7)))] }
            }
            for c in app.store.commitments { for n in 0..<90 { app.store.clearLog(c.id, on: Day.today.adding(-n)) } }
            for c in app.store.commitments { for n in 0...6 where n > 0 || c.id != "walk" { app.store.log(c.id, on: Day.today.adding(-n), .kept) } }
            sewAgain(app.store)
        }
        // `-milestone month:4`: the celebration of the fourth month. `-at 1.5` holds it at that second, `-card 1` shows what they'd share.
        if let m = arg("milestone")?.split(separator: ":").map(String.init), let kind = m.first.flatMap(Milestone.Kind.init) {
            app.store.updateProfile { $0.goals.append(.init(title: "Lose a little fat")) }
            app.milestone = .sample(kind, Int(m.last!) ?? 1, app.store)
        }
        // `-newchat 1`: nobody has said anything yet.
        if UserDefaults.standard.bool(forKey: "newchat") { for m in app.store.chat { app.store.removeChat(m.id) } }
        guard let s = arg("screen") else { return }
        // `-lift "Bench press" -from 115 -to 115`: resting between two sets of that, in pounds on a bar. `-plates 0`: nothing to load.
        if let name = arg("lift") {
            let bar: BarLoad = arg("plates") == "0" ? .noPlates : BarLoad(weight: 45), d = UserDefaults.standard
            let sets = [d.double(forKey: "from"), d.double(forKey: "to"), d.double(forKey: "to")].map { WorkSet(reps: 8, weight: $0, weightUnit: "lb", label: "Aim for 8", rest: 180) }
            app.start(Workout(id: "lift", title: "Lift", blocks: [Block(title: "Main", role: "main", exercises: [Exercise(name: name, sets: sets, bar: bar), Exercise(name: "Row", sets: sets)])]))
            if let c = app.store.activeSession?.current { try? app.store.updateSession { $0.mark(c.id, .done); $0.startRest(seconds: 180) } }
            return
        }
        if s.hasPrefix("session") {
            app.start(app.store.workout(arg("workout") ?? "full-a")!)
            let n = Int(arg("sets") ?? "0") ?? 0
            for i in 0..<n { if let c = app.store.activeSession?.current { try? app.store.updateSession { $0.mark(c.id, i == 2 ? .missed : .done); $0.timer = nil } } }
            // `-rest 25`: a shorter rest than usual.
            if s == "session-rest" { try? app.store.updateSession { $0.startRest(seconds: Int(arg("rest") ?? "") ?? 90) } }
            if s == "session-hold" { try? app.store.updateSession { $0.startHold() } }
            if s == "session-chat" { try? await Task.sleep(for: .seconds(1)); app.sheet = .sessionChat }
            if s == "session-min" { app.showSession = false }
            // `-hands 1`: hands-free is on.
            if UserDefaults.standard.bool(forKey: "hands") { try? await Task.sleep(for: .seconds(4)); app.handsFree.start() }
        } else if s.hasPrefix("movement:") { app.sheet = .movement(String(s.dropFirst(9))) }
        else if let screen = Screen(rawValue: s) { app.open(screen) }
        if let t = arg("say") { try? await Task.sleep(for: .seconds(1)); app.coach.send(t) }
    }
}

extension DebugLaunch {
    /// Milestone quilts from the history as it is now, all of them seen.
    @MainActor private static func sewAgain(_ store: Store) {
        for m in store.milestones { store.records.delete(.milestone, key: m.id) }
        store.milestones = []
        store.sewMilestones()
        store.sawMilestones()
    }
}

extension Milestone {
    /// Made up, with the demo's own cloths and results.
    @MainActor static func sample(_ kind: Kind, _ number: Int, _ store: Store) -> Milestone {
        var r = DemoData.Seeded(state: 7)
        // `-cloths sky,mustard,pink`: someone else's cloths.
        let asked = (UserDefaults.standard.string(forKey: "cloths") ?? "").split(separator: ",").compactMap { Cloth(rawValue: String($0)) }
        let mine = asked.isEmpty ? store.commitments.map { $0.cloth ?? .teal } : asked, today = Day.today
        let patches = (0..<kind.days).map { i -> String in
            if kind.days > 7, Int.random(in: 0..<30, using: &r) == 0 { return Patch.missed.code }
            return Patch.kept(mine.enumerated().filter { n, _ in n > 0 || i % 2 == 0 }.map(\.element).filter { _ in Double.random(in: 0...1, using: &r) < 0.96 }).code
        }
        return Milestone(kind: kind, number: number, picture: number - 1, day: today, patches: patches, kept: 95, due: 100, wins: store.wins(from: today.adding(1 - max(30, kind.days)), to: today), isMonth: kind == .month)
    }
}

extension PlanPage {
    /// `-page day:3|promise:walk:3|food`: a page on Plan, so many days from today.
    @MainActor private static var shown = false
    @MainActor static func asked(_ store: Store) -> PlanPage? {
        guard !shown, let p = UserDefaults.standard.string(forKey: "page")?.split(separator: ":").map(String.init), let kind = p.first else { return nil }
        shown = true
        let day = Day.today.adding(Int(p.last!) ?? 1)
        return switch kind {
        case "day": .day(day)
        case "promise": store.commitment(p[1]).map { store.page(for: $0, on: day) }
        default: .food
        }
    }
}
#endif
