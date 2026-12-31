#if os(iOS)
import SwiftUI
import XCTest
@testable import Coach

/// Owning up, saying nothing and a day off must never look the same, however small the piece.
@MainActor
final class ClothLookTests: XCTestCase {
    private func pixels(_ v: some View, _ side: CGFloat, dark: Bool) -> [UInt8] {
        let r = ImageRenderer(content: v.frame(width: side, height: side).background(Color.batting).environment(\.colorScheme, dark ? .dark : .light))
        r.scale = 2
        let i = r.cgImage!
        var px = [UInt8](repeating: 0, count: i.width * i.height * 4)
        CGContext(data: &px, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: i.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            .draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
        return px
    }
    /// How many pixels are clearly different.
    private func apart(_ a: [UInt8], _ b: [UInt8], by least: Int = 40) -> Int {
        stride(from: 0, to: a.count, by: 4).reduce(0) { n, i in n + ((0..<3).contains { abs(Int(a[i + $0]) - Int(b[i + $0])) > least } ? 1 : 0) }
    }

    func testAMissAHoleAndADayOffNeverLookAlike() {
        let states: [Sewn] = [.missed, .blank, .excused, .kept, .open]
        for dark in [false, true] {
            for side in [14.0, 30, 52, 90, 200] {
                let o = PieceOutline(CGRect(x: 0, y: 0, width: 1, height: 1), in: CGSize(width: side, height: side))
                for small in [true, false] {
                    func draw(_ s: Sewn) -> [UInt8] {
                        small ? pixels(Canvas { g, _ in g.sew(o, .teal, s, seam: 1) }, side, dark: dark) : pixels(ClothPiece(outline: o, cloth: .teal, sewn: s), side, dark: dark)
                    }
                    let plain = pixels(Canvas { g, _ in g.fill(o.inset(0.5).path, with: .color(.plainCloth)) }, side, dark: dark)
                    XCTAssertGreaterThan(apart(draw(.missed), plain), Int(side / 2), "A miss at \(side) needs its stitches, small: \(small), dark: \(dark)")
                    for (i, a) in states.enumerated() { for b in states[(i + 1)...] {
                        // Grey against a pale colour: nothing is drawn on either, so the colour alone has to do it.
                        XCTAssertGreaterThan(apart(draw(a), draw(b), by: [a, b] == [.excused, .open] ? 20 : 40), Int(side / 2), "\(a) and \(b) at \(side), small: \(small), dark: \(dark)")
                    } }
                }
            }
        }
    }

    func testRoomForMissesIsWorkedOutFromTheirWeek() {
        XCTAssertEqual(SettingsView.room(due: 21, target: 0.9), "Room for about 2 misses a week.")
        XCTAssertEqual(SettingsView.room(due: 10, target: 0.9), "Room for about 1 miss a week.")
        XCTAssertEqual(SettingsView.room(due: 10, target: 0.99), "Room for less than one miss a week.")
        XCTAssertEqual(SettingsView.room(due: 0, target: 0.9), "Room for less than one miss a week.")
    }
}
#endif
