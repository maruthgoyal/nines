import AVFoundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct CoachScreen: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        ChatView()
            .safeAreaInset(edge: .top, spacing: 0) {
                ScreenTitle(title: "Coach", beside: true) {
                    Button { app.sheet = .settings } label: { Image(systemName: "slider.horizontal.3").font(.icon(22, .medium)).frame(width: 44, height: 44, alignment: .trailing).contentShape(.rect) }
                        .buttonStyle(.plain).accessibilityLabel("Settings")
                }
                .padding(.horizontal, Space.page).padding(.vertical, Space.xs).background(Color.canvas)
            }
            .onCanvas()
    }
}

/// The coach, over a workout. Same conversation, half the height.
struct SessionChat: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            // A solid header, so messages end at it instead of showing through cut in half.
            VStack(spacing: 0) {
                HStack {
                    Text("Coach").display(28).accessibilityAddTraits(.isHeader)
                    Spacer()
                    CloseButton()
                }
                .padding(.horizontal, Space.page).padding(.top, Space.l).background(Color.canvas)
                ChatView(compact: true).clipped()
            }
            .background(Color.canvas).toolbarVisibility(.hidden, for: .navigationBar)
        }
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible).presentationBackground(Color.canvas)
    }
}

/// Where the coach's words start: past its mark.
private func gutter(_ type: DynamicTypeSize) -> CGFloat { type.isAccessibilitySize ? 0 : 34 + Space.s }

struct ChatView: View {
    @Environment(AppModel.self) private var app
    /// In a workout: only recent messages, plus quick phrases.
    var compact = false
    /// The first message shown. It stays put as the chat grows, since rows leaving at the top would move everything below.
    @State private var first: Int?
    /// At the bottom, the chat follows new text. Once they've scrolled up, nothing moves under them.
    @State private var following = true
    @State private var position = ScrollPosition(edge: .bottom)
    @Environment(\.dynamicTypeSize) private var type

    private func greeting(mark: Bool, ideas: Int = 3) -> some View {
        VStack(spacing: Space.l) {
            if mark { CoachMark(size: 96) }
            Text("What's on your mind?").display(28).multilineTextAlignment(.center).padding(.bottom, Space.s)
            ForEach(["What should I do today?", "I'm wiped out", "Change something in my plan"].prefix(ideas), id: \.self) { p in Chip(p) { app.coach.send(p) } }
        }
        .padding(.horizontal, Space.page).padding(.vertical, Space.s).frame(maxWidth: .infinity)
    }

