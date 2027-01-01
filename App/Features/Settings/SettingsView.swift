import SwiftUI

struct SettingsView: View {
    @Environment(\.dynamicTypeSize) private var type
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var problem: String?
    @State private var confirmLeave = false
    @State private var picking: Picking?
    @State private var showLicence = false

    private struct Picking: Identifiable { let id: String }

    var body: some View {
        ScrollViewReader { reader in ScrollView {
            VStack(alignment: .leading, spacing: Space.xxl) {
                ScreenTitle(title: "Settings", beside: true) { CloseButton() }
                if app.store.isDemo { demo }
                target
                if !app.store.pickable.isEmpty { cloths }
                coach
                PlatesSettings()
                HandsFreeSettings()
                sounds
                connected
                Memories()
                if app.store.profile.committed, app.store.activeSession == nil, !app.store.commitments.isEmpty {
                    Button("Show me around") { dismiss(); app.startTour() }.buttonStyle(.quiet).accessibilityIdentifier("show-around")
                }
                if !app.store.isDemo { AccountSettings() }
                Button("Licenses") { showLicence = true }.buttonStyle(.plain).font(.ui(.footnote)).foregroundStyle(.inkSoft).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
            }
            .padding(.horizontal, Space.page).padding(.top, Space.xl).padding(.bottom, Space.xxl)
        }
        .scrollDismissesKeyboard(.interactively)
        // What went wrong is written under the list, which can be just out of sight.
        .onChange(of: problem) { if problem != nil { withAnimation { reader.scrollTo("problem") } } }
        }
        .onCanvas().toggleStyle(InkSwitch())
        .sheet(isPresented: $showLicence) {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    ScreenTitle(title: "Licenses", beside: true) { CloseButton() }
                    licence("Gabarito, the letters", Bundle.main.url(forResource: "OFL", withExtension: "txt"))
                    licence("Kokoro 82M, the coach's voice", Kokoro.folder.appending(path: "ANE/LICENSE"), "By hexgrad, with its voice Fenrir, changed to Core ML by laishere and FluidInference. How words sound comes from hexgrad's Misaki dictionary, and from a small model by Peter Reid for words that aren't in it. All of it has this license.")
                    licence("Phonon 31M, the coach's second voice", Phonon.folder.appending(path: "LICENSE"), "By Gradium, with its voices Russell, Harper, Maeve, Hadley and Toby, changed to Core ML by FluidInference and set to a calmer pace for Nines. It builds on Kyutai's Pocket TTS and Mimi.")
                }
                .padding(.horizontal, Space.page).padding(.vertical, Space.xl)
            }
            .onCanvas()
        }
        .sheet(item: $picking) { p in ClothPicker(ids: [p.id]) { picking = nil } }
        .question("Leave the demo?", isPresented: $confirmLeave, message: "The sample data goes away. You can sign in for your own coach next.", stay: "Stay",
                  answers: [Answer("Leave") { dismiss(); app.leave() }])
    }

    private func licence(_ name: String, _ file: URL?, _ about: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            SectionTitle(name)
            if let about { Text(about) }
            Text(file.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "").font(.ui(.footnote)).textSelection(.enabled)
        }
    }

    private var demo: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text("You're in the demo. Everything here is sample data.")
            Button("Leave the demo") { confirmLeave = true }.buttonStyle(QuietButton(height: 50))
        }
        .card()
    }

    // MARK: Target

    private var target: some View {
        let now = app.store.profile.reliabilityTarget
        return VStack(alignment: .leading, spacing: Space.l) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .lastTextBaseline, spacing: Space.l) { NinesText(rate: now); Spacer(minLength: 0); Text(room).multilineTextAlignment(.trailing).frame(maxWidth: 170, alignment: .trailing) }
                VStack(alignment: .leading) { NinesText(rate: now, size: 60); Text(room) }
            }
            .font(.ui(.subheadline)).foregroundStyle(.inkSoft)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.s), count: type >= .accessibility1 ? 3 : targets.count > 6 ? 4 : 6), spacing: Space.s) {
                ForEach(targets, id: \.self) { t in
                    let on = abs(t - now) < 0.0001
                    Button { app.store.updateProfile { $0.reliabilityTarget = t }; Haptics.tick() } label: {
                        Text(String(Fmt.precise(t).dropLast())).display(18, .bold).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6).foregroundStyle(on ? .canvas : .ink)
                            .frame(maxWidth: .infinity, minHeight: 48).background(on ? Color.ink : .raised, in: .corner(.button))
                    }
                    .buttonStyle(.plain).accessibilityLabel(Fmt.precise(t)).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }

    private var room: String { "Your target. " + Self.room(due: (1...7).reduce(0) { $0 + app.store.pieces(on: Day.today.adding($1 - 1)).count }, target: app.store.profile.reliabilityTarget) }

    static func room(due: Int, target: Double) -> String {
        let n = Int((Double(due) * (1 - target)).rounded())
        return n == 0 ? "Room for less than one miss a week." : "Room for about \(n) miss\(n == 1 ? "" : "es") a week."
    }

    private var targets: [Double] {
        let usual = [0.7, 0.8, 0.85, 0.9, 0.95, 0.99], now = app.store.profile.reliabilityTarget
        return usual.contains { abs($0 - now) < 0.0001 } ? usual : (usual + [now]).sorted()
    }

    // MARK: Cloths

    private var cloths: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            SectionTitle("Your cloths")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: type >= .accessibility1 ? 2 : 3), spacing: 0) {
                ForEach(app.store.pickable) { c in
                    let cloth = c.cloth ?? .teal
                    Button { picking = .init(id: c.id) } label: {
                        ZStack(alignment: .bottomLeading) {
                            GeometryReader { g in ClothPiece(outline: .init(CGRect(x: 0, y: 0, width: 1, height: 1), in: g.size), cloth: cloth, sewn: .kept) }
                            Text(c.title.label()).display(17).foregroundStyle(cloth.ink).lineLimit(3).minimumScaleFactor(0.6).multilineTextAlignment(.leading).padding(14)
                        }
                        .frame(minHeight: 92).contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityLabel(c.title.label()).accessibilityValue(cloth.rawValue).accessibilityHint("Changes its cloth").accessibilityIdentifier("cloth-\(c.id)")
                }
            }
        }
    }

    // MARK: Rows

    private var coach: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            SectionTitle("Coach")
            Rows {
                Toggle("Texts you first", isOn: pref(\.proactive))
                MenuRow("Thinks", pref(\.effort), [("low", "Quick"), ("medium", "Balanced"), ("high", "Deep, costs more")])
            }
            if app.store.prefs.proactive, !app.store.prefs.notifications { Text("Notifications are off, so its texts wait in the chat until you open the app.").font(.ui(.footnote)).foregroundStyle(.inkSoft) }
        }
    }

    private var sounds: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            SectionTitle("Sounds")
            Rows {
                Toggle(isOn: Binding(get: { app.store.prefs.playsMessageSound }, set: { v in app.store.updatePrefs { $0.messageSound = v }; if v { Sound.message.play() } })) {
                    VStack(alignment: .leading, spacing: Space.hair) { Text("Message sound"); Text("When your coach texts you").font(.ui(.footnote)).foregroundStyle(.inkSoft) }
                }
                Toggle("Timer sounds", isOn: Binding(get: { app.store.prefs.sounds }, set: { v in app.store.updatePrefs { $0.sounds = v }; if v { Sound.timer.play() } }))
            }
        }
    }

    private var connected: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            SectionTitle("Connected")
            Rows {
                source("Apple Health", "Sleep, steps, workouts", on: app.store.prefs.healthConnected, demo: "Demo mode keeps away from your real Health data.") { problem = await app.connectHealth() }
                if app.store.prefs.healthConnected, app.health.canSaveWorkouts { Toggle("Save workouts to Health", isOn: pref(\.saveWorkoutsToHealth)) }
                source("Calendar", "So sessions fit your day", on: app.store.prefs.calendarConnected, demo: "Demo mode keeps away from your real calendar.") { if await !app.connectCalendar() { problem = "Calendar access is off. Turn it on in the Settings app." } }
                source("Notifications", nil, on: app.store.prefs.notifications, demo: nil) { if await !app.connectNotifications() { problem = Reminders.refused } }
            }
            if let problem, problem != Reminders.refused || !app.store.prefs.notifications {
                VStack(alignment: .leading, spacing: Space.m) {
                    Text(problem).font(.ui(.subheadline, .medium))
                    if problem == Reminders.refused { Link("Open iPhone Settings", destination: Reminders.settings).font(.ui(.subheadline, .semibold)).frame(minHeight: 44) }
                }
                .id("problem")
            }
            Text("Whoop, Oura, Garmin, scales and most apps can sync into Apple Health, and your coach reads them there.").font(.ui(.footnote)).foregroundStyle(.inkSoft)
        }
    }

    private func source(_ name: String, _ detail: String?, on: Bool, demo: String?, connect: @escaping () async -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: Space.hair) { Text(name); if let detail { Text(detail).font(.ui(.footnote)).foregroundStyle(.inkSoft) } }
            Spacer()
            if on { Text("On").foregroundStyle(.inkSoft) }
            else {
                small("Connect") { if app.store.isDemo, let demo { problem = demo } else { problem = nil; Task { await connect() } } }.accessibilityLabel("Connect \(name)")
            }
        }
    }

    private func small(_ title: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Text(title).font(.ui(.subheadline, .semibold)).foregroundStyle(.ink).padding(.horizontal, Space.m).frame(minHeight: 40).background(Color.raised, in: .corner(.button)).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(.plain)
    }

    private func pref<T>(_ k: WritableKeyPath<Prefs, T>) -> Binding<T> {
        Binding(get: { app.store.prefs[keyPath: k] }, set: { v in app.store.updatePrefs { $0[keyPath: k] = v } })
    }
}

