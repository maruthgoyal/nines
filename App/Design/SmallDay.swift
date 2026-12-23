import SwiftUI

/// A day's block at thumbnail size.
struct SmallDay: View {
    let pieces: [DayPiece], day: Day
    var seam: CGFloat = 1.4
    /// Shows a day to come: training in full colour, the rest still to do.
    var ahead = false

    var body: some View {
        Canvas { g, s in
            for (p, o) in zip(pieces, DayBlock.pieces(pieces.count, key: day.key)) {
                g.sew(o.scaled(to: s), p.cloth, ahead && p.commitment.isWorkout ? .kept : Sewn(p.outcome), seam: seam)
            }
        }
        .accessibilityHidden(true)
    }
}
