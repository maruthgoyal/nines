import XCTest
@testable import Coach

final class QuiltTests: XCTestCase {
    private let day = Day("2026-03-10")!

    // MARK: Day blocks

    func testBlocksCoverTheWholeDayWithNoGapsOrOverlaps() {
        for n in 1...60 {
            for key in ["2026-01-01", "2026-06-17", "2027-12-31"] {
                let p = DayBlock.pieces(n, key: key)
                XCTAssertEqual(p.count, n)
                XCTAssertEqual(p.reduce(0) { $0 + $1.area }, 1, accuracy: 1e-9, "\(n) pieces on \(key)")
                for x in p {
                    XCTAssertGreaterThan(x.area, 0.2 / Double(n))
                    XCTAssertTrue(CGRect(x: -1e-9, y: -1e-9, width: 1 + 2e-9, height: 1 + 2e-9).contains(x.bounds), "\(n) pieces on \(key) stay inside")
                }
                // Every point belongs to exactly one piece.
                var r = SeededRandom("points\(n)")
                for _ in 0..<60 {
                    let q = CGPoint(x: r.next(), y: r.next())
                    XCTAssertEqual(p.count { inside(q, $0) }, 1, "\(n) pieces on \(key) at \(q)")
                }
            }
        }
        XCTAssertTrue(DayBlock.pieces(0, key: "x").isEmpty)
    }

    func testABlockLooksTheSameEveryTimeAndDaysDiffer() {
        XCTAssertEqual(DayBlock.pieces(6, key: "2026-03-10"), DayBlock.pieces(6, key: "2026-03-10"))
        XCTAssertNotEqual(DayBlock.pieces(6, key: "2026-03-10"), DayBlock.pieces(6, key: "2026-03-11"))
        // Pinned, so a change to the generator can't quietly redraw every day already sewn.
        var r = SeededRandom("2026-03-10")
        XCTAssertEqual([r.next(), r.next()].map { ($0 * 1e6).rounded() }, Self.pinned)
    }
    private static let pinned: [Double] = [800511, 950580]

    func testTheFirstPieceIsTheBiggest() {
        for n in 1...8 {
            let a = DayBlock.pieces(n, key: day.key).map(\.area)
            XCTAssertGreaterThan(a[0] + 0.03, a.max()!)
        }
    }

