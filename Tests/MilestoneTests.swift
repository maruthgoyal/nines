import XCTest
@testable import Coach

final class MilestoneTests: XCTestCase {
    private let start = Day("2026-01-05")!

    // MARK: The pictures

    func testEveryPictureHasAPieceForEachDay() {
        for k in Milestone.Kind.allCases {
            for n in 0..<(k == .month ? QuiltDesign.months.count : 1) {
                let d = Milestone.design(k, n)
                XCTAssertEqual(d.pieces.count, k.days, d.name)
                for p in d.pieces + d.trim.map({ .init(points: $0.points, group: 0) }) {
                    XCTAssertGreaterThan(PieceOutline(points: p.points).area, 0, "\(d.name): clockwise, or its seams and stitches go outward")
                    XCTAssertTrue(CGRect(x: 0, y: 0, width: 1, height: 1).contains(PieceOutline(points: p.points).bounds), d.name)
                }
                XCTAssertTrue(d.pieces.allSatisfy { $0.points.count == 4 }, d.name)
            }
        }
        XCTAssertEqual(Set(QuiltDesign.months.map(\.name)).count, 9, "nine months of the year have a quilt of their own")
    }

    func testEveryQuiltHasAShortStory() {
        let designs = Milestone.Kind.allCases.filter { $0 != .month }.map { Milestone.design($0, 0) } + QuiltDesign.months
        XCTAssertEqual(Set(designs.map(\.name)), Set(QuiltStory.all.keys))
        for d in designs {
            guard let s = QuiltStory.all[d.name] else { continue }
            XCTAssertLessThanOrEqual(s.lead.count, 75, d.name)
            XCTAssertLessThanOrEqual(s.text.count, 260, "\(d.name): a label, not an essay")
            XCTAssertLessThanOrEqual(s.look.count, 85, d.name)
            XCTAssertEqual(s.link.scheme, "https")
        }
    }

    func testPatchesComeBackAsTheyWere() {
        for p in [Patch.kept([.teal, .lilac]), .missed, .blank, .rest] { XCTAssertEqual(Patch(code: p.code), p) }
        XCTAssertEqual(Patch([(.teal, .honestMiss), (.sky, .kept(0.5))]), .kept([.sky]))
        XCTAssertEqual(Patch([(.teal, .honestMiss), (.sky, .unlogged)]), .missed)
        XCTAssertEqual(Patch([(.teal, .excused)]), .rest)
    }

    // MARK: When one is finished

    /// Ten promises a day, with so many kept.
    private func run(_ kept: [Double], target: Double = 0.9) -> [(day: Int, kind: Milestone.Kind, number: Int)] {
        var rules = MilestoneRules(start: start, days: kept.map { k in var r = Reliability(); r.due = 10; r.kept = k; return r }, target: target, done: [])
        var out: [(Int, Milestone.Kind, Int)] = []
        for i in kept.indices {
            guard let r = rules.reached(at: i) else { continue }
            out.append((i + 1, r.kind, r.number))
            rules.done.append(Milestone(kind: r.kind, number: r.number, day: start.adding(i), patches: [], kept: 1, due: 1, isMonth: r.isMonth))
        }
        return out
    }

    func testTwoGoodYears() {
        let all = run(Array(repeating: 10, count: 731))
        XCTAssertEqual(all.map { "\($0.day) \(Milestone.title($0.kind, $0.number))" }, [
            "7 1 week", "14 2 weeks", "30 1 month", "60 Month 2", "90 3 months", "120 Month 4", "150 Month 5", "180 6 months",
            "210 Month 7", "240 Month 8", "270 Month 9", "300 Month 10", "330 Month 11", "360 Month 12", "365 1 year",
        ] + all.dropFirst(15).map { "\($0.day) \(Milestone.title($0.kind, $0.number))" })
        let second = all.filter { $0.day > 365 }
        XCTAssertEqual(second.map(\.kind).filter(\.isBig), [.quarter, .half, .year])
        XCTAssertEqual(second.last?.day, 730)
        XCTAssertTrue(zip(all, all.dropFirst()).allSatisfy { $0.day < $1.day }, "never two in a day")
        XCTAssertEqual(all.count { $0.kind == .week }, 1)
    }

    func testOneMissDoesntStartItOver() {
        XCTAssertEqual(run([10, 10, 4, 10, 10, 10, 10]).map(\.day), [7], "64 of 70 is enough at 90%")
        XCTAssertEqual(run([10, 10, 0, 10, 10, 10, 10]).map(\.day), [], "60 of 70 isn't")
        XCTAssertEqual(run([10, 10, 0, 10, 10, 10, 10, 10, 10, 10]).map(\.day), [10], "the week it was in has to pass, and nothing more")
        XCTAssertEqual(run([10, 10, 0, 10, 10, 10, 10], target: 0.8).map(\.day), [7], "their own target")
    }

    func testABadMonthOnlyDelaysIt() {
        let days = Array(repeating: 10.0, count: 30) + Array(repeating: 5, count: 30) + Array(repeating: 10, count: 40)
        let months = run(days).filter { $0.kind == .month }
        XCTAssertEqual(months.map(\.number), [1, 2])
        XCTAssertEqual(months.first?.day, 30)
        XCTAssertEqual(months.last?.day, 84, "27 good days of 30, where 6 of the 30 are still from the bad stretch")
    }

    func testDaysOffAreNoMilestone() {
        let r = MilestoneRules(start: start, days: Array(repeating: Reliability(), count: 40), target: 0.9, done: [])
        for i in 0..<40 { XCTAssertNil(r.reached(at: i)) }
    }

