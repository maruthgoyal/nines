import SwiftUI

/// What goes on the bar for this set: the plain line, then one end of the bar, heaviest plate nearest the collar.
struct PlateBand: View {
    let loading: Loading
    /// Less air around it, for the smallest phones.
    var snug = false
    /// The words stay when the bar has to go.
    var drawing = true
    let wanted: Double, unit: String, cloth: Cloth
    let choose: (Double) -> Void

    var body: some View {
        Group {
            switch loading {
            case .loaded(let stack):
                VStack(alignment: .leading, spacing: 0) {
                    line(stack).padding(.horizontal, Space.page).padding(.top, snug ? 8 : 14).padding(.bottom, drawing ? 0 : 14)
                    if drawing { BarEnd(stack: stack, unit: unit, ink: cloth.ink).frame(height: snug ? 94 : 104) }
                }
                .accessibilityElement(children: .ignore).accessibilityLabel(stack.spoken(unit))
            case .cannot(let below, let above):
                VStack(alignment: .leading, spacing: Space.m) {
                    Text(problem(below)).display(22, .bold).monospacedDigit().lineLimit(2).minimumScaleFactor(0.7)
                    HStack(spacing: Space.m) { ForEach([below, above].compactMap { $0 }, id: \.total) { nearest($0) } }
                }
                .padding(.horizontal, Space.page).padding(.vertical, 14)
                .accessibilityElement(children: .contain)
            }
        }
        .foregroundStyle(cloth.ink)
        .frame(maxWidth: .infinity, minHeight: !drawing ? nil : snug ? 136 : 160, alignment: .topLeading)
        .background(cloth.floor)
        .animation(.quick, value: loading)
        .accessibilityIdentifier("plates")
    }

    private func problem(_ below: PlateStack?) -> String {
        if below == nil, case .cannot(_, let above?) = loading, above.plates.isEmpty, above.bar > 0 { return "The bar alone is \(PlateStack.weight(above.bar))" }
        return "Can't make \(PlateStack.weight(wanted)) with your plates"
    }

    /// The bar's own weight goes first when there's no room, then the line shrinks, never under 20.
    private func line(_ stack: PlateStack) -> some View {
        let text = Text(stack.line).display(28).monospacedDigit().lineLimit(1)
        let bar = stack.sides == 1 ? "plates only" : stack.bar > 0 ? "\(PlateStack.weight(stack.bar)) \(unit) bar" : nil
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                text.fixedSize()
                Spacer(minLength: 0)
                if let bar { Text(bar).font(.ui(.subheadline)).lineLimit(1).fixedSize() }
            }
            text.minimumScaleFactor(20 / 28).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func nearest(_ s: PlateStack) -> some View {
        Button { Haptics.tick(); choose(s.total) } label: {
            VStack(spacing: Space.hair) {
                Text(PlateStack.weight(s.total)).display(24)
                Text(s.line).font(.ui(.footnote)).lineLimit(1).minimumScaleFactor(0.6)
            }
            .foregroundStyle(PlateLook.dark).monospacedDigit().padding(.horizontal, Space.s).frame(maxWidth: .infinity, minHeight: 76)
            .background(PlateLook.edge, in: .corner(.button)).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel("Use \(PlateStack.weight(s.total)) \(unit), \(s.line)").accessibilityIdentifier("use-\(PlateStack.weight(s.total))")
    }
}

/// Every plate wears its own colour and says its weight, so colour is never the only way to tell.
private struct BarEnd: View {
    let stack: PlateStack, unit: String, ink: Color

    private struct Block { var text: String, look: PlateLook, width: CGFloat }