    var body: some View {
        let all = app.store.chat, writing = app.coach.writing, from = start(all.count), messages = Array(all[from...]) + writing
        // Which cards to show at the bottom waits until the coach is done; this is only the line that says it's busy.
        let busy = app.coach.isWorking && (writing.isEmpty || app.coach.status != nil)
        let nearlyOut = !compact && !busy && !all.isEmpty && !app.store.isDemo && app.coach.failure == nil && app.cloud.me?.isNearlyOut == true
        ScrollView {
            // Not lazy: guessed row heights left the chat blank for a moment after sending. Only recent messages are shown instead.
            VStack(alignment: .leading, spacing: 0) {
                if !compact, from > 0 {
                    Button("Earlier messages") { first = max(0, from - 80) }.font(.ui(.subheadline, .semibold)).foregroundStyle(.inkSoft).frame(maxWidth: .infinity, minHeight: 44)
                }
                ForEach(Array(messages.enumerated()), id: \.element.id) { i, m in
                    let before = i > 0 ? messages[i - 1] : nil, after = i + 1 < messages.count ? messages[i + 1] : nil
                    seam(m, before)
                    MessageRow(message: m, last: !(after?.role == .coach && after?.text.isEmpty == false && Day(containing: after!.at) == Day(containing: m.at)), writing: !busy && m.id == writing.last?.id)
                        .padding(.top, before == nil ? 0 : before!.role == m.role ? Space.xs : Space.s)
                }
                if busy { Working(status: app.coach.status ?? "Thinking").padding(.top, messages.last?.role == .coach ? Space.xs : Space.s) }
                if let f = app.coach.failure {
                    VStack(alignment: .leading, spacing: Space.m) {
                        Text(f)
                        switch app.coach.fix {
                        case .plan: Button("See plans") { app.sheet = .plans }.buttonStyle(SolidButton(height: 46)).fixedSize()
                        case .signIn, .consent: Button("Sign in") { app.sheet = .signIn }.buttonStyle(SolidButton(height: 46)).fixedSize()
                        case nil: EmptyView()
                        }
                        Button("Try again") { app.coach.retry() }.buttonStyle(SolidButton(height: 46)).fixedSize()
                    }
                    .padding(Space.l).background(Color.raised, in: .corner(.bubble))
                    .overlay { RoundedRectangle(cornerRadius: Corner.bubble.rawValue).inset(by: 1).stroke(Color.ink.opacity(0.75), style: Stroke.admit) }
                    .frame(maxWidth: type.isAccessibilitySize ? .infinity : 280, alignment: .leading).padding(.leading, gutter(type)).padding(.top, Space.s)
                } else if nearlyOut, let me = app.cloud.me {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("You've used \(Int(me.usage.used * 100))% of your free trial.").font(.ui(.footnote)).foregroundStyle(.inkSoft)
                        Button("See plans") { app.sheet = .plans }.font(.ui(.footnote, .semibold)).foregroundStyle(.ink).frame(minHeight: 44).buttonStyle(.plain)
                    }
                    .padding(.leading, gutter(type)).padding(.top, Space.m)
                }
            }
            // Without messages it would be no wider than nothing, and so would the greeting over it.
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Space.page).padding(.vertical, Space.m)
        }
        .clearTop()
        .onAppear { first = start(all.count) }
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .defaultScrollAnchor(following ? .bottom : .top, for: .sizeChanges)
        .defaultScrollAnchor(.top, for: .alignment)
        // Only their own finger changes this. New text makes the chat longer too, and that isn't scrolling up.
        .onScrollPhaseChange { _, phase, now in
            let g = now.geometry
            switch phase {
            case .interacting: following = false
            case .idle: following = g.contentOffset.y + g.containerSize.height - g.contentInsets.bottom > g.contentSize.height - 60
            default: break
            }
        }
        .onChange(of: all.last { $0.role == .user }?.id) {
            // Already there, it follows by itself.
            guard !following else { return }
            following = true
            position.scrollTo(edge: .bottom)
        }
        // It comes after the reply, and with the keyboard up the chat wouldn't move for it.
        .onChange(of: nearlyOut) { if nearlyOut, following { position.scrollTo(edge: .bottom) } }
        // It takes the place of the answers they tapped, and "Try again" would stay behind the message box.
        .onChange(of: app.coach.failure) { if app.coach.failure != nil, following { position.scrollTo(edge: .bottom) } }
        // Each reply uses some of the trial, and they should hear about it before it's gone.
        .onChange(of: app.coach.isWorking) { _, working in
            if !working, !app.store.isDemo, !app.cloud.isExpired, app.cloud.me?.plan.isPaid == false { Task { try? await app.cloud.refresh() } }
        }
        // Outside the chat's own scrolling, or this would open at its end as well.
        .overlay {
            if all.isEmpty, !compact, !app.coach.isWorking, app.coach.failure == nil {
                // The keyboard takes half of a small phone, and large text the rest of it.
                ViewThatFits(in: .vertical) {
                    greeting(mark: true)
                    greeting(mark: false)
                    // Room for one whole suggestion, so the others are a scroll away. Without it, a cut one is worse than none.
                    greeting(mark: false, ideas: 1).hidden().frame(maxHeight: .infinity).overlay { ScrollView { greeting(mark: false) } }
                    greeting(mark: false, ideas: 0).frame(maxHeight: .infinity)
                    ScrollView { greeting(mark: false, ideas: 0) }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        // Dragging only works down through the keyboard, so a tap anywhere puts it away too.
        .simultaneousGesture(TapGesture().onEnded { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) })
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: Space.s) {
                if compact { QuickPhrases().disabled(app.coach.isWorking).opacity(app.coach.isWorking ? 0.4 : 1) }
                if let q = app.store.openQuestion, let question = q.question, !question.options.isEmpty, !app.coach.isWorking {
                    let answers = Answers(question: question)
                    // Huge text would push the question itself off the screen, so the choices scroll.
                    Group { if type.isAccessibilitySize { ViewThatFits(in: .vertical) { answers; ScrollView { answers }.fades(height: 12) }.frame(maxHeight: 290) } else { answers } }.id(q.id).transition(.move(edge: .bottom).combined(with: .opacity))
                }
                Composer(compact: compact)
            }
            .padding(.top, Space.s).animation(.quick, value: app.coach.isWorking)
            // Keeps scraps of text from showing between the message box and the bars below it.
            .background {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.canvas.opacity(0), .canvas], startPoint: .top, endPoint: .bottom).frame(height: 12)
                    Color.canvas
                }
                .padding(.top, -12).ignoresSafeArea(edges: .bottom).allowsHitTesting(false)
            }
        }
    }

    private func start(_ count: Int) -> Int {
        if let first, first < count { return first }
        return max(0, count - (compact ? 14 : 80))
    }

    /// Each day opens with a strip of its cloth. Later gaps in the same day only show the time.
    @ViewBuilder private func seam(_ m: ChatMessage, _ before: ChatMessage?) -> some View {
        let day = Day(containing: m.at)
        if before == nil || Day(containing: before!.at) != day {
            DaySeam(day: day, at: m.at).padding(.top, before == nil ? 0 : Space.xl).padding(.bottom, Space.m)
        } else if m.at.timeIntervalSince(before!.at) > 3600 {
            Text(m.at.formatted(date: .omitted, time: .shortened)).font(.ui(.footnote, .semibold)).foregroundStyle(.inkSoft).padding(.top, Space.l).padding(.bottom, Space.s)
        }
    }
}

