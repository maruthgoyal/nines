@testable import Coach
import XCTest

final class SpokenTests: XCTestCase {
    private func hear(_ s: String, reps: Int? = 8, weight: Double? = 155, counted: Bool = true) -> Spoken? { Spoken.read(s, at: .set(reps: reps, weight: weight, counted: counted)) }

    func testFinishingASet() {
        for s in ["Done", "done.", "OK, done", "I'm done", "Got it", "Finished"] { XCTAssertEqual(hear(s), .done(reps: nil, weight: nil), s) }
        for s in ["8", "eight", "Eight reps", "just 8", "got eight", "Done, eight reps", "I did 8 reps"] { XCTAssertEqual(hear(s), .done(reps: 8, weight: nil), s) }
        XCTAssertEqual(hear("6 reps"), .done(reps: 6, weight: nil))
        for s in ["8 at 155", "eight at one fifty five", "8 reps at one hundred and fifty five", "155 for 8", "eight reps with one hundred fifty five pounds"] { XCTAssertEqual(hear(s), .done(reps: 8, weight: 155), s) }
        XCTAssertEqual(hear("5 at sixty two and a half", reps: 5, weight: 60), .done(reps: 5, weight: 62.5))
        XCTAssertEqual(hear("5 at sixty two point five", reps: 5, weight: 60), .done(reps: 5, weight: 62.5))
        XCTAssertEqual(hear("Done at 160 pounds"), .done(reps: nil, weight: 160))
    }

    func testMissedNeedsTheWord() {
        for s in ["Missed", "I missed it", "missed that one"] { XCTAssertEqual(hear(s), .missed, s) }
        for s in ["", "...", "no", "nope", "couldn't", "that was hard", "missed the last 2"] { XCTAssertNil(hear(s), s) }
    }

    func testAsksWhenTwoNumbersSoundAlike() {
        XCTAssertEqual(hear("18"), .unsure(8, 18, weight: nil)); XCTAssertEqual(hear("eighty reps"), .unsure(8, 80, weight: nil))
        XCTAssertEqual(hear("16", reps: 6), .unsure(6, 16, weight: nil)); XCTAssertEqual(hear("30", reps: 12), .unsure(13, 30, weight: nil))
        XCTAssertEqual(hear("18 at 155"), .unsure(8, 18, weight: 155))
        XCTAssertEqual(hear("25 reps"), .unsure(8, 25, weight: nil), "far from the plan")
        XCTAssertEqual(hear("18", reps: 18), .done(reps: 18, weight: nil)); XCTAssertEqual(hear("15", reps: 15), .done(reps: 15, weight: nil))
        XCTAssertEqual(hear("0 reps"), .unsure(0, 8, weight: nil))
        XCTAssertEqual(Spoken.read("Eight", at: .choosing(8, 18)), .done(reps: 8, weight: nil)); XCTAssertEqual(Spoken.read("18 reps", at: .choosing(8, 18)), .done(reps: 18, weight: nil))
        XCTAssertNil(Spoken.read("8 or 18", at: .choosing(8, 18))); XCTAssertNil(Spoken.read("yes", at: .choosing(8, 18))); XCTAssertNil(Spoken.read("9", at: .choosing(8, 18)))
    }

    func testAsManyAsTheyCan() {
        XCTAssertEqual(hear("23 reps", reps: nil, weight: nil), .done(reps: 23, weight: nil))
        XCTAssertNil(hear("8 at 40", weight: nil), "no weight to change")
        XCTAssertEqual(hear("done", reps: nil, weight: nil, counted: false), .done(reps: nil, weight: nil))
        XCTAssertNil(hear("8 reps", reps: nil, weight: nil, counted: false))
    }

    func testTalkInTheGymIsLeftAlone() {
        for s in ["I'm not done yet", "don't say done", "almost done", "are you using the 45s", "I have 2 more", "spot me on this one", "how many sets have you got left on that bench over there", "at 5 we should eat", "one more", "155 pounds", "that is two forty five"] { XCTAssertNil(hear(s), s) }
    }

    func testRestAndHolds() {
        for s in ["skip", "Skip rest", "I'm ready", "Next", "let's go"] { XCTAssertEqual(Spoken.read(s, at: .rest), .skipRest, s) }
        for s in ["more time", "Add thirty seconds", "add 30", "more rest"] { XCTAssertEqual(Spoken.read(s, at: .rest), .moreRest, s) }
        for s in ["done", "8 reps", "missed"] { XCTAssertNil(Spoken.read(s, at: .rest), s) }
        XCTAssertEqual(Spoken.read("start", at: .hold), .start); XCTAssertNil(Spoken.read("done", at: .hold)); XCTAssertEqual(Spoken.read("missed", at: .hold), .missed)
        XCTAssertEqual(Spoken.read("done", at: .holding), .done(reps: nil, weight: nil)); XCTAssertNil(Spoken.read("start", at: .holding))
    }

    func testStopAndUndoWorkAnywhere() {
        for m in [Spoken.Moment.set(reps: 8, weight: nil), .rest, .hold, .holding, .choosing(8, 18)] {
            XCTAssertEqual(Spoken.read("stop", at: m), .stop); XCTAssertEqual(Spoken.read("stop listening", at: m), .stop)
            XCTAssertEqual(Spoken.read("undo that", at: m), .undo); XCTAssertEqual(Spoken.read("say that again", at: m), .again)
        }
        XCTAssertNil(Spoken.read("don't stop", at: .rest))
    }
}
