import SwiftUI

/// Getting to know each other. It's a real conversation with the coach, given the whole screen.
struct InterviewView: View {
    @Environment(AppModel.self) private var app
    @State private var confirmLeave = false

    var body: some View {
        NavigationStack {
            ChatView()
                .toolbarVisibility(.hidden, for: .navigationBar)
                .safeAreaInset(edge: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 0) {
                            BackButton { confirmLeave = true }
                            Text("Your coach").display(28).lineLimit(1).minimumScaleFactor(0.6).accessibilityAddTraits(.isHeader)
                        }
                        if app.store.isDemo { DemoTag().padding(.bottom, Space.xs) }
                    }
                    .padding(.horizontal, Space.page).frame(maxWidth: .infinity, alignment: .leading).background(Color.canvas)
                }
                .question("Go back to the start?", isPresented: $confirmLeave, message: app.store.isDemo ? "The demo starts over next time." : "Your answers so far are kept for when you come back.", stay: "Keep going",
                          answers: [Answer("Go back") { app.leave() }])
                .onCanvas()
        }
    }
}

/// The first plan, laid out as something to agree to.
struct PlanReveal: View {
    @Environment(AppModel.self) private var app
    @State private var shown = 0
    @State private var picking = false
    @Environment(\.dynamicTypeSize) private var type

    private var promises: [Commitment] { app.store.commitments.filter { $0.phases.contains { $0.schedule != nil } } }

    var body: some View {
        if picking { ClothPicker(ids: app.store.pickable.map(\.id), done: commit).transition(.move(edge: .trailing)) } else { plan }
    }

    private func commit() {
        Haptics.success()
        if app.store.isDemo { DemoData.seedHistory(app.store) }
        app.store.updateProfile { $0.committed = true; $0.toured = false }
        app.startTour()
    }

    private var change: some View {
        Button("Change something first") {
            app.store.updateProfile { $0.committed = true }
            app.tab = .coach
        }
        .font(.ui(.headline)).foregroundStyle(.inkSoft).frame(minHeight: 44)
    }

    private var plan: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                if app.store.isDemo { DemoTag() }
                VStack(alignment: .leading, spacing: Space.s) {
                    Text("Your plan").font(.ui(.subheadline, .semibold)).foregroundStyle(.inkSoft)
                    Text((app.store.plan?.title ?? "").label()).display(34).fixedSize(horizontal: false, vertical: true)
                    Folded(app.store.plan?.summary ?? "", Limit.summary).font(.ui(.title3)).foregroundStyle(.inkSoft).fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: Space.m) {
                    SectionTitle("What you're promising")
                    ForEach(Array(promises.enumerated()), id: \.element.id) { i, c in
                        Patched(spacing: Space.l) {
                            Swatch(cloth: c.cloth ?? .teal, size: 40)
                        } words: {
                            VStack(alignment: .leading, spacing: Space.hair) {
                                Text(c.title.label()).font(.ui(.headline))
                                Text([c.phases.last { $0.schedule != nil }?.schedule?.label, c.detail?.glance(Limit.line)].compactMap { $0 }.joined(separator: ". ")).font(.ui(.subheadline)).foregroundStyle(.inkSoft)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).card()
                        .opacity(i < shown ? 1 : 0).offset(y: i < shown ? 0 : 16)
                    }
                }
                Text("Miss one and we carry on. Miss often and I'll change the plan.").foregroundStyle(.inkSoft)
                // Pinned, it would leave hardly any of the plan to see at the largest sizes.
                if type.isAccessibilitySize { change }
            }
            .padding(.horizontal, Space.page).padding(.vertical, Space.xl)
        }
        .clearTop().fades().safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: Space.s) {
                Button("I'm in") {
                    Haptics.tap()
                    withAnimation(.standard) { picking = true }
                }
                .buttonStyle(.primary)
                if !type.isAccessibilitySize { change }
            }
            .padding(.horizontal, Space.page).padding(.vertical, Space.m).pinned()
        }
        .onCanvas()
        .task {
            for i in 0...promises.count {
                withAnimation(.reveal) { shown = i }
                try? await Task.sleep(for: .milliseconds(160))
            }
        }
    }
}