private struct DaySeam: View {
    @Environment(AppModel.self) private var app
    let day: Day, at: Date

    var body: some View {
        let p = app.store.pieces(on: day), inQuilt = Day.today.days(until: day) > -28
        VStack(alignment: .leading, spacing: Space.s) {
            if !p.isEmpty {
                Button { app.quiltDay = day; app.sheet = nil; app.showSession = false; app.tab = .progress } label: {
                    Canvas { g, s in
                        let w = s.width / CGFloat(p.count)
                        for (i, x) in p.enumerated() { g.sew(.init(CGRect(x: 0, y: 0, width: 1, height: 1), in: CGSize(width: w - 1, height: s.height)).moved(x: CGFloat(i) * w, y: 0), x.cloth, Sewn(x.outcome), seam: 0) }
                    }
                    .frame(height: 14).background(day < .today ? Color.batting : .clear).contentShape(.rect.inset(by: -12))
                }
                .buttonStyle(.plain).disabled(!inQuilt)
                .accessibilityLabel("\(day.friendly) in the quilt").accessibilityValue(p.map { "\($0.commitment.title), \($0.outcome.spoken)" }.joined(separator: ". "))
            }
            Text("\(day.friendly), \(at.formatted(date: .omitted, time: .shortened))").font(.ui(.footnote, .semibold)).foregroundStyle(.inkSoft)
        }
    }
}

private struct QuickPhrases: View {
    @Environment(AppModel.self) private var app
    private let phrases = ["Swap this one", "Something hurts", "Short on time", "Too easy", "Too heavy"]

    var body: some View {
        ScrollView(.horizontal) {
            HStack { ForEach(phrases, id: \.self) { p in Chip(p) { app.coach.send(p) } } }.padding(.horizontal, Space.page)
        }
        .scrollIndicators(.hidden)
    }
}

/// Something to say with one tap.
struct Chip: View {
    let title: String
    var selected = false
    let action: () -> Void
    init(_ title: String, selected: Bool = false, action: @escaping () -> Void) { self.title = title; self.selected = selected; self.action = action }

