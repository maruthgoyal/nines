@testable import Coach
import XCTest

final class AloudTests: XCTestCase {
    private func check(_ pairs: [(String, String)], line: UInt = #line) { for (a, b) in pairs { XCTAssertEqual(Aloud.words(a), b, a, line: line) } }

    func testNumbers() {
        check([("3", "three."), ("Set 2. 8 reps at 155.", "Set two. eight reps at one fifty-five."), ("10 reps at 62.5.", "ten reps at sixty-two point five."),
               ("Load 45, 10 and 1.25 on each side.", "Load forty-five, ten and one point two five on each side."), ("20 at 100", "twenty at one hundred."),
               ("At 105, 102.5 and 0.5", "At one oh five, one oh two point five and zero point five."), ("1,200 kcal", "one thousand two hundred calories."),
               ("Rest 1 minute 30.", "Rest one minute thirty."), ("Your 3rd set", "Your third set."), ("Was that 8 or 18?", "Was that eight or eighteen?")])
    }
    func testRangesTimesAndFractions() {
        check([("8-10 reps", "eight to ten reps."), ("8–10 reps", "eight to ten reps."), ("2.5 - 5 kg", "two point five to five kilos."), ("3x10", "three by ten."), ("3 × 10", "three by ten."), ("Go 3x a week", "Go three times a week."),
               ("Eat at 6:30 PM.", "Eat at six thirty P M."), ("At 6:05", "At six oh five."), ("At 7:00", "At seven o'clock."), ("At 7:00 am, 1 egg", "At seven A M, one egg."), ("By 6pm", "By six P M."),
               ("Add 1/2 cup", "Add a half cup."), ("2½ cups", "two and a half cups."), ("1 1/2 cups", "one and a half cups."), ("RPE 8/10", "R P E eight out of ten.")])
    }
    func testUnitsAndGymWords() {
        check([("12 reps at 22.5 kg, RPE 8.", "twelve reps at twenty-two point five kilos, R P E eight."), ("110 lb", "one ten pounds."), ("1 lb", "one pound."), ("50lbs", "fifty pounds."),
               ("Lift 10 lb. Then rest.", "Lift ten pounds. Then rest."), ("Walk 400 m", "Walk four hundred meters."), ("Hold 30s", "Hold thirty seconds."), ("Cook at 425°F for 25 min.", "Cook at four twenty-five degrees for twenty-five minutes."),
               ("RPE8", "R P E eight."), ("Then Pallof press.", "Then Pal-off press."), ("2 RDLs", "two R D L's."), ("1-arm row", "one-arm row."), ("2 tbsp of gochujang", "two tablespoons of go-choo-jahng.")])
    }
    func testMarks() {
        check([("Squat (heavy)", "Squat, heavy."), ("Salt & jalapeño", "Salt and jalapeno."), ("Press: slow", "Press, slow."), ("Say “done”", "Say done."), ("Say \"done\" now.", "Say done now."), ("Ready?", "Ready?"), ("Back squat, set 2: 8 reps at 155, with two 45-pound plates and a 25 on each side.", "Back squat, set two, eight reps at one fifty-five, with two forty-five-pound plates and a twenty-five on each side."), ("Incline / flat", "Incline flat."), ("", "")])
    }

    /// No digit is ever left for the voice to trip over, in anything hands-free says.
    func testNothingIsLeftInDigits() {
        for s in ["Rest 90 seconds. Next, Bulgarian split squat. Load 2 plates of 20 and 1.25 on each side. 45 pound bar.", "12.5-15 kg, 3x8-10, 2:15, 24/7, 5/3/1, 10th, 99999999999999999999, 1.2.3, ٣"] {
            XCTAssertNil(Aloud.words(s).rangeOfCharacter(from: CharacterSet(charactersIn: "0123456789")), Aloud.words(s))
        }
    }
}
