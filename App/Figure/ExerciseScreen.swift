import SwiftUI

/// The neutral figure drawn as a sewing pattern, while the coach makes an animation. Always the same
/// standing pose, so nobody copies it as the exercise. Traced from the app's figure (`Tools/figure.sh stand`).
struct PatternFigure: View {
    let ink: Color

    var body: some View {
        Outline().stroke(ink, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round, dash: [9, 7]))
            .overlay { Middle().stroke(ink.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4])) }
            .aspectRatio(0.167, contentMode: .fit).accessibilityHidden(true)
    }

    private struct Outline: Shape {
        func path(in r: CGRect) -> Path {
            let p = PatternFigure.points.map { CGPoint(x: r.minX + $0.x * r.height, y: r.minY + $0.y * r.height) }, n = p.count
            return Path { path in
                path.move(to: p[0])
                // A smooth line through every point.
                for i in 0..<n {
                    let a = p[(i + n - 1) % n], b = p[i], c = p[(i + 1) % n], d = p[(i + 2) % n]
                    path.addCurve(to: c, control1: CGPoint(x: b.x + (c.x - a.x) / 6, y: b.y + (c.y - a.y) / 6), control2: CGPoint(x: c.x - (d.x - b.x) / 6, y: c.y - (d.y - b.y) / 6))
                }
                path.closeSubpath()
            }
        }
    }
    private struct Middle: Shape {
        func path(in r: CGRect) -> Path {
            Path { p in
                p.move(to: CGPoint(x: r.minX + 0.085 * r.height, y: r.minY + 0.07 * r.height))
                p.addLine(to: CGPoint(x: r.minX + 0.08 * r.height, y: r.minY + 0.95 * r.height))
            }
        }
    }
    private static let points: [CGPoint] = "77,0 101,4 120,20 130,43 134,68 130,93 118,115 106,137 103,162 108,187 119,210 133,231 139,255 136,280 127,304 123,329 122,354 124,380 125,407 128,433 131,458 133,485 135,511 138,537 139,562 137,587 135,614 133,640 134,666 139,691 138,716 129,739 124,764 120,790 117,816 113,841 110,867 108,893 117,914 138,930 160,944 167,966 158,988 128,1000 89,998 63,995 39,989 31,970 41,948 49,924 52,898 53,871 51,845 47,820 44,794 45,768 50,743 54,718 54,692 47,668 39,644 35,619 33,593 31,566 28,540 16,518 3,497 0,472 6,448 16,425 18,400 18,374 15,351 9,326 6,300 6,274 9,248 15,223 22,199 30,175 38,152 47,129 45,104 37,80 34,54 40,30 55,10"
        .split(separator: " ").map { let n = $0.split(separator: ","); return CGPoint(x: Double(n[0])! / 1000, y: Double(n[1])! / 1000) }
}

/// The stage while there's no animation to show: the pattern, and what's going on.
struct PatternStage: View {
    @Environment(AppModel.self) private var app
    let name: String, cloth: Cloth
    var top: CGFloat = 0
    /// Another screen has the button.
    var quiet = false

    var body: some View {
        let floor: CGFloat = 80
        ZStack(alignment: .bottom) {
            cloth.color
            cloth.floor.frame(height: floor)
            PatternFigure(ink: cloth.ink).padding(.top, top + Space.l).padding(.bottom, floor - 10)
            Group {
                if app.store.demo(name) != nil {
                    capsule("Animation's ready", "play.fill") { app.sheet = .movement(name) }
                } else if app.drills.isMaking(name) {
                    label("Making the animation")
                } else if quiet {
                    label("No animation yet")
                } else {
                    capsule("No animation yet. Try again", nil) { app.drills.again(name) }
                }
            }
            .frame(height: floor)
        }
        .clipped()
    }

    /// Dark when it only tells you something, white when it can be tapped.
    private func label(_ s: String, _ symbol: String? = nil, taps: Bool = false) -> some View {
        HStack(spacing: Space.s) { if let symbol { Image(systemName: symbol) }; Text(s) }
            .font(.ui(.subheadline, .semibold)).dynamicTypeSize(...DynamicTypeSize.accessibility1).lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(taps ? PlateLook.dark : .white).padding(.horizontal, 20).frame(minHeight: 44).background(taps ? .white : PlateLook.dark, in: .capsule).padding(.horizontal, Space.l)
    }
    private func capsule(_ s: String, _ symbol: String?, _ run: @escaping () -> Void) -> some View { Button(action: run) { label(s, symbol, taps: true) }.buttonStyle(.plain) }
}