    var body: some View {
        Button(action: action) {
            Text(title).font(.ui(.callout, .semibold)).foregroundStyle(selected ? Color.canvas : .ink).multilineTextAlignment(.leading)
                .padding(.horizontal, Space.l).padding(.vertical, Space.s).frame(minHeight: 46)
                .background(selected ? Color.ink : .surface, in: .corner(.button))
        }
        .buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct Answers: View {
    @Environment(AppModel.self) private var app
    let question: ChatMessage.Question
    @State private var picked: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            FlowLayout {
                ForEach(question.options, id: \.self) { o in
                    Chip(o, selected: picked.contains(o)) {
                        Haptics.soft()
                        guard question.multiple else { return app.coach.send(o) }
                        if let i = picked.firstIndex(of: o) { picked.remove(at: i) } else { picked.append(o) }
                    }
                }
            }
            if question.multiple {
                // Nothing to send until something is picked.
                if !picked.isEmpty { Button("Send") { app.coach.send(picked.joined(separator: ", ")) }.buttonStyle(SolidButton(height: 50)) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Space.page)
    }
}

/// The mark sews itself together while the coach thinks.
/// What the coach is busy with, when it isn't writing.
private struct Working: View {
    let status: String

    var body: some View {
        HStack(spacing: Space.s) {
            BusyMark()
            // As tall as a one-line text, so nothing moves when the text takes its place.
            ZStack(alignment: .leading) {
                Text(verbatim: " ").padding(.vertical, 9).accessibilityHidden(true)
                Text(status).font(.ui(.subheadline, .medium)).foregroundStyle(.inkSoft)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The coach's mark, being sewn over and over.
private struct BusyMark: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Tests hold it still, since they wait for the screen to come to rest before every step.
    private var still: Bool {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "still") { return true }
        #endif
        return reduceMotion
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: still ? 60 : 0.18)) { t in
            CoachMark(sewn: still ? 9 : Int(t.date.timeIntervalSinceReferenceDate / 0.18) % 10)
        }
    }
}

struct Bubble: View {
    let text: String
    let mine: Bool
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        Text(mine ? text : text.tied).foregroundStyle(mine ? Color.canvas : .ink).textSelection(.enabled).accessibilityLabel(mine ? "You: \(text)" : text)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(mine ? Color.ink : .surface, in: .corner(.bubble))
            .frame(maxWidth: type.isAccessibilitySize ? .infinity : 280, alignment: mine ? .trailing : .leading)
            .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }
}

private struct MessageRow: View {
    @Environment(AppModel.self) private var app
    let message: ChatMessage
    /// The last text of a run carries the coach's mark.
    let last: Bool
    /// Still being written: the mark moves instead of a separate line below, which would jump when it goes.
    var writing = false
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        switch message.role {
        case .activity:
            HStack(spacing: Space.s) {
                if let id = message.commitmentID, let c = app.store.commitment(id) { Swatch(cloth: c.cloth ?? .teal, size: 20) }
                else { Image(systemName: "checkmark").font(.icon(13, .bold)).frame(width: 20, height: 20) }
                Text(message.text).font(.ui(.subheadline, .medium))
            }
            .foregroundStyle(.inkSoft).frame(minHeight: 28).padding(.leading, gutter(type)).accessibilityElement(children: .combine)
        case .notice:
            Text(message.text).font(.ui(.subheadline)).foregroundStyle(.inkSoft).padding(Space.m).background(Color.raised, in: .corner(.bubble)).padding(.leading, gutter(type))
        case .user:
            VStack(alignment: .trailing, spacing: Space.xs) {
                // A form check sends up to 12 frames, which would bury the conversation at full size.
                if message.attachments.count > 2 {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(64), spacing: Space.xs), count: 4), spacing: Space.xs) {
                        ForEach(message.attachments.filter { $0.kind == .image }) { AttachmentThumb(attachment: $0, size: 64) }
                    }
                    .fixedSize()
                    ForEach(message.attachments.filter { $0.kind != .image }) { AttachmentThumb(attachment: $0) }
                } else {
                    ForEach(message.attachments) { AttachmentThumb(attachment: $0) }
                }
                if !message.text.isEmpty { Bubble(text: message.text, mine: true) }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        case .coach:
            VStack(alignment: .leading, spacing: Space.xs) {
                if !message.text.isEmpty {
                    let mark = Group { if writing { BusyMark() } else { CoachMark() } }.accessibilityHidden(true)
                    if type.isAccessibilitySize {
                        // Beside large words it would leave room for one or two a line.
                        if last { mark }
                        Bubble(text: message.text, mine: false)
                    } else {
                        HStack(alignment: .bottom, spacing: Space.s) {
                            if last { mark } else { Color.clear.frame(width: 34, height: 1) }
                            Bubble(text: message.text, mine: false)
                        }
                    }
                }
                Group {
                    if let l = message.link { LinkCard(message: message, link: l) }
                    if let s = message.sources { sources(s) }
                }
                .padding(.leading, gutter(type))
            }
        }
    }

    private func sources(_ s: [ChatMessage.Source]) -> some View {
        ScrollView(.horizontal) {
            HStack {
                ForEach(s.prefix(6), id: \.self) { s in
                    if let u = URL(string: s.url), ["http", "https"].contains(u.scheme) {
                        Link(destination: u) { Text(u.host()?.replacingOccurrences(of: "www.", with: "") ?? s.title).font(.ui(.caption, .medium)).padding(.horizontal, Space.m).frame(minHeight: 32).background(Color.raised, in: .capsule) }
                    }
                }
            }
        }
        .scrollIndicators(.hidden).foregroundStyle(.inkSoft).accessibilityLabel("Sources")
    }
}

