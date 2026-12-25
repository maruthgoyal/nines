import SwiftUI

/// The other ways to do this exercise, one tap away. "As planned" is always first.
struct VersionRow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var type
    let exercise: Exercise
    var ink = Color.ink
    /// What's written on the chosen one.
    var on = Color.canvas

    static func isNeeded(_ e: Exercise) -> Bool { !(e.options ?? []).isEmpty }

    var body: some View {
        let all = exercise.choices, now = exercise.using ?? ExerciseOption.planned
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                HStack(spacing: Space.s) {
                    ForEach(Array(all.enumerated()), id: \.element.id) { i, o in
                        let chosen = o.id == now
                        Button { pick(o.id) } label: {
                            Text(o.label.label(Limit.version)).font(.ui(.body, .semibold)).lineLimit(1).fixedSize().foregroundStyle(chosen ? on : ink)
                                .padding(.horizontal, Space.l).frame(minHeight: type >= .accessibility1 ? 56 : 44)
                                .background(chosen ? ink : .clear, in: .capsule).overlay { if !chosen { Capsule().inset(by: 0.85).stroke(ink, lineWidth: 1.7) } }.contentShape(.capsule)
                        }
                        .buttonStyle(.plain).id(o.id)
                        .accessibilityLabel("Version, \(o.label)").accessibilityValue("\(i + 1) of \(all.count)").accessibilityAddTraits(chosen ? .isSelected : []).accessibilityIdentifier("version-\(i)")
                    }
                }
                .padding(.horizontal, Space.page)
            }
            .scrollIndicators(.hidden)
            .onAppear { reader.scrollTo(now, anchor: .center) }
            .onChange(of: now) { _, n in withAnimation(.quick) { reader.scrollTo(n, anchor: .center) } }
        }
    }

    private func pick(_ id: String) {
        guard id != exercise.using ?? ExerciseOption.planned else { return }
        withAnimation(.easeInOut(duration: 0.2)) { _ = try? app.store.updateSession { $0.use(id, for: exercise.id) } }
        Haptics.soft()
    }
}

extension Exercise {
    /// Every version by name, the planned one first.
    var choices: [ExerciseOption] {
        let all = options ?? []
        return all.contains { $0.id == ExerciseOption.planned } ? all : [ExerciseOption(id: ExerciseOption.planned, label: "As planned", exercise: self)] + all
    }
    /// The version they said, and nothing else: "easier", "with a chair", "as planned".
    func spokenChoice(_ words: String) -> ExerciseOption? {
        guard !(options ?? []).isEmpty else { return nil }
        func plain(_ s: String) -> String { s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ") }
        let said = plain(words)
        return choices.first { plain($0.label) == said }
    }
    /// When to use the version they're on, in place of the cue.
    var when: String? { using.flatMap { u in u == ExerciseOption.planned ? nil : options?.first { $0.id == u }?.when } }
}
