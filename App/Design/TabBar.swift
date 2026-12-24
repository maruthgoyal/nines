import SwiftUI

/// Four places, in a capsule that floats over all of them.
struct TabBar: View {
    @Binding var tab: Screen
    /// Pointed out in the practice run.
    var lit: Screen?
    @Environment(\.colorScheme) private var scheme

    static let tabs: [(screen: Screen, name: String, symbol: String)] = [
        (.today, "Today", "square.split.2x1"), (.progress, "Quilt", "square.grid.3x3"), (.plan, "Plan", "line.3.horizontal"), (.coach, "Coach", "bubble.left"),
    ]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Self.tabs, id: \.screen) { t in
                let on = tab == t.screen
                Button { tab = t.screen } label: {
                    VStack(spacing: 3) {
                        Image(systemName: t.symbol).font(.icon(18, .semibold)).frame(height: 21)
                        Text(t.name).font(.system(size: 11, weight: on ? .bold : .semibold))
                    }
                    .foregroundStyle(on ? .ink : .inkSoft).frame(maxWidth: .infinity, minHeight: 52)
                    .background(on ? Color.chosen : .clear, in: .capsule).overlay { if lit == t.screen { Capsule().inset(by: 1.5).stroke(Color.ink, lineWidth: 3) } }.contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("tab-\(t.screen.rawValue)")
                .accessibilityShowsLargeContentViewer { Label(t.name, systemImage: t.symbol) }
            }
        }
        .padding(4).background(Color.surface, in: .capsule).overlay { if scheme == .dark { Capsule().stroke(Color.hairline, lineWidth: Stroke.fine) } }.shadow(color: .black.opacity(0.13), radius: 12, y: 5)
        .padding(.horizontal, Space.page).accessibilityElement(children: .contain).accessibilityAddTraits(.isTabBar)
    }
}
