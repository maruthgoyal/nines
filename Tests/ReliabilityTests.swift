import XCTest
@testable import Coach

final class ReliabilityTests: XCTestCase {
    let mon = Day("2026-03-02")!   // a Monday

    private func promise(_ s: Schedule, from: Day? = nil, id: String = "p") -> Commitment {
        Commitment(id: id, title: "P", kind: "habit", phases: [.init(from: from ?? mon, schedule: s)])
    }
    private func log(_ d: Day, _ s: LogEntry.Status, fraction: Double? = nil, id: String = "p") -> LogEntry {
        LogEntry(commitmentID: id, day: d, status: s, fraction: fraction, source: "you")
    }
    private let daily = Schedule.weekdays(Set(1...7))

    func testRateCountsOnlyWhatWasDue() {
        let e = ReliabilityEngine(commitments: [promise(.weekdays([1, 3, 5]))], entries: [log(mon, .kept), log(mon.adding(2), .missed)], today: mon.adding(4))
        let r = e.reliability()
        XCTAssertEqual(r.due, 2)   // Friday is still open
        XCTAssertEqual(r.rate, 0.5)
    }

    func testHonestMissCostsTheSameAsSilenceButEarnsHonesty() {
        let c = promise(daily), today = mon.adding(3)
        let silent = ReliabilityEngine(commitments: [c], entries: [log(mon, .kept), log(mon.adding(1), .kept)], today: today).reliability()
        let honest = ReliabilityEngine(commitments: [c], entries: [log(mon, .kept), log(mon.adding(1), .kept), log(mon.adding(2), .missed)], today: today).reliability()
        XCTAssertEqual(silent.rate, honest.rate)
        XCTAssertEqual(honest.honesty, 1)
        XCTAssertEqual(silent.honesty!, 2.0 / 3, accuracy: 1e-9)
    }

    func testExcusedDoesNotCountEitherWay() {
        let r = ReliabilityEngine(commitments: [promise(daily)], entries: [log(mon, .kept), log(mon.adding(1), .excused)], today: mon.adding(2)).reliability()
        XCTAssertEqual(r.due, 1)
        XCTAssertEqual(r.rate, 1)
        XCTAssertEqual(r.excused, 1)
    }

    func testPartialCredit() {
        let r = ReliabilityEngine(commitments: [promise(daily)], entries: [log(mon, .partial, fraction: 0.6)], today: mon.adding(1)).reliability()
        XCTAssertEqual(r.rate!, 0.6, accuracy: 1e-9)
    }

    func testNinesNeedEvidence() {
        func run(_ kept: Int, _ missed: Int) -> Double {
            Reliability((0..<kept).map { Occurrence(commitmentID: "a", day: mon.adding($0), outcome: .kept(1)) } + (0..<missed).map { Occurrence(commitmentID: "b", day: mon.adding($0), outcome: .honestMiss) }).nines
        }
        XCTAssertEqual(run(9, 1), 1, accuracy: 1e-9)
        XCTAssertEqual(run(99, 1), 2, accuracy: 1e-9)
        XCTAssertEqual(run(1, 0), 0.301, accuracy: 0.001)   // one for one is not infinite nines
        XCTAssertEqual(run(9, 0), 1, accuracy: 1e-9)
        XCTAssertEqual(run(0, 0), 0)
    }

    func testBudgetAndRecovery() {
        let r = Reliability((0..<20).map { Occurrence(commitmentID: "a", day: mon.adding($0), outcome: $0 < 16 ? .kept(1) : .honestMiss) })
        XCTAssertEqual(r.budgetLeft(target: 0.9), -2, accuracy: 1e-9)
        XCTAssertEqual(r.keepsNeeded(for: 0.9), 20)   // 36 of 40
        XCTAssertEqual(r.keepsNeeded(for: 0.8), 0)
    }

