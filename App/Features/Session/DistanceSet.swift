import SwiftUI

// MARK: - What was planned

/// The coach's words for how it should go. Not a button, and never a color of its own.
struct TargetTag: View {
    let text: String
    var color = Color.ink
    var body: some View {
        Text(text.label(Limit.target)).display(19, .bold).lineLimit(2).multilineTextAlignment(.center).foregroundStyle(color)
            .padding(.horizontal, 14).padding(.vertical, 6).frame(minHeight: 38)
            .overlay { RoundedRectangle(cornerRadius: 4).inset(by: 0.85).stroke(color, lineWidth: 1.7) }
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A distance, a time, or both, with the target beside or under them.
struct EffortTarget: View {
    @Environment(\.dynamicTypeSize) private var type
    let set: WorkSet

    var body: some View {
        let amounts = [set.distanceParts, set.timeParts].compactMap { $0 }, label = set.label.flatMap { $0.isEmpty ? nil : $0 }
        let under = amounts.count > 1 || (label?.count ?? 0) > 14 || type >= .accessibility1
        let layout = under ? AnyLayout(VStackLayout(spacing: Space.s)) : AnyLayout(HStackLayout(spacing: Space.m))
        layout {
            HStack(alignment: .top, spacing: Space.m) {
                ForEach(amounts.indices, id: \.self) { i in
                    VStack(spacing: 0) {
                        Text(amounts[i].0).display(amounts.count > 1 ? 58 : 76, .black).monospacedDigit().lineLimit(1).minimumScaleFactor(0.4).fixedSize(horizontal: false, vertical: true)
                        Text(amounts[i].1).font(.ui(amounts.count > 1 ? .subheadline : .callout)).foregroundStyle(.inkSoft).padding(.top, -8)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            if let label { TargetTag(text: label).frame(maxWidth: under ? nil : .infinity) }
            if let load = set.load { Text(load.capitalizedFirst).display(24).multilineTextAlignment(.center) }
        }
        .frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }
}

// MARK: - Counting up

/// One lap of the square is a minute, or the whole planned time. Nothing here looks like distance: the app doesn't know it.
struct CountUpView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var type
    let session: Session, step: Session.Step, timer: Session.SetTimer
    let minimise: () -> Void, showAll: () -> Void
    @AppStorage("countedUp") private var shown = 0
    @State private var hint = false

    private var cloth: Cloth { session.cloths[step.exercise.id] ?? .teal }

    var body: some View {
        let ink = cloth.ink, planned = step.set.seconds.map(Double.init)
        VStack(alignment: .leading, spacing: 0) {
            TopRow(ink: ink, minimise: minimise) { CabinTile(session: session, on: cloth, open: showAll) }.padding(.horizontal, -Space.page)
            Text(step.exercise.name.label()).display(34).lineLimit(2).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader).padding(.top, Space.m)
            Text(line.tied).lineLimit(3).padding(.top, Space.xs)
            Spacer(minLength: Space.m)
            TimelineView(.periodic(from: timer.startedAt, by: timer.isPaused ? 3600 : 0.25)) { t in
                let so = timer.elapsed(at: t.date), s = Int(so), lap = planned ?? 60
                ZStack {
                    // At the largest sizes there's room for the time or for the square, and the time is what they look for.
                    if type < .accessibility1 { StitchSquare(seconds: 60, passed: planned == nil ? so.truncatingRemainder(dividingBy: lap) : min(so / lap, 1) * 60, color: ink) }
                    VStack(spacing: Space.s) {
                        Text(Fmt.clock(s)).display(s >= 3600 ? 74 : 100, .black, tracking: 0).monospacedDigit().lineLimit(1).minimumScaleFactor(0.4)
                        // The word takes the target's place, at its height, so the time doesn't move.
                        if let l = step.set.label, !l.isEmpty { TargetTag(text: l, color: ink).opacity(timer.isPaused ? 0 : 1).overlay { if timer.isPaused { paused } } }
                        else { paused.opacity(timer.isPaused ? 1 : 0) }
                    }
                    .padding(type < .accessibility1 ? Space.xl : 0)
                }
                .accessibilityElement(children: .ignore).accessibilityLabel(timer.isPaused ? "Paused" : "Time so far").accessibilityValue(spoken(s)).accessibilityAddTraits(.updatesFrequently).accessibilityIdentifier("count-up")
            }
            .frame(maxWidth: 330).frame(maxWidth: .infinity)
            Spacer(minLength: Space.m)
            // All of it or none of it: with the largest text and a long name there's no room.
            if hint {
                ViewThatFits(in: .vertical) {
                    Text("Lock your phone if you like. It keeps counting.").font(.ui(.subheadline)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity).padding(.bottom, Space.l)
                    Color.clear.frame(height: 0)
                }
            }
            HStack(spacing: Space.m) {
                Button { try? app.store.updateSession { timer.isPaused ? $0.resumeTimer() : $0.pauseTimer() }; Haptics.tap() } label: { Image(systemName: timer.isPaused ? "play.fill" : "pause.fill") }
                    .buttonStyle(EdgeButton(ink: ink)).containerRelativeFrame(.horizontal) { w, _ in w * 0.29 }.accessibilityLabel(timer.isPaused ? "Resume" : "Pause")
                Button { app.mark(step.id, .done) } label: { Label("Done", systemImage: "checkmark") }.buttonStyle(OnCloth(cloth: cloth)).accessibilityIdentifier("count-done")
            }
            if app.handsFree.isOn { HandsFreeBar().padding(.vertical, Space.s).foregroundStyle(Color.ink) }
            else { HStack { Spacer(); HeadphonesButton() }.frame(minHeight: 48).padding(.top, Space.m).padding(.bottom, Space.s) }
        }
        .foregroundStyle(ink).padding(.horizontal, Space.page)
        .background(cloth.color.ignoresSafeArea())
        // Three times is enough to know it.
        .onAppear { if !hint, shown < 3 { hint = true; shown += 1 } }
    }

    private var paused: some View { Text("Paused").fixedSize().dynamicTypeSize(...DynamicTypeSize.accessibility1) }
    private var line: String {
        let amount = [step.set.meters.map { Fmt.distance($0, step.set.distanceUnit) }, step.set.seconds.map(Fmt.duration)].compactMap { $0 }.joined(separator: ", ")
        let place = step.exercise.sets.count > 1 ? "Set \(step.number) of \(step.exercise.sets.count), \(amount)" : amount
        // At the largest sizes the target needs the room more than the cue does.
        return [place, type >= .accessibility1 ? nil : step.hint.map { place.isEmpty ? $0 : $0.lowercasedFirst }].compactMap { $0 }.joined(separator: ", ")
    }
    private func spoken(_ s: Int) -> String {
        let units: Set<Duration.UnitsFormatStyle.Unit> = s < 3600 ? [.minutes, .seconds] : [.hours, .minutes]
        return Duration.seconds(s).formatted(.units(allowed: units, width: .wide))
    }
}

// MARK: - How far it really was

/// Plus or minus on a filled square, easy to see and to hit.
struct NudgeMark: View {
    let symbol: String
    var size: CGFloat = 52
    var body: some View { Image(systemName: symbol).font(.icon(20, .bold)).foregroundStyle(.ink).frame(width: size, height: size).background(Color.raised, in: .corner(.button)) }
}

struct HowFarView: View {
    @Environment(AppModel.self) private var app
    let session: Session, step: Session.Step
    /// For a set that isn't done yet: "Already did it".
    var isLate = false
    let close: () -> Void

    @State private var meters = 0.0
    @State private var typed = ""
    @State private var seconds = 0
    @State private var editsTime = false
    @State private var source: String?
    @State private var ready = false
    @State private var touched = false
    @State private var selection: TextSelection?
    @FocusState private var typing: Bool
    @Environment(\.dynamicTypeSize) private var type

    private var big: Bool { type >= .accessibility1 }

    private var cloth: Cloth { session.cloths[step.exercise.id] ?? .teal }
    private var unit: DistanceUnit { app.store.unit(of: step, in: session) }
    private var jump: Double { switch unit { case .km, .mi: (hasDistance ? 0.1 : 1) * unit.meters; case .m: 50; case .yd: 25 * unit.meters } }
    private var hasDistance: Bool { step.set.meters != nil }
    /// Only a time was planned. Their watch often knows the distance too, so there's room for it, but nobody has to fill it in.
    private var mayAdd: Bool { !hasDistance && Sport.goesFar(step.exercise.sport) }
    /// Until Save, the piece they're asked about is still open.
    private var cabin: LogCabin {
        guard !isLate, session.howFar == step.id else { return session.cabin }
        var s = session
        s.mark(step.id, .pending)
        return s.cabin
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                TopRow(ink: cloth.ink, name: "Close", minimise: back) { SmallCabin(cabin: cabin, on: cloth).frame(width: 52, height: 52).padding(Space.xs).background(Color.surface, in: .corner(.button)).accessibilityHidden(true) }.padding(.horizontal, -Space.page)
                VStack(alignment: .leading, spacing: Space.xs) {
                    // The question under it needs the room more at the largest sizes.
                    Text(step.exercise.name.label()).display(34, most: big ? 40 : .infinity).lineLimit(big ? 1 : 2).minimumScaleFactor(0.6)
                    if !isLate, let t = step.set.actualSeconds { Text("Done in \(Fmt.clock(t))").lineLimit(big ? 1 : nil).minimumScaleFactor(0.6) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(cloth.ink).padding(.horizontal, Space.page).padding(.bottom, Space.l)
            sheet
        }
        .background(cloth.color.ignoresSafeArea())
        .task { await fill() }
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }

    private var sheet: some View {
        ScrollView {
            VStack(spacing: big ? Space.m : Space.xl) {
                Text(hasDistance ? "How far did you go?" : "How long was it?").display(28, most: big ? 34 : .infinity).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
                if !hasDistance { time }
                if hasDistance || mayAdd {
                    VStack(spacing: big ? Space.xs : Space.xl) {
                        if mayAdd { Text("How far?").display(28).frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader) }
                        VStack(spacing: Space.xs) {
                            HStack(spacing: Space.m) {
                                nudge("minus", "Less", -jump)
                                TextField("", text: $typed, selection: $selection, prompt: Text("0").foregroundStyle(.inkSoft.opacity(0.6))).display(big ? 56 : 84, .black).monospacedDigit().multilineTextAlignment(.center).keyboardType(.decimalPad).focused($typing).minimumScaleFactor(0.4)
                                    .accessibilityLabel("Distance in \(unit.rawValue)").accessibilityIdentifier("how-far")
                                    // Typing replaces the number, wherever they tapped it.
                                    .onChange(of: typing) { _, now in if now, !typed.isEmpty { selection = .init(range: typed.startIndex..<typed.endIndex) } }
                                    .onChange(of: typed) { _, t in if typing { meters = Self.number(t) * unit.meters; touched = true; source = nil } }
                                nudge("plus", "More", jump)
                            }
                            Text(source.map { "\(unit.rawValue), from \($0)" } ?? (mayAdd && meters <= 0 ? "\(unit.rawValue), if you know it" : "\(unit.rawValue), tap to type")).font(.ui(.subheadline)).foregroundStyle(.inkSoft)
                        }
                    }
                    if let m = step.set.meters {
                        FlowLayout {
                            Button("All \(Fmt.distance(m, unit))") { set(m) }.buttonStyle(Chip())
                            Button("Not sure") { save(nil) }.buttonStyle(Chip()).accessibilityIdentifier("not-sure")
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if hasDistance { time }
            }
            .padding(.horizontal, Space.page).padding(.vertical, big ? Space.l : Space.xl)
        }
        .scrollBounceBehavior(.basedOnSize).scrollDismissesKeyboard(.interactively)
        .fades(height: 12).safeAreaInset(edge: .bottom, spacing: 0) {
            Button("Save") { save(meters > 0 ? meters : nil) }.buttonStyle(.cloth(cloth)).disabled(hasDistance ? meters <= 0 : seconds <= 0).padding(.horizontal, Space.page).padding(.vertical, Space.s).pinned().accessibilityIdentifier("save-effort")
        }
        .foregroundStyle(Color.ink)
        .background(Color.canvas, in: UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous))
        .ignoresSafeArea(.container, edges: .bottom)
    }

    private var time: some View {
                VStack(spacing: Space.m) {
                    Button { typing = false; withAnimation(.quick) { editsTime.toggle() } } label: { LabelRow("Time") { Text(seconds > 0 ? Fmt.clock(seconds) : "Add it").display(19, .bold).monospacedDigit() }.contentShape(.rect) }.buttonStyle(.plain).frame(minHeight: 32).accessibilityIdentifier("effort-time")
                    if editsTime { TimeWheels(seconds: $seconds).onChange(of: seconds) { touched = true } }
                    if let p = Pace.text(step.exercise.sport, meters: meters, seconds: Double(seconds), home: app.store.home(for: step.exercise.sport, in: session), unit: unit) {
                        Divider()
                        LabelRow(Sport.same(step.exercise.sport ?? "", "cycling") ? "Speed" : "Pace") { Text(p).display(19, .bold).monospacedDigit().foregroundStyle(.inkSoft) }.accessibilityElement(children: .combine)
                    }
                }
                .padding(Space.l).background(Color.surface, in: .corner(.card))
    }

    private struct Chip: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.font(.ui(.body, .semibold)).padding(.horizontal, Space.l).frame(minHeight: 48).background(Color.surface, in: .corner(.button)).opacity(configuration.isPressed ? 0.7 : 1)
        }
    }

    private func nudge(_ symbol: String, _ label: String, _ by: Double) -> some View {
        Button { Haptics.tick(); set(max(0, ((meters + by) / jump).rounded() * jump)) } label: { NudgeMark(symbol: symbol, size: 64) }
            .buttonStyle(.plain).buttonRepeatBehavior(.enabled).accessibilityLabel(label)
    }

    private func set(_ m: Double) { typing = false; meters = m; typed = m > 0 || hasDistance ? Fmt.plain(m / unit.meters) : ""; touched = true; source = nil }
    /// Zero when it's empty or not a number, and then there's nothing to save.
    static func number(_ typed: String) -> Double {
        guard let v = Double(typed.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")), v.isFinite, v > 0 else { return 0 }
        return v
    }

    private func fill() async {
        guard !ready else { return }
        ready = true
        let known = step.set.actualMeters ?? step.set.meters ?? 0
        meters = known; typed = known > 0 || hasDistance ? Fmt.plain(known / unit.meters) : ""
        seconds = step.set.actualSeconds ?? step.set.seconds ?? 0
        // Their watch may know better.
        guard let sport = step.exercise.sport, let e = await app.recorded(sport, for: session, late: isLate), !touched else { return }
        if hasDistance || mayAdd, let m = e.meters { meters = m; typed = Fmt.plain(m / unit.meters); source = e.source }
        seconds = Int(e.seconds.rounded())
    }

    private func save(_ m: Double?) {
        let took = seconds > 0 ? seconds : nil
        try? app.store.updateSession { s in
            if isLate { s.mark(step.id, .done, seconds: took) }
            s.setEffort(step.id, meters: m, unit: unit, seconds: took)
        }
        Haptics.success()
        close()
    }
    /// Closing keeps what Done already logged.
    private func back() { if !isLate { try? app.store.updateSession { $0.howFar = nil } }; close() }
}

private struct TimeWheels: View {
    @Binding var seconds: Int
    var body: some View {
        HStack(spacing: 0) {
            wheel("hours", 0..<24, seconds / 3600) { seconds = $0 * 3600 + seconds % 3600 }
            wheel("min", 0..<60, seconds / 60 % 60) { seconds = seconds / 3600 * 3600 + $0 * 60 + seconds % 60 }
            wheel("s", 0..<60, seconds % 60) { seconds = seconds / 60 * 60 + $0 }
        }
        .frame(height: 130)
    }
    private func wheel(_ unit: String, _ r: Range<Int>, _ now: Int, _ set: @escaping (Int) -> Void) -> some View {
        Picker(unit, selection: Binding(get: { now }, set: set)) { ForEach(r, id: \.self) { Text("\($0) \(unit)").tag($0) } }.pickerStyle(.wheel)
    }
}

private struct LabelRow<Value: View>: View {
    let label: String
    @ViewBuilder var value: Value
    init(_ label: String, @ViewBuilder value: () -> Value) { self.label = label; self.value = value() }
    var body: some View { HStack(alignment: .firstTextBaseline) { Text(label); Spacer(minLength: Space.m); value } }
}
