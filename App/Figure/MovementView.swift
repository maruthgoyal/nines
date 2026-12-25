import SwiftUI

/// Turn it, zoom it, scrub through it.
struct MovementView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let movement: Movement
    @State private var playing = true
    @State private var slow = false
    @State private var reset = 0
    @State private var held: Double?
    @State private var shown = 0.0

    /// Its cloth in the workout that's running, or teal.
    private var cloth: Cloth {
        app.store.cloth(of: movement.name, showing: movement.id)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                ZStack(alignment: .top) {
                    cloth.color
                    FigureView(movement: movement, cloth: cloth, playing: playing, speed: slow ? 0.4 : 1, position: held, onPosition: { if held == nil { shown = $0 } }).id(reset)
                    HStack {
                        icon("Close", "chevron.down") { dismiss() }
                        Spacer()
                        icon("Reset view", "arrow.triangle.2.circlepath") { reset += 1 }
                    }
                    .padding(Space.s)
                    Text("Drag to turn, pinch to zoom").font(.ui(.footnote, .medium)).dynamicTypeSize(...DynamicTypeSize.accessibility1).foregroundStyle(cloth.ink).padding(.bottom, Space.m).frame(maxHeight: .infinity, alignment: .bottom).allowsHitTesting(false)
                }
                .containerRelativeFrame(.vertical) { h, _ in h * 0.6 }

                VStack(alignment: .leading, spacing: Space.xl) {
                    HStack(spacing: Space.s) {
                        icon(playing && held == nil ? "Pause" : "Play", playing && held == nil ? "pause.fill" : "play.fill") { if held != nil { held = nil; playing = true } else { playing.toggle() } }
                        Scrubber(value: held ?? shown, color: cloth.digit) { held = $0 }
                        icon(slow ? "Normal speed" : "Slow motion", slow ? "hare" : "tortoise") { slow.toggle() }
                    }
                    .padding(.horizontal, -Space.m)
                    Text(movement.name).display(30).accessibilityAddTraits(.isHeader)
                    NumberedSteps(steps: movement.steps)
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text("Works your \(movement.primary.map(\.rawValue).formatted(.list(type: .and))).")
                        if !movement.secondary.isEmpty { Text("Your \(movement.secondary.map(\.rawValue).formatted(.list(type: .and))) \(movement.secondary.count == 1 && !movement.secondary[0].rawValue.hasSuffix("s") ? "helps" : "help").") }
                    }
                    .font(.ui(.subheadline)).foregroundStyle(.inkSoft)
                    if movement.id.hasPrefix("made-") { remake }
                }
                .padding(.horizontal, Space.page)
            }
            .padding(.bottom, Space.l)
        }
        .scrollBounceBehavior(.basedOnSize).ignoresSafeArea(edges: .top)
        .onCanvas()
        #if DEBUG
        // `-at 0.5` or `-at hardest`: held at one moment, for pictures.
        .onAppear { if let s = UserDefaults.standard.string(forKey: "at") { held = Double(s) ?? movement.hardest * (s == "middle" ? 0.5 : 1) } }
        #endif
        .safeAreaInset(edge: .bottom) {
            Button { app.sheet = .formCheck(exercise: movement.name) } label: { Label("Check my form", systemImage: "camera") }
                .buttonStyle(.cloth(cloth)).padding(.horizontal, Space.page).padding(.vertical, Space.s).background(Color.canvas)
                .overlay(alignment: .top) { LinearGradient(colors: [.canvas.opacity(0), .canvas], startPoint: .top, endPoint: .bottom).frame(height: 24).offset(y: -24).allowsHitTesting(false) }
        }
    }

    /// Only on the ones the coach made.
    private var remake: some View {
        HStack(spacing: Space.xs) {
            if app.drills.isMaking(movement.name) {
                Text("Your coach is making it again.")
            } else {
                Text("Your coach made this one.")
                Button { app.drills.again(movement.name) } label: { Text("Looks off?").underline().frame(minHeight: 44).contentShape(.rect) }.buttonStyle(.plain).foregroundStyle(.ink)
                    .accessibilityHint("Your coach makes it again")
            }
        }
        .font(.ui(.subheadline)).foregroundStyle(.inkSoft)
    }

    private func icon(_ name: String, _ symbol: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Image(systemName: symbol).font(.icon(18, .semibold)).frame(width: 48, height: 48).contentShape(.rect) }
            .buttonStyle(.plain).foregroundStyle(["Close", "Reset view"].contains(name) ? cloth.ink : .ink).accessibilityLabel(name)
    }
}

struct Scrubber: View {
    let value: Double, color: Color
    var label = "Position in the movement"
    let move: (Double) -> Void

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                StitchRow(progress: value, color: color).frame(maxHeight: .infinity)
                Circle().fill(color).frame(width: 24, height: 24).offset(x: (g.size.width - 24) * value)
            }
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { move(min(max($0.location.x / g.size.width, 0), 0.999)) })
        }
        .frame(height: 48)
        .accessibilityElement().accessibilityLabel(label).accessibilityValue("\(Int(value * 100)) percent")
        .accessibilityAdjustableAction { move(min(max(value + ($0 == .increment ? 0.1 : -0.1), 0), 0.999)) }
    }
}