    func testFlexibleWeekIsOnlyMissedOnceItCannotFit() {
        let c = promise(.timesPerWeek(3))
        // Saturday with one done: Saturday and Sunday can still make three.
        var e = ReliabilityEngine(commitments: [c], entries: [log(mon, .kept)], today: mon.adding(5))
        XCTAssertEqual(e.reliability().due, 1)
        XCTAssertEqual(e.reliability().rate, 1)
        // Sunday: only one more fits, so exactly one is lost.
        e.today = mon.adding(6)
        XCTAssertEqual(e.reliability().due, 2)
        XCTAssertEqual(e.reliability().rate, 0.5)
        // Week over.
        e.today = mon.adding(7)
        XCTAssertEqual(Reliability(e.occurrences(of: c, in: mon...mon.adding(6))).due, 3)
    }

    func testFlexibleWeekNeverExceedsItsQuota() {
        let c = promise(.timesPerWeek(2))
        let e = ReliabilityEngine(commitments: [c], entries: (0..<5).map { log(mon.adding($0), .kept) }, today: mon.adding(7))
        let r = Reliability(e.occurrences(of: c, in: mon...mon.adding(6)))
        XCTAssertEqual(r.due, 2)
        XCTAssertEqual(r.rate, 1)
    }

    /// Whatever the pattern, saying so is never worse than staying quiet.
    func testOwningItNeverLowersReliability() {
        for schedule in [daily, .timesPerWeek(3), .weekdays([2, 4]), .everyDays(2, from: mon)] {
            let c = promise(schedule)
            for mask in 0..<128 {
                for today in [mon.adding(3), mon.adding(6), mon.adding(9)] {
                    let kept = (0..<7).filter { mask >> $0 & 1 == 1 && mon.adding($0) <= today }.map { log(mon.adding($0), .kept) }
                    let blank = (0..<7).filter { mask >> $0 & 1 == 0 && mon.adding($0) < today }.map { log(mon.adding($0), .missed) }
                    let quiet = ReliabilityEngine(commitments: [c], entries: kept, today: today).reliability()
                    let owned = ReliabilityEngine(commitments: [c], entries: kept + blank, today: today).reliability()
                    XCTAssertGreaterThanOrEqual(owned.rate ?? 1, quiet.rate ?? 1, "\(schedule) mask \(mask) today \(today)")
                }
            }
        }
    }

    func testChangingAScheduleLeavesThePastAlone() {
        var c = promise(daily)
        c.setSchedule(.weekdays([1]), from: mon.adding(7))
        let e = ReliabilityEngine(commitments: [c], entries: [], today: mon.adding(14))
        XCTAssertEqual(e.occurrences(of: c, in: mon...mon.adding(6)).count, 7)
        XCTAssertEqual(e.occurrences(of: c, in: mon.adding(7)...mon.adding(13)).count, 1)
        c.setSchedule(nil, from: mon.adding(8))
        XCTAssertFalse(c.isActive(on: mon.adding(8)))
        XCTAssertTrue(c.isActive(on: mon.adding(7)))
    }

    func testNothingIsDueBeforeThePromiseWasMade() {
        let e = ReliabilityEngine(commitments: [promise(daily, from: mon.adding(5))], entries: [], today: mon.adding(7))
        XCTAssertEqual(e.reliability().due, 2)
    }

    func testBounceBack() {
        let e = ReliabilityEngine(commitments: [promise(daily)], entries: [log(mon, .missed), log(mon.adding(1), .kept), log(mon.adding(2), .missed), log(mon.adding(3), .missed), log(mon.adding(4), .kept)], today: mon.adding(5))
        let b = e.bounceBack()
        XCTAssertEqual(b.misses, 3)
        XCTAssertEqual(b.bounced, 2)
    }

    func testPercentNeverRoundsAMissAway() {
        XCTAssertEqual(Fmt.percent(0.996), "99.6%")
        XCTAssertEqual(Fmt.percent(0.9999), "99.9%")
        XCTAssertEqual(Fmt.percent(1), "100%")
    }

    func testDayRollsOverAtThree() {
        var c = DateComponents(year: 2026, month: 3, day: 3, hour: 2, minute: 30)
        XCTAssertEqual(Day(containing: Day.calendar.date(from: c)!), mon)
        c.hour = 3; c.minute = 0
        XCTAssertEqual(Day(containing: Day.calendar.date(from: c)!), mon.adding(1))
        XCTAssertEqual(mon.weekday, 1)
        XCTAssertEqual(mon.adding(6).weekStart, mon)
    }