struct AttachmentThumb: View {
    let attachment: Attachment
    var size: CGFloat = 180
    @State private var image: UIImage?

    var body: some View {
        Group {
            if attachment.kind == .image {
                Color.raised.overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }
                    .frame(width: size, height: size).clipShape(.corner(size > 100 ? .bubble : .button))
                    .task { if image == nil { image = await UIImage(contentsOfFile: AttachmentFiles.url(attachment.id).path)?.byPreparingThumbnail(ofSize: CGSize(width: size * 3, height: size * 3)) } }
                    .accessibilityLabel(attachment.name)
            } else {
                Label(attachment.name, systemImage: attachment.kind == .pdf ? "doc.richtext" : "doc.text").font(.ui(.subheadline, .medium)).lineLimit(1)
                    .padding(.horizontal, Space.l).frame(minHeight: 48).background(Color.raised, in: .corner(.card))
            }
        }
    }
}

private struct LinkCard: View {
    @Environment(AppModel.self) private var app
    let message: ChatMessage
    let link: ChatMessage.Link
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        Group {
            switch link {
            case .movement(let k):
                let m = app.store.demo(k), name = m?.name ?? app.store.drill(k)?.name ?? k, cloth = app.store.cloth(of: name, showing: m?.id)
                Button { app.sheet = .movement(k) } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        Group { if let m { FigureStage(movement: m, cloth: cloth) } else { PatternStage(name: name, cloth: cloth, quiet: true) } }.frame(height: m == nil ? 260 : 212)
                        VStack(alignment: .leading, spacing: Space.hair) {
                            Text(name).display(20)
                            Text(m == nil ? "See the steps" : "Turn it around").font(.ui(.subheadline)).foregroundStyle(.inkSoft)
                        }
                        .padding(.horizontal, Space.l).padding(.vertical, Space.m)
                    }
                    .background(Color.surface).clipShape(.corner(.card)).contentShape(.rect)
                }
                .buttonStyle(.plain)
            case .plan:
                // A day that holds as much of the plan as one can. A rest day would leave most of it out.
                let days = (1...7).map(Day.today.adding), next = days.max { app.store.planDay($0).pieces.count < app.store.planDay($1).pieces.count || app.store.planDay($0).pieces.count == app.store.planDay($1).pieces.count && $0 > $1 } ?? days[0]
                let ahead = app.store.planDay(next)
                card { SmallDay(pieces: ahead.pieces, day: next, ahead: ahead.set) } title: { app.store.plan?.title.label() ?? "Your plan" } detail: { nil } action: {
                    Button("See it") { app.sheet = nil; app.showSession = false; app.tab = .plan }.buttonStyle(SolidButton(height: 46))
                }
            case .workout(let id):
                if let w = app.store.workout(id) {
                    card { SmallCabin(cabin: Session(workout: w).cabin.unsewn) } title: { w.title.label() } detail: { w.shape } action: {
                        Button("Start") { app.start(w) }.buttonStyle(.cloth(app.store.commitments.first { $0.workoutID == id }?.cloth ?? .teal, height: 46))
                    }
                }
            case .connect(let what): connect(what)
            case .swap(let s): SwapCard(messageID: message.id, swap: s)
            case .form(let f): FormCard(fix: f)
            case .meals(let id): MealPlanCard(id: id)
            case .recipe(let plan, let id): RecipeSuggestion(plan: plan, id: id)
            }
        }
        .frame(maxWidth: 300)
    }

    private func card(wide: CGFloat = 56, @ViewBuilder _ thumb: () -> some View, title: () -> String, detail: () -> String?, @ViewBuilder action: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.m) {
                thumb().frame(width: wide, height: 56)
                VStack(alignment: .leading, spacing: Space.hair) {
                    Text(title()).display(19).lineLimit(3).minimumScaleFactor(0.8)
                    if let d = detail() { Text(d).font(.ui(.footnote)).foregroundStyle(.inkSoft) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                action().fixedSize()
            }
            if let problem, problem != Reminders.refused || !app.store.prefs.notifications {
                Text(problem).font(.ui(.subheadline)).foregroundStyle(.inkSoft)
                if problem == Reminders.refused { Link("Open iPhone Settings", destination: Reminders.settings).font(.ui(.subheadline, .semibold)).frame(minHeight: 44) }
            }
        }
        .card(Space.m)
    }

    private func connection(_ symbol: String, _ title: String, _ action: String, done: Bool, _ run: @escaping () -> Void) -> some View {
        card(wide: 32) { Image(systemName: symbol).font(.icon(26, .semibold)) } title: { title } detail: { nil } action: {
            if done { Text("On").foregroundStyle(.inkSoft).padding(.trailing, Space.s) } else { Button(action, action: run).buttonStyle(SolidButton(height: 46)).disabled(busy) }
        }
    }

    @ViewBuilder private func connect(_ what: String) -> some View {
        switch what {
        case "health":
            VStack(alignment: .leading, spacing: Space.s) {
                connection("heart.fill", "Apple Health", "Connect", done: app.store.prefs.healthConnected) {
                    guard !app.store.isDemo else { problem = "Demo mode keeps away from your real Health data."; return }
                    busy = true
                    Task { problem = await app.connectHealth(); busy = false; if problem == nil { app.coach.send("Connected Apple Health") } }
                }
                Text("Includes anything that syncs to Health, like Whoop, Oura, Garmin or your scale. Summaries your coach reads go to Anthropic through our server, which keeps none of them.").font(.ui(.caption)).foregroundStyle(.inkSoft).padding(.horizontal, Space.xs)
            }
        case "sport":
            connection("heart.fill", "Distance and heart rate", "Allow", done: app.store.prefs.askedForSport == true) {
                busy = true
                Task { problem = await app.connectHealth(); busy = false }
            }
        case "notifications":
            connection("bell.fill", "Let me check in on you", "Turn on", done: app.store.prefs.notifications) {
                busy = true
                Task { if await !app.connectNotifications() { problem = Reminders.refused }; busy = false }
            }
        default:
            connection("calendar", "Your calendar", "Connect", done: app.store.prefs.calendarConnected) {
                guard !app.store.isDemo else { problem = "Demo mode keeps away from your real calendar."; return }
                busy = true
                Task { if await !app.connectCalendar() { problem = "Calendar access is off. You can turn it on in the Settings app." }; busy = false }
            }
        }
    }
}

