import SwiftUI

/// A quick question about how it went. It never holds anything up.
struct FeltCard: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var type
    let session: Session
    let questions: [Session.Question]
    /// Everything's answered or skipped.
    let finished: () -> Void
    /// Whether one is waiting for an answer, or all of them are folded.
    var isOpen: Binding<Bool> = .constant(true)
    @State private var at = 0
    @State private var changing = false
    @State private var score: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            ForEach(questions.prefix(at)) { q in
                if let a = session.answer(q) { folded(q, a) }
            }
            if questions.indices.contains(at) { card(questions[at]).id(questions[at].id).transition(.opacity) }
        }
        .animation(.quick, value: at)
        .onChange(of: at, initial: true) { withAnimation(.quick) { isOpen.wrappedValue = at < questions.count } }
        .task(id: "\(at) \(session.asked?.count ?? 0)") {
            guard at >= questions.count else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { finished() }
        }
    }

    private func folded(_ q: Session.Question, _ a: Felt) -> some View {
        let big = type >= .accessibility1, layout = big ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: Space.m))
        return layout {
            HStack(spacing: Space.m) {
                Rectangle().fill(q.cloth.color).frame(width: 24, height: 24).accessibilityHidden(true)
                Text(a.line).font(.ui(.body, .medium)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            Button { if let i = questions.firstIndex(of: q) { score = a.score.map { Int($0) }; at = i } } label: { Text("Change").underline().fixedSize().frame(minHeight: 44).contentShape(.rect) }.buttonStyle(.plain).font(.ui(.subheadline, .medium))
        }
        .padding(.horizontal, Space.l).padding(.vertical, Space.xs).background(Color.surface, in: .corner(.card))
    }

    private func card(_ q: Session.Question) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack {
                Text(questions.count > 1 ? "\(at + 1) of \(questions.count)" : "Quick one").font(.ui(.subheadline)).foregroundStyle(.inkSoft)
                Spacer()
                Button("Skip") { try? app.store.updateSession { $0.close([q.id]) }; next() }.buttonStyle(.plain).font(.ui(.body, .semibold)).frame(minWidth: 44, minHeight: 44).contentShape(.rect).accessibilityIdentifier("skip-question")
            }
            .padding(.vertical, -Space.s)
            Text(q.q.text).display(26).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            if let options = q.q.options, !options.isEmpty {
                FlowLayout { ForEach(options, id: \.self) { o in Button(o) { save(q, note: o) }.buttonStyle(Answer()) } }
            } else {
                FeltScale(name: q.q.place ?? q.q.what, cloth: q.cloth, low: q.q.low, high: q.q.high, score: $score) { save(q, score: $0) }
            }
        }
        .padding(Space.l).frame(maxWidth: .infinity, alignment: .leading).background(Color.surface, in: .corner(.card))
    }

    private func save(_ q: Session.Question, score: Int? = nil, note: String? = nil) {
        let f = Felt(id: q.id, what: q.q.what, place: q.q.place, score: score.map(Double.init), note: note)
        app.feel(f, set: q.setID) { $0.close([q.id]) }
        next()
    }
    private func next() {
        score = nil
        at = questions.indices.first { $0 > at && !(session.asked ?? []).contains(questions[$0].id) } ?? questions.count
    }

    struct Answer: ButtonStyle {
        var chosen = false
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.font(.ui(.body, .semibold)).multilineTextAlignment(.leading).foregroundStyle(chosen ? Color.canvas : .ink).padding(.horizontal, Space.l).padding(.vertical, Space.s).frame(minHeight: 50)
                .background(chosen ? Color.ink : .raised, in: .corner(.button)).opacity(configuration.isPressed ? 0.7 : 1)
        }
    }
}

/// Eleven pieces that act as one slider. The number says it, never the color.
struct FeltScale: View {
    @Environment(\.dynamicTypeSize) private var type
    let name: String, cloth: Cloth, low: String?, high: String?
    @Binding var score: Int?
    /// They let go.
    var done: (Int) -> Void = { _ in }

    /// Set while a finger slides along the scale, to what it showed before.
    @State private var sliding: (from: Int?, done: Bool)?
    /// iOS clears this when the finger lifts, and also when scrolling takes the touch away.
    @GestureState private var isDown = false

    private var big: Bool { type >= .accessibility1 }