    func testWhatsNext() {
        var r = MilestoneRules(start: start, days: [], target: 0.9, done: [])
        XCTAssertEqual(r.next(at: 2).kind, .week); XCTAssertEqual(r.next(at: 2).wait, 4)
        XCTAssertEqual(r.next(at: 9).kind, .week, "the week still comes first when it isn't done"); XCTAssertEqual(r.next(at: 9).wait, 0)
        func done(_ k: Milestone.Kind, _ i: Int, month: Bool = false) { r.done.append(Milestone(kind: k, number: 1, day: start.adding(i), patches: [], kept: 1, due: 1, isMonth: month)) }
        done(.week, 6); done(.twoWeeks, 13)
        XCTAssertEqual(r.next(at: 13).kind, .month); XCTAssertEqual(r.next(at: 13).wait, 16)
        done(.month, 29, month: true); done(.month, 59, month: true)
        XCTAssertEqual(r.next(at: 60).kind, .quarter, "the big one, when both fall on the same day")
    }

    // MARK: With real records

    @MainActor private func store(days: Int, target: Double = 0.9) throws -> (Store, Day) {
        let s = Store(records: try RecordStore(name: nil))
        s.updateProfile { $0.reliabilityTarget = target }
        s.changePlan(reason: "test") { $0.commitments = [Commitment(id: "p", title: "Protein", kind: "habit", phases: [.init(from: start, schedule: .weekdays(Set(1...7)))], cloth: .pink)] }
        for i in 0..<days { s.log("p", on: start.adding(i), .kept) }
        return (s, start.adding(days - 1))
    }

    @MainActor func testItFinishesWithTheDaysLastPieceAndStaysFinished() throws {
        let (s, day) = try store(days: 6)
        XCTAssertEqual(s.sewMilestones(today: day), [])
        let next = day.adding(1)
        XCTAssertEqual(s.quiltInProgress(today: next)?.wait, 1)
        XCTAssertEqual(s.quiltInProgress(today: next)?.patches.count, 6)
        XCTAssertEqual(s.sewMilestones(today: next), [], "today is still open")
        s.log("p", on: next, .kept)
        let m = try XCTUnwrap(s.sewMilestones(today: next).first)
        XCTAssertEqual(m.kind, .week); XCTAssertEqual(m.patches, Array(repeating: Patch.kept([.pink]).code, count: 7)); XCTAssertFalse(m.seen)
        XCTAssertEqual(s.sewMilestones(today: next), [], "once")
        s.log("p", on: next, .missed)
        XCTAssertEqual(Store(records: s.records).milestones, [m], "what's finished isn't taken away, and it's saved")
        s.sawMilestones()
        XCTAssertTrue(Store(records: s.records).milestones[0].seen)
    }

    @MainActor func testTheFirstLookCatchesUpAndShowsOnlyTheNewest() throws {
        let (s, day) = try store(days: 40)
        let new = s.sewMilestones(today: day)
        XCTAssertEqual(new.map(\.kind), [.week, .twoWeeks, .month])
        XCTAssertEqual(new.map(\.seen), [true, true, false])
        XCTAssertEqual(new.last?.day, start.adding(29))
        XCTAssertEqual(s.quiltInProgress(today: day)?.wait, 20)
        XCTAssertEqual(s.quiltInProgress(today: day)?.design.name, "Bricklayer")
        XCTAssertEqual(s.quiltInProgress(today: day)?.patches.count, 10)
    }

    /// The next quilt has no days yet, and the app closed on it, here and in what the coach reads.
    @MainActor func testTheDayAMonthsQuiltIsFinished() throws {
        let (s, day) = try store(days: 30)
        XCTAssertEqual(s.sewMilestones(today: day).last?.kind, .month)
        let q = try XCTUnwrap(s.quiltInProgress(today: day))
        XCTAssertEqual(q.wait, 30); XCTAssertEqual(q.patches, []); XCTAssertNil(q.rate)
        XCTAssertEqual(s.quiltInProgress(today: day.adding(1))?.patches, [], "the day after, until something's kept")
    }

    @MainActor func testResults() throws {
        let (s, day) = try store(days: 30)
        func train(_ i: Int, _ weight: Double) {
            var x = Session(workout: Workout(id: "w", title: "W", blocks: [Block(title: "Main", role: "main", exercises: [Exercise(name: "Goblet squat", sets: [WorkSet(reps: 8, weight: weight)])])]), day: start.adding(i), now: start.adding(i).date)
            x.mark(x.steps[0].id, .done)
            x.timer = nil; x.endedAt = x.startedAt.addingTimeInterval(1800)
            s.importSession(x)
        }
        train(1, 16); train(10, 20); train(20, 18)
        func weigh(_ i: Int, _ kg: Double) { s.saveMeasurement(.init(name: "body weight", value: kg, unit: "kg", at: start.adding(i).date, source: "test")) }
        weigh(0, 82); weigh(29, 80)
        var w = s.wins(from: start, to: day)
        XCTAssertEqual(w.map(\.label), ["Goblet squat", "Workouts done", "Weight moved"], "nobody said they want to weigh less")
        XCTAssertEqual(w[0].from, "16 kg"); XCTAssertEqual(w[0].to, "20 kg")
        s.updateProfile { $0.goals = [.init(title: "Lose some fat, gain muscle")] }
        w = s.wins(from: start, to: day)
        XCTAssertEqual(w.first { $0.isBody }?.spoken, "Body weight, from 82 kg to 80 kg")
        s.updateProfile { $0.goals = [.init(title: "Bulk up")] }
        XCTAssertNil(s.wins(from: start, to: day).first { $0.isBody }, "the other way isn't a win for them")
        XCTAssertEqual(s.wins(from: start, to: start.adding(5)).map(\.label), ["Workouts done", "Weight moved"], "only what happened in those days")
    }
}