extension LogCabin {
    /// The same block before anything's been done.
    var unsewn: LogCabin {
        func open(_ p: Patch) -> Patch { var p = p; p.state = .pending; return p }
        return LogCabin(centre: centre.map(open), strips: strips.map { $0.map(open) })
    }
}

/// Their own frame, with the one thing to fix drawn on it.
private struct FormCard: View {
    let fix: ChatMessage.FormFix
    @State private var image: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let image {
                Image(uiImage: image).resizable().scaledToFit().overlay { JointOverlay(joints: fix.joints, fix: fix) }.frame(maxWidth: .infinity, maxHeight: 340).background(Color.batting)
            } else { Color.raised.frame(height: 212) }
            HStack(spacing: Space.l) {
                key("Yours", Cloth.pink.color, []); key("Aim for", Cloth.mustard.color, [6, 6])
            }
            .padding(Space.m)
        }
        .background(Color.surface).clipShape(.corner(.card))
        .task { image = UIImage(contentsOfFile: AttachmentFiles.url(fix.attachmentID).path) }
        .accessibilityElement(children: .ignore).accessibilityLabel("Your frame with the fix drawn on it")
    }

    private func key(_ t: String, _ c: Color, _ dash: [CGFloat]) -> some View {
        HStack(spacing: Space.s) {
            Path { $0.move(to: CGPoint(x: 2, y: 4)); $0.addLine(to: CGPoint(x: 26, y: 4)) }.stroke(c, style: .init(lineWidth: 4, lineCap: .round, dash: dash)).frame(width: 28, height: 8)
            Text(t).font(.ui(.footnote, .medium)).foregroundStyle(.inkSoft)
        }
    }
}

/// Old piece out, new piece in, and it's their call.
private struct SwapCard: View {
    @Environment(AppModel.self) private var app
    let messageID: String, swap: ChatMessage.Swap
    @State private var problem: String?

