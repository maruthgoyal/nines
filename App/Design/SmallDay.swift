import SwiftUI

/// A day's block at thumbnail size.
struct SmallDay: View {
    let pieces: [DayPiece], day: Day
    var seam: CGFloat = 1.4
    /// For a day to come: the promises with a workout set, in full colour. The rest are still to do.
    var ahead: Set<String> = []

    var body: some View {
        Canvas { g, s in
            for (p, o) in zip(pieces, DayBlock.pieces(pieces.count, key: day.key)) {
                g.sew(o.scaled(to: s), p.cloth, ahead.contains(p.id) ? .kept : Sewn(p.outcome), seam: seam)
            }
        }
        .accessibilityHidden(true)
    }
}
