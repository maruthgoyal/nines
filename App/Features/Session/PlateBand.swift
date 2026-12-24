import SwiftUI

/// What goes on the bar for this set: the plain line, then one end of the bar, heaviest plate nearest the collar.
struct PlateBand: View {
    let loading: Loading, wanted: Double, unit: String, cloth: Cloth
    let choose: (Double) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            switch loading {
            case .loaded(let stack):
                Text(stack.line).display(28, .bold).monospacedDigit().lineLimit(2).minimumScaleFactor(0.6).contentTransition(.numericText())
                BarEnd(stack: stack, ink: cloth.ink).frame(height: 88).accessibilityHidden(true)
            case .cannot(let below, let above):
                Text("Can't make \(PlateStack.weight(wanted)) \(unit) with your plates").display(22, .bold).monospacedDigit().lineLimit(2).minimumScaleFactor(0.7)
                HStack(spacing: Space.m) {
                    if let below { nearest(below) }
                    if let above { nearest(above) }
                }
            }
        }
        .foregroundStyle(cloth.ink)
        .padding(.horizontal, Space.page).padding(.vertical, Space.m)
        .frame(maxWidth: .infinity, minHeight: 160, alignment: .leading)
        .background(cloth.floor)
        .animation(.quick, value: loading)
        .accessibilityElement(children: .contain).accessibilityIdentifier("plates")
    }

    private func nearest(_ s: PlateStack) -> some View {
        Button { Haptics.tick(); choose(s.total) } label: {
            VStack(spacing: Space.hair) {
                Text("Use \(PlateStack.weight(s.total))").display(20, .bold)
                Text(s.line).font(.ui(.footnote)).lineLimit(1).minimumScaleFactor(0.6)
            }
            .monospacedDigit().padding(.horizontal, Space.s).frame(maxWidth: .infinity, minHeight: 60).background(cloth.color, in: .corner(.button)).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// Off-white plates with ink numbers, never cloth colours. Equal plates merge into one block when they don't fit.
private struct BarEnd: View {
    let stack: PlateStack, ink: Color

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(stack.plates.map { ($0, 1) })
            row(PlateStack.groups(stack.plates).map { ($0.plate, $0.count) })
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ blocks: [(Double, Int)]) -> some View {
        HStack(spacing: 3) {
            Rectangle().fill(.clear).frame(width: 34)
            Rectangle().fill(ink).frame(width: 8, height: 30)
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, b in plate(b.0, b.1) }
            Rectangle().fill(.clear).frame(width: 30)
        }
        .background { Rectangle().fill(ink.opacity(0.75)).frame(height: 12) }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func plate(_ w: Double, _ count: Int) -> some View {
        let heaviest = stack.plates.first ?? w
        return Text(count == 1 ? PlateStack.weight(w) : "\(PlateStack.weight(w)) ×\(count)")
            .display(15, .bold).dynamicTypeSize(...DynamicTypeSize.large).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(Hue(0x1D1519, 0x1D1519).color).padding(.horizontal, 3)
            .frame(minWidth: 34).frame(height: 38 + 50 * (w / heaviest).squareRoot())
            .background(Hue(0xF7F1F4, 0xF7F1F4).color, in: .rect(cornerRadius: 4))
    }
}

/// Nobody has said how this one is loaded. The app never guesses a bar.
struct AskHowLoaded: View {
    @Environment(AppModel.self) private var app
    let exercise: Exercise, unit: String

    var body: some View {
        let bar = app.store.profile.rack(unit).bar
        Menu {
            Button("On my usual bar, \(PlateStack.weight(bar)) \(unit)") { set(BarLoad()) }
            ForEach(PlatesSettings.bars(unit).filter { $0 != bar }, id: \.self) { b in Button("On a \(PlateStack.weight(b)) \(unit) bar") { set(BarLoad(weight: b)) } }
            Button("Plates with no bar weight") { set(BarLoad(weight: 0)) }
            Button("It doesn't use plates") { set(.noPlates) }
        } label: {
            Label("Show plates", systemImage: "circle.circle").font(.ui(.subheadline, .semibold)).foregroundStyle(.ink)
                .padding(.horizontal, Space.m).frame(minHeight: 44).background(Color.raised, in: .corner(.button)).contentShape(.rect)
        }
        .accessibilityIdentifier("ask-loaded")
    }

    private func set(_ b: BarLoad) { app.store.setBar(b, for: exercise.name); Haptics.tick() }
}