    func testTheDayFollowsThePhoneToANewTimeZone() {
        XCTAssertEqual(Day.calendar.timeZone, .autoupdatingCurrent)
        let was = Day.calendar
        defer { Day.calendar = was }
        let moment = ISO8601DateFormatter().date(from: "2026-03-02T09:00:00Z")!
        Day.calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!      // 6pm
        XCTAssertEqual(Day(containing: moment).key, "2026-03-02")
        Day.calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!      // 1am, so still last night
        XCTAssertEqual(Day(containing: moment).key, "2026-03-01")
    }

    func testDaysAreStillADayApartWhenTheClocksChange() {
        let was = Day.calendar
        defer { Day.calendar = was }
        Day.calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        for d in ["2026-03-07", "2026-10-31"] {
            let a = Day(d)!
            XCTAssertEqual((0..<4).map { a.days(until: a.adding($0)) }, [0, 1, 2, 3])
            XCTAssertEqual(Set((0..<4).map { a.adding($0).key }).count, 4)
        }
    }

    #if os(iOS)
    func testCalendarTimesAreTheClockOnTheWall() {
        let d = ISO8601DateFormatter().date(from: "2026-12-24T17:05:00Z")!
        XCTAssertEqual(CalendarService.local(d, false, zone: TimeZone(identifier: "America/Los_Angeles")!), "2026-12-24T09:05")
        XCTAssertEqual(CalendarService.local(d, false, zone: TimeZone(identifier: "Asia/Tokyo")!), "2026-12-25T02:05")
        XCTAssertEqual(CalendarService.local(d, true, zone: TimeZone(identifier: "America/Los_Angeles")!), "2026-12-24")
    }
    #endif

    func testThePatternSaysOnlyWhatTheNumbersSay() {
        let all = SlipPattern(commitmentID: "p", title: "Hit your protein", weekday: 6, misses: 4, total: 4)
        XCTAssertEqual(all.headline, "Saturdays are the weak spot")
        XCTAssertEqual(all.detail, "All 4 misses on Hit your protein were Saturdays. Want a Saturday default?")
        func said(_ misses: Int, _ total: Int) -> String { SlipPattern(commitmentID: "p", title: "Walk", weekday: 1, misses: misses, total: total).detail }
        XCTAssertEqual(said(3, 5), "3 of 5 misses on Walk were Mondays. Want a Monday default?")
        XCTAssertEqual(said(2, 2), "Both misses on Walk were Mondays. Want a Monday default?")
        XCTAssertEqual(said(1, 1), "The one miss on Walk was a Monday. Want a Monday default?")
        // A promise that's only ever due on Saturdays can't be weaker on Saturdays.
        let only = promise(.weekdays([6]))
        let missed = (0..<28).map { mon.adding($0) }.filter { $0.weekday == 6 }.map { log($0, .missed) }
        XCTAssertNil(SlipPattern.find(ReliabilityEngine(commitments: [only], entries: missed, today: mon.adding(27))))
    }

    func testAPatternNeedsMostSlipsOnOneWeekday() {
        let today = mon.adding(28)
        func find(_ missed: Set<Int>) -> SlipPattern? {
            SlipPattern.find(ReliabilityEngine(commitments: [promise(daily)], entries: (0..<28).map { log(mon.adding($0), missed.contains($0) ? .missed : .kept) }, today: today))
        }
        XCTAssertNil(find([]))
        XCTAssertNil(find([5]), "one slip isn't a pattern")
        XCTAssertEqual(find([5, 12, 19])?.weekday, 6)
        XCTAssertEqual(find([5, 12, 19, 1])?.misses, 3)
        XCTAssertEqual(find([5, 12, 19, 1])?.total, 4)
        XCTAssertNil(find([0, 1, 2, 7, 9, 11]), "spread out isn't a pattern")
    }
}