    private func number(at x: CGFloat, of width: CGFloat) -> Int { min(10, max(0, Int(x / max(width, 1) * 11))) }
    private func show(_ n: Int) { if n != score { score = n; Haptics.tick() } }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Group {
                if big {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.s), count: 4), spacing: Space.s) {
                        ForEach(0...10, id: \.self) { n in Button { score = n; Haptics.tick(); done(n) } label: { piece(n).frame(height: 60) }.buttonStyle(.plain) }
                    }
                } else {
                    GeometryReader { g in
                        HStack(spacing: 3) { ForEach(0...10, id: \.self) { piece($0) } }
                            .contentShape(.rect)
                            .gesture(SpatialTapGesture().onEnded { t in let n = number(at: t.location.x, of: g.size.width); show(n); done(n) })
                            // Only sideways. A scroll that starts here must not leave a number behind.
                            .simultaneousGesture(DragGesture(minimumDistance: 10).updating($isDown) { _, d, _ in d = true }.onChanged { d in
                                if sliding == nil { guard abs(d.translation.width) > abs(d.translation.height) else { return }; sliding = (score, false) }
                                show(number(at: d.location.x, of: g.size.width))
                            }.onEnded { _ in
                                guard sliding != nil else { return }
                                sliding?.done = true
                                if let score { done(score) }
                            })
                            .onChange(of: isDown) { _, now in
                                guard !now, let s = sliding else { return }
                                if !s.done { score = s.from }
                                sliding = nil
                            }
                    }
                    .frame(height: 58)
                }
            }
            .accessibilityElement(children: .ignore).accessibilityLabel(spoken).accessibilityValue(score.map(String.init) ?? "Not answered").accessibilityIdentifier("felt-scale")
            .accessibilityAdjustableAction { score = min(10, max(0, (score ?? ($0 == .increment ? -1 : 1)) + ($0 == .increment ? 1 : -1))) }
            .accessibilityAction { if let score { done(score) } }
            if low != nil || high != nil {
                if big { Text([low.map { "0 is \($0)" }, high.map { "10 is \($0)" }].compactMap { $0 }.joined(separator: ", ")).font(.ui(.subheadline)).foregroundStyle(.inkSoft) }
                else { HStack { Text(low ?? ""); Spacer(); Text(high ?? "") }.font(.ui(.subheadline)).foregroundStyle(.inkSoft).accessibilityHidden(true) }
            }
        }
    }

    private var spoken: String { [name.capitalizedFirst, low.map { "0 \($0)" }, high.map { "10 \($0)" }].compactMap { $0 }.joined(separator: ", ") }

    private func piece(_ n: Int) -> some View {
        let on = score.map { n <= $0 } ?? false
        return Text("\(n)").display(18, .bold).monospacedDigit().lineLimit(1).fixedSize().foregroundStyle(on ? cloth.ink : .ink).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(on ? cloth.color : .raised, in: .rect(cornerRadius: big ? 6 : 0))
            .overlay { if on, !big { Rectangle().inset(by: 4).stroke(cloth.stitch, style: .init(lineWidth: 1.3, lineCap: .round, dash: [4, 3.4])) } }
    }
}

/// Saying it without being asked.
struct FeltSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    /// Nil for the whole workout.
    let setID: String?
    var cloth = Cloth.teal
    @State private var what = "Pain"
    @State private var other = ""
    @State private var place = ""
    @State private var note = ""
    @State private var score: Int?

    private var name: String { (what == "Other" ? other : what).trimmingCharacters(in: .whitespaces) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                HStack { Text("How did it feel?").display(28).accessibilityAddTraits(.isHeader); Spacer(); CloseButton() }
                FlowLayout { ForEach(["Pain", "Effort", "Energy", "Other"], id: \.self) { w in Button(w) { what = w }.buttonStyle(FeltCard.Answer(chosen: what == w)).accessibilityAddTraits(what == w ? .isSelected : []) } }
                if what == "Other" { field("What was it?", $other) }
                if what == "Pain" || what == "Other" { field("Where? Left knee, lower back", $place) }
                FeltScale(name: name.isEmpty ? "Score" : name, cloth: cloth, low: what == "Pain" ? "none" : nil, high: what == "Pain" ? "worst it gets" : nil, score: $score)
                field("Anything else?", $note)
                Button("Save") {
                    func text(_ s: String) -> String? { let t = s.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? nil : t }
                    app.feel(Felt(what: name.lowercased(), place: what == "Pain" || what == "Other" ? text(place) : nil, score: score.map(Double.init), note: text(note)), set: setID)
                    Haptics.success(); dismiss()
                }
                .buttonStyle(.primary).disabled(name.isEmpty).accessibilityIdentifier("save-felt")
            }
            .padding(Space.page)
        }
        .scrollDismissesKeyboard(.interactively).background(Color.canvas).foregroundStyle(Color.ink)
        .presentationDetents([.medium, .large]).presentationBackground(Color.canvas)
    }

    private func field(_ hint: String, _ text: Binding<String>) -> some View {
        TextField(hint, text: text, axis: .vertical).lineLimit(1...4).padding(Space.m).frame(minHeight: 50).background(Color.surface, in: .corner(.button))
            .overlay { RoundedRectangle(cornerRadius: Corner.button.rawValue).inset(by: 0.5).stroke(Color.hairline) }
    }
}
