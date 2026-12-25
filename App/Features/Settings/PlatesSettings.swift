import SwiftUI

/// The bar and plates they have, for the unit they train in.
struct PlatesSettings: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var scheme

    static func bars(_ unit: String) -> [Double] { unit == "lb" ? [45, 35, 25, 15] : [20, 15, 10, 7] }

    private var unit: String { app.store.profile.weightUnit }
    private var rack: Rack { app.store.profile.rack(unit) }
    private var limited: Bool { rack.plates.contains { $0.pairs != nil } }

    var body: some View {
        let sizes = Set(PlateLook.sizes(unit) + rack.plates.map(\.weight)).sorted(by: >)
        VStack(alignment: .leading, spacing: Space.m) {
            SectionTitle("Bar and plates")
            Rows {
                MenuRow("Weights", Binding(get: { unit }, set: { v in app.store.updateProfile { $0.weightUnit = v } }), [("kg", "kg"), ("lb", "lb")])
                MenuRow("Bar", Binding(get: { rack.bar }, set: { v in change { $0.bar = v } }), Set(Self.bars(unit) + [rack.bar]).sorted(by: >).map { ($0, "\(PlateStack.weight($0)) \(unit)") })
                VStack(alignment: .leading, spacing: Space.s) {
                    Text("Plates you have")
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.s), count: 4), spacing: Space.s) { ForEach(sizes, id: \.self) { tile($0) } }
                }
                .padding(.vertical, Space.s)
                Toggle(isOn: Binding(get: { limited }, set: { on in change { r in for i in r.plates.indices { r.plates[i].pairs = on ? 2 : nil } } })) {
                    VStack(alignment: .leading, spacing: Space.hair) { Text("Limited pairs"); Text("Set how many of each you own").font(.ui(.footnote)).foregroundStyle(.inkSoft) }
                }
                .disabled(rack.plates.isEmpty)
                if limited { ForEach(rack.plates, id: \.weight) { pairs($0) } }
            }
            Text("Your coach picks weights you can load.").font(.ui(.footnote)).foregroundStyle(.inkSoft)
        }
        .animation(.quick, value: limited)
    }

    private func tile(_ w: Double) -> some View {
        let have = rack.plates.contains { $0.weight == w }, look = PlateLook.of(w, unit), name = PlateStack.weight(w)
        return Button {
            Haptics.tick()
            change { r in
                if have { r.plates.removeAll { $0.weight == w } }
                else { r.plates = (r.plates + [.init(weight: w, pairs: limited ? 2 : nil)]).sorted { $0.weight > $1.weight } }
            }
        } label: {
            Text(name).display(17, .bold).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6).foregroundStyle(have ? look.number : .inkSoft)
                .padding(.horizontal, Space.xs).frame(maxWidth: .infinity, minHeight: 52)
                .background {
                    let shape = RoundedRectangle(cornerRadius: 4)
                    if have { shape.fill(look.fill).overlay { if look.paint == .white { shape.inset(by: 1).stroke(Color.hairline, lineWidth: scheme == .dark ? 0 : 2) } } }
                    else { shape.inset(by: 1).stroke(Color.inkSoft, style: Stroke.miss()) }
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel("\(name) \(unit) plates").accessibilityAddTraits(have ? .isSelected : []).accessibilityIdentifier("plate-\(name)")
    }

    private func pairs(_ p: Rack.Plate) -> some View {
        let n = p.pairs ?? 2, name = PlateStack.weight(p.weight)
        return Stepper(value: Binding(get: { n }, set: { v in change { r in if let i = r.plates.firstIndex(where: { $0.weight == p.weight }) { r.plates[i].pairs = v } } }), in: 1...20) {
            HStack { Text("\(name) \(unit)"); Spacer(); Text("\(n) pair\(n == 1 ? "" : "s")").foregroundStyle(.inkSoft).monospacedDigit() }
        }
        .accessibilityIdentifier("pairs-\(name)")
    }

    private func change(_ edit: (inout Rack) -> Void) {
        var r = rack
        edit(&r)
        app.store.setRack(r, unit: unit)
    }
}

/// A setting with a few choices in a menu.
struct MenuRow<V: Hashable>: View {
    @Environment(\.dynamicTypeSize) private var type
    let name: String, value: Binding<V>, options: [(V, String)]
    init(_ name: String, _ value: Binding<V>, _ options: [(V, String)]) { self.name = name; self.value = value; self.options = options }

    private var now: String { options.first { $0.0 == value.wrappedValue }?.1 ?? "\(value.wrappedValue)" }

    var body: some View {
        // Side by side, two large words would break in the middle.
        let big = type >= .accessibility1, layout = big ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout())
        layout {
            Text(name)
            if !big { Spacer() }
            SolidMenu {
                ForEach(options, id: \.0) { o in
                    Button { value.wrappedValue = o.0 } label: { HStack { Text(o.1); Spacer(); if o.0 == value.wrappedValue { Image(systemName: "checkmark").font(.icon(14, .bold)) } } }
                        .accessibilityAddTraits(o.0 == value.wrappedValue ? .isSelected : [])
                }
            } label: {
                HStack(spacing: Space.xs) { Text(now); Image(systemName: "chevron.down").font(.icon(12, .bold)) }.foregroundStyle(.inkSoft).frame(minHeight: 44).contentShape(.rect)
            }
            .accessibilityLabel(name).accessibilityValue(now)
        }
    }
}
