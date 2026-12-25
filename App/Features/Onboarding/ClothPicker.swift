import SwiftUI

extension Store {
    /// Promises that get a cloth: whatever's on now or coming up.
    var pickable: [Commitment] { commitments.filter { $0.isCurrent() } }
}

/// Pick a cloth for each promise. The coach's picks are already in.
struct ClothPicker: View {
    @Environment(AppModel.self) private var app
    /// One in Settings, all of them after the plan is agreed.
    let ids: [String]
    let done: () -> Void
    @State private var at = 0
    @State private var choice: Cloth?

    private var id: String { ids.indices.contains(at) ? ids[at] : ids.last ?? "" }

    var body: some View {
        let all = app.store.pickable.sorted { ($0.isWorkout ? 0 : 1) < ($1.isWorkout ? 0 : 1) }, current = app.store.commitment(id), cloth = choice ?? current?.cloth ?? .teal
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                if ids.count > 1 { CoachTexts(texts: ["last bit is fun. pick a cloth for each one", "I filled some in already"]).padding(.horizontal, Space.page) }
                else { ScreenTitle("Pick a cloth").padding(.horizontal, Space.page) }
                Patchwork(items: all, key: "cloths") { _, c, o in
                    let mine = c.id == id, shown = mine ? cloth : after(cloth, c), sewn: Sewn = mine && ids.count > 1 ? .open : .kept
                    Button { if ids.count > 1, let i = ids.firstIndex(of: c.id) { choice = nil; withAnimation(.quick) { at = i } } } label: {
                        ZStack {
                            ClothPiece(outline: o, cloth: shown, sewn: sewn)
                            Text(c.title.label()).display(o.bounds.width > 200 ? 26 : 17).foregroundStyle(sewn == .open ? .ink : shown.ink).lineLimit(3).minimumScaleFactor(0.6).multilineTextAlignment(.leading)
                                .padding(o.textInsets).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                        }
                        .contentShape(o.path).contentShape(.accessibility, o.path)
                    }
                    .buttonStyle(.plain).accessibilityLabel(c.title.label()).accessibilityValue(shown.rawValue).accessibilityAddTraits(mine ? .isSelected : [])
                }
                .frame(height: 290)
                VStack(alignment: .leading, spacing: Space.l) {
                    Text((current?.title ?? "").label()).display(24).contentTransition(.opacity)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.l, alignment: .top), count: 4), spacing: Space.l) {
                        ForEach(Cloth.allCases) { c in swatch(c, picked: c == cloth, all) }
                    }
                }
                .padding(.horizontal, Space.page)
            }
            .padding(.vertical, Space.l)
        }
        .onCanvas()
        .fades().safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: Space.xs) {
                Button("Sew it in") { sew(cloth) }.buttonStyle(.cloth(cloth)).accessibilityIdentifier("sew-cloth")
                if ids.count > 1 { Button("Keep your picks", action: done).font(.ui(.headline)).foregroundStyle(.inkSoft).frame(minHeight: 44) }
            }
            .padding(.horizontal, Space.page).padding(.vertical, Space.s).pinned()
        }
    }

    /// What another promise would wear if this one took `cloth`.
    private func after(_ cloth: Cloth, _ c: Commitment) -> Cloth {
        var plan = app.store.commitments
        plan.choose(cloth, for: id)
        return plan.first { $0.id == c.id }?.cloth ?? .teal
    }

    private func swatch(_ c: Cloth, picked: Bool, _ all: [Commitment]) -> some View {
        let users = all.filter { $0.cloth == c && $0.id != id }.map(\.title)
        return Button { withAnimation(.quick) { choice = c }; Haptics.tick() } label: {
            VStack(spacing: Space.xs) {
                GeometryReader { g in
                    ClothPiece(outline: PieceOutline(points: [CGPoint(x: 0.02, y: 0), CGPoint(x: 1, y: 0.03), CGPoint(x: 0.98, y: 1), CGPoint(x: 0, y: 0.97)]).scaled(to: g.size), cloth: c, sewn: .kept, seam: 0)
                }
                .aspectRatio(1, contentMode: .fit)
                .overlay { if picked { Rectangle().inset(by: -4).stroke(Color.ink, lineWidth: 2.5) } }
                // Beyond eight promises cloths have to repeat, so say who has it.
                if all.count > Cloth.allCases.count, let u = users.first {
                    Text(users.count > 1 ? "Also \(u) +\(users.count - 1)" : "Also \(u)").font(.ui(.caption2)).foregroundStyle(.inkSoft).lineLimit(2).multilineTextAlignment(.center)
                }
            }
            .contentShape(.rect).contentShape(.accessibility, .rect)
        }
        .buttonStyle(.plain).accessibilityLabel(c.rawValue.capitalizedFirst).accessibilityValue(users.isEmpty ? "" : "Used by \(users.joined(separator: ", "))").accessibilityAddTraits(picked ? .isSelected : [])
    }

    private func sew(_ cloth: Cloth) {
        app.store.chooseCloth(cloth, for: id)
        Haptics.sew()
        guard at + 1 < ids.count else { return done() }
        choice = nil
        withAnimation(.quick) { at += 1 }
    }
}
