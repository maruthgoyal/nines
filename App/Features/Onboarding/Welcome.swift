import SwiftUI

struct WelcomeView: View {
    @State private var path: [Step] = []
    enum Step { case idea, signIn }

    var body: some View {
        NavigationStack(path: $path) {
            Hero { path.append(.idea) }
                .navigationDestination(for: Step.self) { s in
                    Group {
                        switch s {
                        case .idea: Idea { path.append(.signIn) }
                        case .signIn: SignInView()
                        }
                    }
                    .toolbarVisibility(.hidden, for: .navigationBar)
                }
        }
        .tint(.ink)
    }
}

/// A finished quilt, sewn in front of you.
private struct Hero: View {
    var next: () -> Void
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        Group {
            if type.isAccessibilitySize {
                // Too much to fit at once: the words scroll and the button stays put.
                ScrollView { VStack(spacing: 0) { SampleQuilt().frame(height: 160); words } }
                    .fades().safeAreaInset(edge: .bottom, spacing: 0) { start.padding(.horizontal, Space.page).padding(.vertical, Space.s).pinned() }
            } else {
                VStack(spacing: 0) {
                    SampleQuilt().frame(minHeight: 120, maxHeight: .infinity)
                    words
                    start.padding(.horizontal, Space.page).padding(.top, Space.l + Space.m).padding(.bottom, Space.l)
                }
            }
        }
        .ignoresSafeArea(edges: .top).onCanvas().environment(\.colorScheme, .dark).statusBarHidden()
        .toolbarVisibility(.hidden, for: .navigationBar)
    }

    private var start: some View { Button("Meet your coach", action: next).buttonStyle(.cloth(.mustard)) }

    private var words: some View {
            VStack(alignment: .leading, spacing: Space.m) {
                Text("Every day you show up gets sewn in.").display(36).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Text("You pick the goal. I'll handle the plan. We only count what's in your control.").foregroundStyle(.inkSoft).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Space.page).padding(.top, Space.xxl)
    }
}

/// Days, workouts and a couple of misses. Nobody's data, just the idea.
struct SampleQuilt: View {
    @State private var sewn = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let kinds = [6, 0, 7, 4, 1, -1, 5, 2, 6, 3, 6, 2]

    var body: some View {
        GeometryReader { g in
            let side = g.size.width / 3, rows = max(1, Int((g.size.height / side).rounded(.up)))
            ZStack(alignment: .topLeading) {
                Color.batting
                ForEach(0..<rows * 3, id: \.self) { i in
                    block(i, side).frame(width: side, height: side)
                        .opacity(i < sewn ? 1 : 0).scaleEffect(i < sewn ? 1 : 1.06).rotationEffect(.degrees(i < sewn ? 0 : -2)).offset(y: i < sewn ? 0 : -14)
                        .offset(x: CGFloat(i % 3) * side, y: CGFloat(i / 3) * side)
                }
            }
        }
        .clipped().accessibilityHidden(true)
        .task {
            guard !reduceMotion else { sewn = 99; return }
            while sewn < 24, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(110))
                withAnimation(.sew) { sewn += 1 }
            }
        }
    }

    @ViewBuilder private func block(_ i: Int, _ side: CGFloat) -> some View {
        let kind = kinds[i % kinds.count]
        if kind <= 0 {
            let cloths: [Cloth] = kind == 0 ? [.sky, .pink, .mustard, .pink, .lilac] : [.sky, .navy, .crimson, .pink, .plum, .mustard, .lilac]
            let p = cloths.enumerated().map { LogCabin.Patch(id: "\($0)", cloth: $1, state: .done) }
            CabinView(cabin: LogCabin(centre: [p[0]], strips: p.dropFirst().map { [$0] }))
        } else {
            let shapes = DayBlock.pieces(kind, key: "sample-\(i)").map { $0.scaled(to: CGSize(width: side, height: side)) }
            ForEach(Array(shapes.enumerated()), id: \.offset) { n, o in
                let b = o.bounds
                ClothPiece(outline: o.moved(x: -b.minX, y: -b.minY), cloth: Cloth.allCases[(i * 3 + n * 5 + i / 3) % 8], sewn: i == 7 && n == 1 ? .missed : .kept)
                    .frame(width: b.width, height: b.height).offset(x: b.minX, y: b.minY)
                    .frame(width: side, height: side, alignment: .topLeading)
            }
        }
    }
}

/// The philosophy in one interactive screen: same plan, different reliability.
private struct Idea: View {
    var next: () -> Void
    @Environment(\.dynamicTypeSize) private var type
    @State private var rate = 0.6

    private var kept: Int { Int((156 * rate).rounded()) }
    private var line: String {
        switch rate {
        case ..<0.55: "The perfect plan, dropped by February."
        case ..<0.75: "Where most people live. Good weeks, lost weeks."
        case ..<0.9: "Now it's working. Bad days stop turning into bad weeks."
        case ..<0.99: "One nine. This is where people change."
        default: "Two nines. You're the person others ask."
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    BackButton()
                    Text("You can't control the scale. You can control whether you show up.")
                        .display(30).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                }
                VStack(alignment: .leading, spacing: Space.l) {
                    NinesText(rate: rate, size: 72)
                    Text("\(kept) of 156 workouts in a year").font(.ui(.headline)).monospacedDigit()
                    Slider(value: $rate, in: 0.4...0.99).tint(.ink).accessibilityLabel("Reliability").accessibilityValue(Fmt.percent(rate))
                    Text(line).foregroundStyle(.inkSoft).frame(maxWidth: .infinity, minHeight: 48, alignment: .topLeading).animation(.standard, value: line)
                }
                .card(Space.l)
                VStack(alignment: .leading, spacing: Space.l) {
                    point(.open, "We agree on a few promises", "Things you fully control, like training or getting to bed.")
                    point(.kept, "Then we make them reliable", "If you're slipping, the plan changes before you quit.")
                    point(.missed, "Bad days get one tap", "Owning it always beats a gap in the log.")
                }
            }
            .padding(.horizontal, Space.page).padding(.top, Space.s).padding(.bottom, Space.xl)
        }
        .clearTop().fades().safeAreaInset(edge: .bottom, spacing: 0) { Button("Makes sense", action: next).buttonStyle(.primary).padding(.horizontal, Space.page).padding(.vertical, Space.m).pinned() }
        .onCanvas()
        .sensoryFeedback(.selection, trigger: kept / 4)
    }

    private func point(_ sewn: Sewn, _ title: String, _ detail: String) -> some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.s)) : AnyLayout(HStackLayout(alignment: .top, spacing: Space.m))
        return layout {
            Swatch(cloth: .teal, sewn: sewn, size: 30)
            VStack(alignment: .leading, spacing: Space.hair) {
                Text(title).font(.ui(.headline))
                Text(detail).font(.ui(.subheadline)).foregroundStyle(.inkSoft)
            }
        }
    }
}
