import Combine
import SwiftUI

@main
struct CoachApp: App {
    @State private var app: AppModel
    @Environment(\.scenePhase) private var phase

    init() {
        #if DEBUG
        DebugLaunch.prepare()
        #endif
        _app = State(initialValue: AppModel())
    }

    var body: some Scene {
        WindowGroup {
            RootView().environment(app).font(.ui(.body)).tint(.ink)
                #if DEBUG
                .task { await DebugLaunch.run(app); await DebugPort.run(app) }
                #endif
        }
        .onChange(of: phase) { _, p in
            if p == .active { Task { await app.wake() } }
            if p == .background { AppModel.scheduleBackgroundWake() }
        }
        .backgroundTask(.appRefresh(AppModel.backgroundTask)) {
            await AppModel.scheduleBackgroundWake()
            await app.wake(background: true)
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        ZStack {
            if app.mode == nil { WelcomeView().transition(.opacity) }
            else if !app.store.profile.onboarded { InterviewView().transition(.opacity) }
            else if app.store.isRevealing { PlanReveal().transition(.opacity) }
            else { MainView().transition(.opacity) }
        }
        .animation(.reveal, value: app.mode)
        .animation(.reveal, value: app.store.profile.onboarded)
        .animation(.reveal, value: app.store.isRevealing)
        .alert("Storage problem", isPresented: .constant(app.storageProblem != nil && app.mode != nil)) { } message: { Text(app.storageProblem ?? "") }
    }
}

struct MainView: View {
    @Environment(AppModel.self) private var app
    @State private var typing = false
    private let clock = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    var body: some View {
        @Bindable var app = app
        TabView(selection: $app.tab) {
            Tab(value: Screen.today) { place(TodayView()) }
            Tab(value: Screen.progress) { place(ProgressScreen()) }
            Tab(value: Screen.plan) { place(PlanView()) }
            Tab(value: Screen.coach) { place(CoachScreen()) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in withAnimation(.quick) { typing = true } }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in withAnimation(.quick) { typing = false } }
        .fullScreenCover(isPresented: $app.showSession) { SessionScreen() }
        .sheet(item: Binding(get: { app.showSession ? nil : app.sheet }, set: { app.sheet = $0 })) { SheetContent(sheet: $0) }
        .onReceive(clock) { _ in app.tick() }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let e = app.store.saveError { Text(e).font(.ui(.footnote)).padding(Space.s).frame(maxWidth: .infinity).background(Color.raised) }
        }
    }
}

private extension MainView {
    /// Insets don't reach through a TabView, so each place carries the bar itself.
    func place(_ screen: some View) -> some View {
        @Bindable var app = app
        return screen.toolbarVisibility(.hidden, for: .tabBar)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !typing {
                    VStack(spacing: Space.s) {
                        SessionBar()
                        TabBar(tab: $app.tab)
                    }
                    .padding(.top, Space.xs)
                }
            }
    }
}

struct SheetContent: View {
    let sheet: AppModel.Sheet
    var body: some View {
        switch sheet {
        case .settings: SettingsView()
        case .food: FoodSheet()
        case .formCheck(let e): FormCheckView(exercise: e)
        case .movement(let k): MovementView(movement: MovementLibrary.movement(k)!)
        case .sessionChat: SessionChat()
        }
    }
}

/// While a workout runs, a small bar above the tabs takes you back to it.
private struct SessionBar: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if let s = app.store.activeSession {
            Button { app.showSession = true } label: {
                HStack(spacing: Space.m) {
                    SmallCabin(cabin: s.cabin).frame(width: 34, height: 34)
                    Text(s.current?.exercise.name ?? "All sets done").display(17, .bold).lineLimit(1)
                    Spacer()
                    if let t = s.timer, t.pausedRemaining == nil, t.endsAt > .now {
                        Text(timerInterval: Date.now...t.endsAt, countsDown: true).multilineTextAlignment(.trailing).frame(width: 64, alignment: .trailing)
                    } else {
                        Text("\(s.doneCount) of \(s.totalCount)").foregroundStyle(.inkSoft)
                    }
                }
                .font(.ui(.subheadline, .semibold)).monospacedDigit().foregroundStyle(.ink)
                .padding(.leading, Space.s).padding(.trailing, Space.l).frame(minHeight: 50).background(Color.surface, in: .corner(.card)).shadow(color: .black.opacity(0.1), radius: 8, y: 3)
                .contentShape(.rect)
            }
            .buttonStyle(.plain).padding(.horizontal, Space.page).accessibilityLabel("Back to workout")
        }
    }
}
