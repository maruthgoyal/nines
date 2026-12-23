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
                .safeAreaInset(edge: .top) { if app.store.isDemo { DemoTag().padding(.top, 4) } }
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
            VStack(alignment: .leading, spacing: 24) {
                if app.store.isDemo { DemoTag() }
                VStack(alignment: .leading, spacing: 10) {
                    Text("Your plan").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    Text(app.store.plan?.title ?? "").font(.display(.largeTitle)).fixedSize(horizontal: false, vertical: true)
                    Text(app.store.plan?.summary ?? "").font(.title3).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 12) {
                    SectionTitle("What you're promising")
                    ForEach(Array(promises.enumerated()), id: \.element.id) { i, c in
                        HStack(spacing: 16) {
                            Image(systemName: c.symbolName).font(.title3).foregroundStyle(Color.ember).frame(width: 30)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(c.title).font(.headline)
                                Text([c.phases.last { $0.schedule != nil }?.schedule?.label, c.detail].compactMap { $0 }.joined(separator: ". ")).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .card()
                        .opacity(i < shown ? 1 : 0).offset(y: i < shown ? 0 : 16)
                    }
                }
                Text("Miss one and we carry on. Miss often and I'll change the plan.").foregroundStyle(.secondary).padding(.horizontal, 4)
            }
            .padding(24)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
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
                .font(.headline).foregroundStyle(.secondary).frame(minHeight: 44)
            }
            .padding(.horizontal, 24).padding(.vertical, 12).background(.bar)
        }
        .background(Color.canvas.ignoresSafeArea())
        .task {
            for i in 0...promises.count {
                withAnimation(.smooth(duration: 0.5)) { shown = i }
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
