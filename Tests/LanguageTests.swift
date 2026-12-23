import XCTest
@testable import Coach

/// Maruth asked for no swearing anywhere in the app, so this reads every source file.
final class LanguageTests: XCTestCase {
    static let swearing = #"(?i)f+u+c+k|fck|\bf\*+|\bsh[i1*]t|bullshit|\bda(m|r)n|\bhell\b|\bcrap|\b(bad|dumb|kick|smart|lazy|half)?-?ass(es|ed)?\b|\barse|bitch|bastard|\bpiss|\bbloody\b|\bbollocks|\bwtf\b|\bomfg\b|\blmf?ao\b|\baf\b|\bsuck(s|ed)?\b|\bscrew(ed)? (up|it|you)|\bdick|\bheck\b|\bfreaking\b|\bfrick|\beffing\b|\bgod ?dam"#

    func testNothingInTheAppSwears() throws {
        var root = URL(fileURLWithPath: #filePath)
        while root.path != "/", !FileManager.default.fileExists(atPath: root.appending(path: "project.yml").path) { root.deleteLastPathComponent() }
        let bad = try Regex(Self.swearing)
        var read = 0
        for folder in ["App", "Shared", "Widgets", "Config"] {
            let files = FileManager.default.enumerator(at: root.appending(path: folder), includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
            for f in files where ["swift", "plist", "strings", "xcstrings", "json", "xcconfig"].contains(f.pathExtension) {
                read += 1
                for (n, line) in try String(contentsOf: f, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false).enumerated() where line.contains(bad) {
                    // The scripted coach has to recognise what people type. It never says it back.
                    if f.lastPathComponent == "DemoModel.swift", line.contains("// only what they might type") { continue }
                    XCTFail("\(f.lastPathComponent):\(n + 1) \(line.trimmingCharacters(in: .whitespaces))")
                }
            }
        }
        XCTAssertGreaterThan(read, 40, "The scan didn't find the app's files")
    }

    func testTheScanCatchesWhatItShould() throws {
        let bad = try Regex(Self.swearing)
        for s in ["I fucked up", "f*** that", "sh*t", "damn good", "what the hell", "badass", "kick-ass set", "this sucks", "wtf"] { XCTAssertTrue(s.contains(bad), s) }
        for s in ["pushIt()", "class Assertion", "hello shell", "Pass the glass", "assisted pull-up", "suction", "Hit your protein"] { XCTAssertFalse(s.contains(bad), s) }
    }

    func testTheCoachIsToldNeverToSwear() {
        XCTAssertTrue(Prompt.system.contains("Never swear."))
        XCTAssertFalse(Prompt.system.contains("Swear only"))
    }
}