    func testInsetKeepsTheSeamEven() {
        let square = PieceOutline(points: [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 50), CGPoint(x: 0, y: 50)])
        XCTAssertEqual(square.inset(10).bounds, CGRect(x: 10, y: 10, width: 80, height: 30))
        for n in 1...12 { for p in DayBlock.pieces(n, key: day.key) {
            let big = p.scaled(to: CGSize(width: 402, height: 430)), small = big.inset(7.5)
            XCTAssertLessThan(small.area, big.area)
            for q in small.points { XCTAssertTrue(inside(q, big)) }
        } }
    }

    func testWordsStartAtThePiecesLeftSideEveryDay() {
        for d in 0..<365 { for n in 1...9 { for o in DayBlock.pieces(n, key: day.adding(d).key) {
            let s = o.scaled(to: CGSize(width: 402, height: 430)), b = s.bounds, p = s.moved(x: -b.minX, y: -b.minY), h = b.height
            // As far as the words reach from the bottom, and from the top on a half-sewn piece.
            for band in [max(0, h - 164)...h - 14, 14...max(15, min(h - 14, 164))] {
                XCTAssertLessThan(p.insets(wordsAt: band).leading, 17 + b.width * 0.2, "\(n) pieces on \(day.adding(d).key)")
            }
        } } }
    }

    func testTheCrossStaysOnItsPiece() {
        for d in 0..<365 { for n in 1...9 { for o in DayBlock.pieces(n, key: day.adding(d).key) {
            let s = o.scaled(to: CGSize(width: 402, height: 430)), p = s.moved(x: -s.bounds.minX, y: -s.bounds.minY)
            let k = p.knot(min(p.bounds.width, p.bounds.height)).insetBy(dx: -5, dy: -5)
            for q in [CGPoint(x: k.minX, y: k.minY), CGPoint(x: k.maxX, y: k.minY), CGPoint(x: k.minX, y: k.maxY), CGPoint(x: k.maxX, y: k.maxY)] {
                XCTAssertTrue(inside(q, p), "\(n) pieces on \(day.adding(d).key)")
            }
        } } }
    }

    private func inside(_ q: CGPoint, _ p: PieceOutline) -> Bool {
        var c = false, j = p.points.count - 1
        for i in p.points.indices {
            let a = p.points[i], b = p.points[j]
            if (a.y > q.y) != (b.y > q.y), q.x < (b.x - a.x) * (q.y - a.y) / (b.y - a.y) + a.x { c.toggle() }
            j = i
        }
        return c
    }

    // MARK: Log cabins

    func testCabinFillsItsSquare() {
        for n in 0...30 {
            let f = LogCabin.frames(n), all = [f.centre] + f.strips
            XCTAssertEqual(all.reduce(0) { $0 + $1.width * $1.height }, 1, accuracy: 1e-9)
            for (i, a) in all.enumerated() { for b in all.dropFirst(i + 1) {
                let o = a.intersection(b)
                XCTAssertTrue(o.isNull || o.width * o.height < 1e-9)
            } }
        }
    }

    private func workout(main: Int = 2, sets: Int = 2, warm: Int = 2, cool: Int = 1) -> Workout {
        func ex(_ n: String, _ s: Int) -> Exercise { Exercise(id: n, name: n, sets: (0..<s).map { _ in WorkSet(reps: 5) }) }
        return Workout(id: "w", title: "W", blocks: [
            Block(id: "a", title: "Warm-up", role: "warm-up", exercises: (0..<warm).map { ex("warm\($0)", 1) }),
            Block(id: "b", title: "Main", role: "main", exercises: (0..<main).map { ex("main\($0)", sets) }),
            Block(id: "c", title: "Cool-down", role: "cooldown", exercises: (0..<cool).map { ex("cool\($0)", 1) }),
        ].filter { !$0.exercises.isEmpty })
    }

    func testCabinFollowsTheWorkout() {
        var s = Session(workout: workout())
        XCTAssertEqual(s.cabin.centre.map(\.cloth), [.crimson, .crimson])
        XCTAssertEqual(s.cabin.strips.map { $0.map(\.cloth) }, [[.teal], [.teal], [.mustard], [.mustard], [.plum]])
        XCTAssertEqual(s.cabin.centre.map(\.state), [.now, .pending])
        s.mark(s.current!.id, .done); s.mark(s.current!.id, .missed); s.mark(s.current!.id, .done)
        XCTAssertEqual(s.cabin.centre.map(\.state), [.done, .missed])
        XCTAssertEqual(s.cabin.strips.map { $0[0].state }, [.done, .now, .pending, .pending, .pending])
        XCTAssertEqual(s.cabin.pieces.count, 7)
    }

    func testCabinWithoutAWarmupOrWithTooManySets() {
        let bare = Session(workout: workout(warm: 0, cool: 0)).cabin
        XCTAssertEqual(bare.centre.map(\.cloth), [.teal])
        XCTAssertEqual(bare.strips.count, 3)
        let long = Session(workout: workout(main: 5, sets: 10)).cabin
        XCTAssertEqual(long.strips.count, 6)
        XCTAssertEqual(long.strips[0].count, 10)
        XCTAssertEqual(Session(workout: workout(main: 7, sets: 1)).cabin.strips[6][0].cloth, .teal, "cloths start over after six")
    }

    func testCabinSurvivesTheTripToTheLockScreen() throws {
        var s = Session(workout: workout()); s.mark(s.current!.id, .done)
        let c = s.cabin, back = try JSONDecoder().decode([LogCabin].self, from: JSONEncoder().encode([c]))[0]
        XCTAssertEqual(back.pieces.map(\.patch.cloth), c.pieces.map(\.patch.cloth))
        XCTAssertEqual(back.pieces.map(\.patch.state), c.pieces.map(\.patch.state))
        XCTAssertEqual(back.pieces.map(\.frame), c.pieces.map(\.frame))
        XCTAssertEqual(back, LogCabin(code: c.code))
    }

    // MARK: Cloths

    private func promise(_ id: String, _ cloth: Cloth? = nil, active: Bool = true) -> Commitment {
        var c = Commitment(id: id, title: id, kind: "habit", phases: [.init(from: day.adding(-30), schedule: .everyDays(1, from: day.adding(-30)))], cloth: cloth)
        if !active { c.setSchedule(nil, from: day.adding(-1)) }
        return c
    }

    func testTheAppPicksTheLeastUsedCloth() {
        var c = (0..<10).map { promise("p\($0)") }
        c.fillCloths(today: day)
        XCTAssertEqual(c.map(\.cloth), Cloth.allCases + [.teal, .crimson])
        XCTAssertEqual(Cloth.leastUsed(in: [.teal, .teal, .crimson, .plum, .navy, .sky, .pink, .mustard, .lilac]), .crimson)
        XCTAssertEqual(Cloth.leastUsed(in: [.crimson]), .teal)
        var d = [promise("old", .teal, active: false), promise("new")]
        d.fillCloths(today: day)
        XCTAssertEqual(d[1].cloth, .teal, "a retired promise frees its cloth")
    }

    func testAtEightATakenClothIsSwapped() {
        var c = (0..<8).map { promise("p\($0)") }
        c.fillCloths(today: day)
        c.choose(.navy, for: "p0", today: day)
        XCTAssertEqual(c.map(\.cloth), [.navy, .crimson, .plum, .teal, .sky, .pink, .mustard, .lilac])
    }

    func testAtNineNobodyElseChanges() {
        var c = (0..<9).map { promise("p\($0)") }
        c.fillCloths(today: day)
        c.choose(.navy, for: "p0", today: day)
        XCTAssertEqual(c.map(\.cloth), [.navy, .crimson, .plum, .navy, .sky, .pink, .mustard, .lilac, .teal])
    }

    func testPlansSavedBeforeClothsStillLoad() throws {
        let old = #"{"id":"a","title":"Walk","kind":"habit","phases":[]}"#
        XCTAssertNil(try JSONDecoder().decode(Commitment.self, from: Data(old.utf8)).cloth)
    }

    @MainActor
    func testADaysOrderHoldsWhenThePlanIsReordered() throws {
        let store = Store(records: try RecordStore(name: nil))
        let today = Day.today
        func p(_ id: String, kind: String = "habit") -> Commitment { Commitment(id: id, title: id, kind: kind, phases: [.init(from: today, schedule: .everyDays(1, from: today))]) }
        store.changePlan(reason: "a") { $0.commitments = [p("walk"), p("sleep"), p("train", kind: "workout")] }
        XCTAssertEqual(store.pieces(on: today).map(\.id), ["train", "walk", "sleep"])
        store.changePlan(reason: "b") { $0.commitments = [p("water"), p("sleep"), p("walk"), p("train", kind: "workout")] }
        XCTAssertEqual(store.pieces(on: today).map(\.id), ["train", "walk", "sleep", "water"])
        XCTAssertEqual(store.commitments.first { $0.id == "walk" }?.cloth, store.commitment("walk")?.cloth)
    }

    @MainActor
    func testChoosingAClothIsNotAPlanChange() throws {
        let store = Store(records: try RecordStore(name: nil))
        store.changePlan(reason: "a") { $0.commitments = [self.promise("a"), self.promise("b")] }
        let versions = store.planVersions.count
        store.chooseCloth(.crimson, for: "a")
        XCTAssertEqual(store.commitments.map(\.cloth), [.crimson, .teal])
        XCTAssertEqual(store.planVersions.count, versions)
    }
}
