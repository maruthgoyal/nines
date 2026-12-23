import SwiftUI

/// Getting to know each other. It's a real conversation with the coach, given the whole screen.
struct InterviewView: View {
    @Environment(AppModel.self) private var app
    @State private var confirmLeave = false

    var body: some View {
        NavigationStack {
            ChatView()
                .navigationTitle("Your coach").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { Button("Back", systemImage: "chevron.left") { confirmLeave = true } }
                }
                .safeAreaInset(edge: .top) { if app.store.isDemo { DemoTag().padding(.top, Space.xs) } }
                .confirmationDialog("Go back to the start?", isPresented: $confirmLeave, titleVisibility: .visible) {
                    Button("Go back") { app.leave() }
                } message: { Text(app.store.isDemo ? "The demo starts over next time." : "Your answers so far are kept for when you come back.") }
                .background(Color.canvas.ignoresSafeArea())
        }
    }
}

/// The first plan, laid out as something to agree to.
struct PlanReveal: View {
    @Environment(AppModel.self) private var app
    @State private var shown = 0

    private var promises: [Commitment] { app.store.commitments.filter { $0.phases.contains { $0.schedule != nil } } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                if app.store.isDemo { DemoTag() }
                VStack(alignment: .leading, spacing: Space.s) {
                    Text("Your plan").font(.ui(.subheadline, .semibold)).foregroundStyle(.inkSoft)
                    Text(app.store.plan?.title ?? "").font(.display(.largeTitle)).fixedSize(horizontal: false, vertical: true)
                    Text(app.store.plan?.summary ?? "").font(.ui(.title3)).foregroundStyle(.inkSoft).fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: Space.m) {
                    SectionTitle("What you're promising")
                    ForEach(Array(promises.enumerated()), id: \.element.id) { i, c in
                        HStack(spacing: Space.l) {
                            Image(systemName: c.symbolName).font(.ui(.title3)).foregroundStyle(Color.accent).frame(width: 30)
                            VStack(alignment: .leading, spacing: Space.hair) {
                                Text(c.title).font(.ui(.headline))
                                Text([c.phases.last { $0.schedule != nil }?.schedule?.label, c.detail].compactMap { $0 }.joined(separator: ". ")).font(.ui(.subheadline)).foregroundStyle(.inkSoft)
                            }
                        }
                        .card()
                        .opacity(i < shown ? 1 : 0).offset(y: i < shown ? 0 : 16)
                    }
                }
                Text("Miss one and we carry on. Miss often and I'll change the plan.").foregroundStyle(.inkSoft).padding(.horizontal, Space.xs)
            }
            .padding(Space.xl)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: Space.s) {
                Button("I'm in") {
                    Haptics.success()
                    if app.store.isDemo { DemoData.seedHistory(app.store) }
                    app.store.updateProfile { $0.committed = true }
                    app.tab = .today
                }
                .buttonStyle(.primary)
                Button("Change something first") {
                    app.store.updateProfile { $0.committed = true }
                    app.tab = .coach
                }
                .font(.ui(.headline)).foregroundStyle(.inkSoft).frame(minHeight: 44)
            }
            .padding(.horizontal, Space.xl).padding(.vertical, Space.m).background(.overlay)
        }
        .background(Color.canvas.ignoresSafeArea())
        .task {
            for i in 0...promises.count {
                withAnimation(.reveal) { shown = i }
                try? await Task.sleep(for: .milliseconds(160))
            }
        }
    }
}

extension Commitment {
    var symbolName: String {
        if let symbol, UIImage(systemName: symbol) != nil { return symbol }
        return switch kind.lowercased() {
        case "workout": "dumbbell.fill"
        case "nutrition": "fork.knife"
        case "sleep": "moon.fill"
        default: "checkmark.seal.fill"
        }
    }
}