/// Rows on a white card, with a hairline between each.
struct Rows<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(rows) { r in
                    if r.id != rows.first?.id { Rectangle().fill(Color.hairline).frame(height: 1) }
                    r.padding(.horizontal, Space.l).padding(.vertical, Space.xs).frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                }
            }
        }
        .background(Color.surface, in: .corner(.card)).clipShape(.corner(.card))
    }
}

/// What the coach remembers. Removing one leaves a way back for five seconds, in its place.
private struct Memories: View {
    @Environment(AppModel.self) private var app
    /// Facts just removed, and the one that came after each.
    @State private var removed: [Removed] = []

    struct Removed: Identifiable { let fact: Profile.Fact, before: String?; var id: String { fact.id } }

    /// Facts and gaps, in the order they were.
    private var rows: [(fact: Profile.Fact, gone: Bool)] {
        var out = app.store.profile.facts.map { (fact: $0, gone: false) }
        // Neighbours can both be gone, so place whichever has its next one in the list first.
        var left = removed
        while !left.isEmpty {
            let i = left.firstIndex { r in r.before == nil || out.contains { $0.fact.id == r.before } } ?? 0, r = left.remove(at: i)
            out.insert((r.fact, true), at: r.before.flatMap { b in out.firstIndex { $0.fact.id == b } } ?? out.count)
        }
        return out
    }