    var body: some View {
        GeometryReader { g in
            let start: CGFloat = stack.sides == 1 ? 141 : 70, collar: CGFloat = stack.sides == 1 ? 127 : 56
            // Before it has been given a place there is no width at all, and a bar can't be shorter than nothing.
            let end = max(collar + 9, g.size.width - 22), middle = g.size.height / 2, metal = ink.opacity(0.5)
            let blocks = Self.blocks(stack.plates, unit: unit, room: end - start)
            ZStack(alignment: .topLeading) {
                Rectangle().fill(metal).frame(width: collar - (stack.sides == 1 ? 26 : 0), height: 7).offset(x: stack.sides == 1 ? 26 : 0, y: middle - 3.5)
                if stack.sides == 1 { Circle().strokeBorder(metal, lineWidth: 4).frame(width: 18, height: 18).offset(x: 8, y: middle - 9) }
                UnevenRoundedRectangle(bottomTrailingRadius: 4, topTrailingRadius: 4).fill(metal).frame(width: end - collar - 9, height: 14).offset(x: collar + 9, y: middle - 7)
                Rectangle().fill(PlateLook.edge).frame(width: 9, height: 30).offset(x: collar, y: middle - 15)
                HStack(spacing: 3) { ForEach(Array(blocks.enumerated()), id: \.offset) { _, b in draw(b) } }
                    .frame(height: g.size.height).offset(x: start)
            }
        }
        .dynamicTypeSize(.large)
    }

    private func draw(_ b: Block) -> some View {
        Text(b.text).display(b.text.count { $0.isNumber } > 2 && !b.text.contains("×") ? 15 : 17, .bold).monospacedDigit().lineLimit(1).minimumScaleFactor(0.55).foregroundStyle(b.look.number)
            .padding(.horizontal, 4).frame(width: b.width, height: b.look.height)
            .background { b.look.fill.clipShape(.rect(cornerRadius: 2.5)).padding(2).background(PlateLook.edge, in: .rect(cornerRadius: 4)) }
            .overlay { if b.look.height > 50 { RoundedRectangle(cornerRadius: 1).inset(by: 5.5).stroke(b.look.stitch, style: Stroke.stitch(1.2)) } }
    }

    /// Up to eight plates one by one, then equal ones join. Whatever doesn't fit narrows together.
    private static func blocks(_ plates: [Double], unit: String, room: CGFloat) -> [Block] {
        let groups = plates.count > 8 ? PlateStack.groups(plates) : plates.map { ($0, 1) }
        var out = groups.map { p, n in
            let look = PlateLook.of(p, unit)
            return Block(text: n == 1 ? PlateStack.weight(p) : "\(PlateStack.weight(p)) ×\(n)", look: look, width: n == 1 ? look.width : 120)
        }
        let gaps = 3 * CGFloat(max(out.count - 1, 0)), wide = out.reduce(0) { $0 + $1.width }
        if wide + gaps > room, wide > 0 { let k = max(0, room - gaps) / wide; for i in out.indices { out[i].width *= k } }
        return out
    }
}

/// Nobody has said how this one is loaded. The app never guesses a bar.
struct AskHowLoaded: View {
    @Environment(AppModel.self) private var app
    let exercise: Exercise, unit: String

    var body: some View {
        let bar = app.store.profile.rack(unit).bar
        SolidMenu {
            Button("On my usual bar, \(PlateStack.weight(bar)) \(unit)") { set(BarLoad()) }
            ForEach(PlatesSettings.bars(unit).filter { $0 != bar }, id: \.self) { b in Button("On a \(PlateStack.weight(b)) \(unit) bar") { set(BarLoad(weight: b)) } }
            Button("One end, like a landmine") { set(BarLoad(sides: 1)) }
            Button("Both sides, no bar weight") { set(BarLoad(weight: 0)) }
            Button("It doesn't use plates") { set(.noPlates) }
        } label: {
            Text("Show plates").font(.ui(.subheadline, .semibold)).foregroundStyle(.ink)
                .padding(.horizontal, Space.m).frame(minHeight: 44).background(Color.raised, in: .corner(.button)).contentShape(.rect)
        }
        .accessibilityHint("Choose how this exercise is loaded").accessibilityIdentifier("ask-loaded")
    }

    private func set(_ b: BarLoad) { app.store.setBar(b, for: exercise.name); Haptics.tick() }
}
