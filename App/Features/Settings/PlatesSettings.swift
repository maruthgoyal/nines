import SwiftUI

/// The bar and plates they have, for the unit they train in.
struct PlatesSettings: View {
    @Environment(AppModel.self) private var app

    static func bars(_ unit: String) -> [Double] { unit == "lb" ? [45, 35, 25, 15] : [20, 15, 10, 7] }
    static func sizes(_ unit: String) -> [Double] { unit == "lb" ? [55, 45, 35, 25, 10, 5, 2.5, 1.25] : [25, 20, 15, 10, 5, 2.5, 1.25, 0.5] }

    private var unit: String { app.store.profile.weightUnit }
    private var rack: Rack { app.store.profile.rack(unit) }

    var body: some View {
        let sizes = Set(Self.sizes(unit) + rack.plates.map(\.weight)).sorted(by: >)
        VStack(alignment: .leading, spacing: Space.m) {
            SectionTitle("Bar and plates")
            Rows {
                HStack {
                    Text("Usual bar")
                    Spacer()
                    Menu {
                        Picker("Usual bar", selection: Binding(get: { rack.bar }, set: { v in change { $0.bar = v } })) {
                            ForEach(Set(Self.bars(unit) + [rack.bar]).sorted(by: >), id: \.self) { Text("\(PlateStack.weight($0)) \(unit)").tag($0) }
                        }
                    } label: {
                        HStack(spacing: Space.xs) { Text("\(PlateStack.weight(rack.bar)) \(unit)"); Image(systemName: "chevron.down").font(.icon(12, .bold)) }.foregroundStyle(.inkSoft).frame(minHeight: 44).contentShape(.rect)
                    }
                    .accessibilityLabel("Usual bar").accessibilityValue("\(PlateStack.weight(rack.bar)) \(unit)")
                }
                FlowLayout { ForEach(sizes, id: \.self) { chip($0) } }.padding(.vertical, Space.s)
            }
            Text("Tap a plate to say whether you have it, and how many pairs.").font(.ui(.footnote)).foregroundStyle(.inkSoft)
        }
    }

    private func chip(_ w: Double) -> some View {
        let have = rack.plates.first { $0.weight == w }, name = PlateStack.weight(w)
        return Menu {
            Button("Plenty of them") { set(w, true, nil) }
            ForEach(1...6, id: \.self) { n in Button("\(n) pair\(n == 1 ? "" : "s")") { set(w, true, n) } }
            Button("I don't have these") { set(w, false, nil) }
        } label: {
            Text(have?.pairs.map { "\(name) ×\($0)" } ?? name).display(17, .bold).monospacedDigit()
                .foregroundStyle(have == nil ? .inkSoft : .canvas).strikethrough(have == nil)
                .padding(.horizontal, Space.m).frame(minWidth: 52, minHeight: 44).background(have == nil ? Color.raised : .ink, in: .corner(.button)).contentShape(.rect)
        }
        .accessibilityLabel("\(name) \(unit) plates").accessibilityValue(have == nil ? "Don't have" : have?.pairs.map { "\($0) pairs" } ?? "Plenty").accessibilityIdentifier("plate-\(name)")
    }

    private func set(_ w: Double, _ have: Bool, _ pairs: Int?) {
        Haptics.tick()
        change { r in
            r.plates.removeAll { $0.weight == w }
            if have { r.plates = (r.plates + [.init(weight: w, pairs: pairs)]).sorted { $0.weight > $1.weight } }
        }
    }

    private func change(_ edit: (inout Rack) -> Void) {
        var r = rack
        edit(&r)
        app.store.setRack(r, unit: unit)
    }
}