    var body: some View {
        let s = app.store.activeSession, old = s?.blocks.flatMap(\.exercises).first { $0.id == swap.exerciseID }
        let cloth = old.flatMap { s?.cloths[$0.id] } ?? .mustard, left = swap.new.sets.count
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.l) {
                piece(MovementLibrary.movement(swap.oldMovement) ?? app.store.demo(swap.old), cloth, .missed).accessibilityLabel(swap.old)
                Image(systemName: "arrow.right").font(.icon(20, .bold)).accessibilityLabel("for")
                piece(app.store.demo(swap.new), cloth, .kept).accessibilityLabel(swap.new.name.label())
            }
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(swap.new.name.label()).display(22)
                Text("\(left) set\(left == 1 ? "" : "s"), \(swap.new.sets.first?.summary ?? "")." + (old?.sets.contains { $0.status != .pending } == true ? " What you've finished still counts." : "")).font(.ui(.subheadline)).foregroundStyle(.inkSoft)
            }
            if let problem { Text(problem).font(.ui(.subheadline)) }
            if let taken = swap.taken { Text(taken ? "Swapped" : "Kept \(swap.old)").font(.ui(.subheadline, .semibold)).foregroundStyle(.inkSoft) }
            else if old == nil { Text("That exercise isn't in the workout any more.").font(.ui(.subheadline)).foregroundStyle(.inkSoft) }
            else {
                HStack(spacing: Space.s) {
                    Button("Keep") { settle(false) }.buttonStyle(AdmitButton(height: 50)).frame(width: 90).accessibilityLabel("Keep \(swap.old)")
                    Button("Swap it") { take() }.buttonStyle(.cloth(cloth, height: 50))
                }
            }
        }
        .card(Space.l)
    }

    private func piece(_ m: Movement?, _ cloth: Cloth, _ sewn: Sewn) -> some View {
        ZStack {
            GeometryReader { g in ClothPiece(outline: PieceOutline(points: [CGPoint(x: 0.03, y: 0), CGPoint(x: 1, y: 0.03), CGPoint(x: 0.97, y: 1), CGPoint(x: 0, y: 0.97)]).scaled(to: g.size), cloth: cloth, sewn: sewn, seam: 0) }
            if let m { FigureSilhouette(movement: m, color: sewn == .kept ? cloth.ink : .inkSoft).padding(16) }
        }
        .frame(width: 88, height: 88).accessibilityElement(children: .ignore)
    }

    private func settle(_ taken: Bool) {
        app.store.updateChat(messageID) { if case .swap(var s)? = $0.link { s.taken = taken; $0.link = .swap(s) } }
        taken ? Haptics.sew() : Haptics.soft()
    }
    private func take() {
        do {
            try app.store.updateSession { try WorkoutEdit.replaceExercise(id: swap.exerciseID, with: swap.new).apply(to: &$0.blocks); if let k = $0.timer?.kind, k != .rest { $0.timer = nil } }
            settle(true)
        } catch { problem = error.localizedDescription }
    }
}