    var body: some View {
        let rows = rows
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: Space.m) {
                SectionTitle("What your coach remembers")
                Rows {
                    ForEach(rows, id: \.fact.id) { r in
                        if r.gone {
                            HStack { Text("Removed").foregroundStyle(.inkSoft); Spacer(); Button("Undo") { undo(r.fact.id) }.buttonStyle(.plain).font(.ui(.body, .semibold)).frame(minWidth: 60, minHeight: 44, alignment: .trailing).contentShape(.rect) }
                        } else {
                            SwipeAway { remove(r.fact) } content: {
                                HStack {
                                    Folded(r.fact.text, Limit.step, instead: r.fact.text.label())
                                    Spacer(minLength: Space.s)
                                    Button { remove(r.fact) } label: { Image(systemName: "xmark").font(.icon(14, .bold)).foregroundStyle(.inkSoft).frame(width: 44, height: 44, alignment: .trailing).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel("Forget \(r.fact.text.label(Limit.step))")
                                }
                            }
                        }
                    }
                }
            }
            .animation(.quick, value: rows.map { "\($0.fact.id)\($0.gone)" })
        }
    }

    private func remove(_ f: Profile.Fact) {
        let all = rows.map(\.fact), i = all.firstIndex { $0.id == f.id } ?? 0
        removed.append(.init(fact: f, before: i + 1 < all.count ? all[i + 1].id : nil))
        app.store.updateProfile { $0.facts.removeAll { $0.id == f.id } }
        Haptics.soft()
        Task { try? await Task.sleep(for: .seconds(5)); removed.removeAll { $0.id == f.id } }
    }

    private func undo(_ id: String) {
        // Everything still here, plus this one, in the order on screen.
        let back = rows.filter { !$0.gone || $0.fact.id == id }.map(\.fact)
        app.store.updateProfile { $0.facts = back }
        removed.removeAll { $0.id == id }
        Haptics.tick()
    }
}

private struct SwipeAway<Content: View>: View {
    let action: () -> Void
    @ViewBuilder var content: Content
    @State private var x: CGFloat = 0

    var body: some View {
        content.offset(x: x).opacity(1 + x / 260)
            .simultaneousGesture(DragGesture(minimumDistance: 24)
                .onChanged { g in if abs(g.translation.width) > abs(g.translation.height) { x = min(0, g.translation.width) } }
                .onEnded { g in if x < -110 { action() }; withAnimation(.quick) { x = 0 } })
    }
}