/// An exercise by name or by the id of its demo: the 3D viewer, or its steps while there's nothing to view.
struct ExerciseScreen: View {
    @Environment(AppModel.self) private var app
    let which: String

    var body: some View {
        ZStack {
            if let m = app.store.demo(which) { MovementView(movement: m).id(m.id).transition(.opacity) } else { Waiting(name: app.store.drill(which)?.name ?? which).transition(.opacity) }
        }
        .animation(.easeInOut(duration: 0.45), value: app.store.demo(which)?.id)
    }

    private struct Waiting: View {
        @Environment(AppModel.self) private var app
        @Environment(\.dismiss) private var dismiss
        let name: String

        private var exercise: Exercise? { app.store.exercise(named: name) }
        private var cloth: Cloth { app.store.cloth(of: name) }

        var body: some View {
            let making = app.drills.isMaking(name), steps = app.store.drill(name)?.steps ?? []
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ZStack(alignment: .topLeading) {
                        if making { PatternStage(name: name, cloth: cloth, top: 60).containerRelativeFrame(.vertical) { h, _ in min(420, h * 0.5) } } else { sorry(steps: !steps.isEmpty) }
                        Button { dismiss() } label: { Image(systemName: "chevron.down").font(.icon(18, .semibold)).frame(width: 48, height: 48).contentShape(.rect) }
                            .buttonStyle(.plain).foregroundStyle(making ? cloth.ink : .ink).accessibilityLabel("Close").padding(Space.s)
                    }
                    VStack(alignment: .leading, spacing: Space.l) {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            Text(name.label()).display(34).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                            if making { Text(steps.isEmpty ? "Your coach is writing the steps first." : "You don't have to wait. Here's how it goes.").foregroundStyle(.inkSoft) }
                        }
                        NumberedSteps(steps: steps)
                        WholeName(name)
                        if steps.isEmpty, !making, let cue = exercise?.cue { Folded(cue, Limit.step) }
                    }
                    .padding(.horizontal, Space.page).padding(.vertical, Space.xl)
                    .animation(.quick, value: steps)
                }
            }
            .scrollBounceBehavior(.basedOnSize).ignoresSafeArea(edges: .top)
            .onCanvas()
            .fades().safeAreaInset(edge: .bottom, spacing: 0) { Button("Got it") { dismiss() }.buttonStyle(.cloth(cloth)).padding(.horizontal, Space.page).padding(.vertical, Space.s).pinned() }
            .onAppear { if let exercise { app.drills.want(exercise, now: true) } else { app.drills.want(.init(name: name), now: true) } }
        }

        private func sorry(steps: Bool) -> some View {
            VStack(alignment: .leading, spacing: Space.s) {
                Text("No animation yet").display(30)
                Text(sentence(steps)).fixedSize(horizontal: false, vertical: true)
                if app.drills.problem(name) != .noCoach || !app.store.isDemo { Button("Try again") { app.drills.again(name) }.buttonStyle(.quiet).frame(width: 150).padding(.top, Space.m) }
            }
            .frame(maxWidth: .infinity, minHeight: 200, alignment: .bottomLeading).padding(.horizontal, Space.page).padding(.top, 76).padding(.bottom, 26)
            .background(cloth.open)
        }
        private func sentence(_ steps: Bool) -> String {
            switch app.drills.problem(name) {
            case .offline: "This needs the internet. I'll try again when you're back on."
            case .noCoach: "Your coach makes these. Sign in, or pick a plan in Settings, to get one."
            default: "Your coach couldn't make this one." + (steps ? " The steps still work." : "")
            }
        }
    }
}

struct NumberedSteps: View {
    let steps: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                HStack(alignment: .firstTextBaseline, spacing: Space.m) { Text("\(i + 1)").display(18).frame(minWidth: 16); Text(s) }.accessibilityElement(children: .combine)
            }
        }
    }
}