struct Composer: View {
    @Environment(AppModel.self) private var app
    var compact = false
    @Environment(\.dynamicTypeSize) private var type
    @State private var text = ""
    @State private var attachments: [Attachment] = []
    @State private var photos: [PhotosPickerItem] = []
    @State private var pickingPhotos = false
    @State private var pickingFile = false
    @State private var camera = false
    @State private var problem: String?
    @State private var voice = Voice()
    @FocusState private var focused: Bool

    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty }
    private var placeholder: String { if type.isAccessibilitySize { return app.store.openQuestion == nil ? "Message" : "Type it" }; return app.store.openQuestion.map { $0.question?.placeholder ?? "Or tell me what's up" } ?? "Message your coach" }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if let p = problem ?? voice.problem { Text(p).font(.ui(.footnote)).foregroundStyle(.inkSoft).padding(.horizontal, Space.s) }
            if !attachments.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(attachments) { a in
                            AttachmentThumb(attachment: a, size: 72).overlay(alignment: .topTrailing) {
                                Button("Remove", systemImage: "xmark.circle.fill") { attachments.removeAll { $0.id == a.id } }.labelStyle(.iconOnly).foregroundStyle(Color.onPhoto, Color.photoScrim).padding(Space.xs)
                            }
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
            HStack(alignment: .bottom, spacing: 0) {
                SolidMenu {
                    Button("Photos", systemImage: "photo.on.rectangle") { pickingPhotos = true }
                    if UIImagePickerController.isSourceTypeAvailable(.camera) { Button("Camera", systemImage: "camera") { camera = true } }
                    Button("PDF or file", systemImage: "doc") { pickingFile = true }
                    if !compact { Button("Form check", systemImage: "figure.strengthtraining.traditional") { app.sheet = .formCheck(exercise: nil) } }
                } label: { Image(systemName: "plus").font(.icon(20, .semibold)).frame(width: 48, height: 52).contentShape(.rect) }
                    .foregroundStyle(.ink).accessibilityLabel("Add")
                TextField(text: $text, prompt: Text(voice.isListening ? "Listening" : placeholder).foregroundStyle(.inkSoft), axis: .vertical) { EmptyView() }.lineLimit(1...6).focused($focused).padding(.vertical, Space.m).frame(minHeight: 52).accessibilityIdentifier("composer")
                Button(action: tapTrailing) {
                    Image(systemName: canSend ? "arrow.up" : voice.isListening ? "stop.fill" : "mic.fill").font(.icon(17, .bold))
                        .foregroundStyle(.canvas).frame(width: 44, height: 44).background(Color.ink, in: .circle).contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain).padding(Space.xs).accessibilityLabel(canSend ? "Send" : voice.isListening ? "Stop listening" : "Talk")
            }
            .background(Color.surface, in: RoundedRectangle(cornerRadius: 26, style: .continuous)).shadow(color: .black.opacity(0.06), radius: 8, y: 2)
        }
        .padding(.horizontal, Space.page).padding(.bottom, Space.s)
        .photosPicker(isPresented: $pickingPhotos, selection: $photos, maxSelectionCount: 6, matching: .images)
        .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            photos = []
            Task {
                for i in items {
                    if let d = try? await i.loadTransferable(type: Data.self), let img = UIImage(data: d), let a = try? Media.photo(img) { attachments.append(a) } else { problem = "One of those photos wouldn't load." }
                }
            }
        }
        .fileImporter(isPresented: $pickingFile, allowedContentTypes: Media.fileTypes) { r in
            do { attachments.append(try Media.file(r.get())) } catch { problem = error.localizedDescription }
        }
        .camera(isPresented: $camera) { CameraPicker { if let a = try? Media.photo($0) { attachments.append(a) } } }
        .onChange(of: voice.text) { _, t in if voice.isListening { text = t } }
        .onAppear { take() }
        .onChange(of: app.composerText) { take() }
        .onDisappear { voice.stop() }
        .onChange(of: app.tab) { if !compact { voice.stop() } }
    }

    private func take() {
        guard !app.composerText.isEmpty else { return }
        text = app.composerText
        app.composerText = ""
        focused = true
    }

    private func tapTrailing() {
        problem = nil
        if voice.isListening { voice.stop(); if !canSend { return } }
        if canSend {
            app.coach.send(text, attachments: attachments)
            text = ""
            attachments = []
            if compact { focused = false }
        } else {
            Task { await voice.start() }
        }
    }
}

extension View {
    /// Once they've said no to the camera, iOS shows a black one without a word. This says why, and where to change it.
    func camera(isPresented: Binding<Bool>, _ picker: @escaping () -> CameraPicker) -> some View {
        let off = [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .video))
        return fullScreenCover(isPresented: Binding { isPresented.wrappedValue && !off } set: { isPresented.wrappedValue = $0 }) { picker().ignoresSafeArea() }
            .alert("The camera is off for Nines", isPresented: Binding { isPresented.wrappedValue && off } set: { isPresented.wrappedValue = $0 }) {
                Button("Open iPhone Settings") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
                Button("Not now", role: .cancel) {}
            } message: { Text("You can turn it on in iPhone Settings, or pick from your photos instead.") }
    }
}

struct CameraPicker: UIViewControllerRepresentable {
    var video = false
    var onImage: (UIImage) -> Void = { _ in }
    var onVideo: (URL) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss

    init(onImage: @escaping (UIImage) -> Void) { self.onImage = onImage }
    init(onVideo: @escaping (URL) -> Void) { video = true; self.onVideo = onVideo }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let c = UIImagePickerController()
        c.sourceType = .camera
        if video { c.mediaTypes = [UTType.movie.identifier]; c.cameraCaptureMode = .video; c.videoMaximumDuration = 60; c.videoQuality = .typeHigh }
        c.delegate = context.coordinator
        return c
    }
    func updateUIViewController(_ c: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ p: CameraPicker) { parent = p }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let u = info[.mediaURL] as? URL { parent.onVideo(u) } else if let i = info[.originalImage] as? UIImage { parent.onImage(i) }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}
