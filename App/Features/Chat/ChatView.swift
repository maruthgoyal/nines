import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct CoachScreen: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        NavigationStack {
            ChatView()
                .navigationTitle("Coach").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Settings", systemImage: "gearshape") { app.sheet = .settings } } }
                .background(Color.canvas.ignoresSafeArea())
        }
    }
}

/// The coach, over a workout. Same conversation, half the height.
struct SessionChat: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ChatView(compact: true)
                .navigationTitle("Coach").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close", systemImage: "xmark") { dismiss() } } }
        }
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    }
}

struct ChatView: View {
    @Environment(AppModel.self) private var app
    /// In a workout: only recent messages, plus quick phrases.
    var compact = false
    @State private var limit = 80

    private var messages: [ChatMessage] {
        let all = app.store.chat
        return Array(all.suffix(compact ? 14 : limit))
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.xs) {
                if !compact, app.store.chat.count > limit {
                    Button("Earlier messages") { limit += 80 }.font(.ui(.subheadline)).frame(maxWidth: .infinity, minHeight: 44)
                }
                ForEach(Array(messages.enumerated()), id: \.element.id) { i, m in
                    let before = i > 0 ? messages[i - 1] : nil
                    if before == nil || m.at.timeIntervalSince(before!.at) > 3600 {
                        Text(Fmt.when(m.at)).font(.ui(.caption)).foregroundStyle(.inkSoft).frame(maxWidth: .infinity).padding(.top, i == 0 ? Space.xs : Space.l).padding(.bottom, Space.xs)
                    }
                    MessageRow(message: m).padding(.top, before != nil && before!.role != m.role ? Space.s : 0)
                }
                if app.coach.isWorking { Working() }
                if let f = app.coach.failure {
                    VStack(alignment: .leading, spacing: Space.s) {
                        Text(f).font(.ui(.subheadline))
                        Button("Try again") { app.coach.retry() }.font(.ui(.subheadline, .semibold))
                    }
                    .padding(Space.m).background(Color.raised, in: .corner(.bubble)).padding(.top, Space.s)
                }
            }
            .padding(.horizontal, Space.l).padding(.vertical, Space.m)
        }
        .overlay {
            if app.store.chat.isEmpty, !compact, !app.coach.isWorking, app.coach.failure == nil {
                VStack(spacing: Space.l) {
                    Text("What's on your mind?").font(.ui(.title3, .semibold))
                    ForEach(["What should I do today?", "I'm wiped out", "Change something in my plan"], id: \.self) { p in Chip(p) { app.coach.send(p) } }
                }
            }
        }
        .defaultScrollAnchor(.bottom)
        .defaultScrollAnchor(.top, for: .alignment)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: Space.s) {
                if compact, !app.coach.isWorking { QuickPhrases() }
                if let q = app.store.openQuestion, let question = q.question, !question.options.isEmpty, !app.coach.isWorking {
                    Answers(question: question).id(q.id).transition(.move(edge: .bottom).combined(with: .opacity))
                }
                Composer(compact: compact)
            }
            .animation(.quick, value: app.coach.isWorking)
        }
    }
}

private struct QuickPhrases: View {
    @Environment(AppModel.self) private var app
    private let phrases = ["Swap this one", "Something hurts", "Short on time", "Too easy", "Too heavy"]

    var body: some View {
        ScrollView(.horizontal) {
            HStack { ForEach(phrases, id: \.self) { p in Chip(p) { app.coach.send(p) } } }.padding(.horizontal, Space.l)
        }
        .scrollIndicators(.hidden)
    }
}

struct Chip: View {
    let title: String
    var selected = false
    let action: () -> Void
    init(_ title: String, selected: Bool = false, action: @escaping () -> Void) { self.title = title; self.selected = selected; self.action = action }

    var body: some View {
        Button(action: action) {
            Text(title).font(.ui(.subheadline, .medium)).foregroundStyle(selected ? Color.onAccent : .ink)
                .padding(.horizontal, Space.l).frame(minHeight: 44)
                .background(selected ? Color.accent : Color.surface, in: .capsule)
                .overlay { Capsule().strokeBorder(selected ? .clear : Color.hairline) }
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
                Button("Send") { app.coach.send(picked.joined(separator: ", ")) }.buttonStyle(.primary).disabled(picked.isEmpty)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Space.l)
    }
}

private struct Working: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let parts = CoachEngine.bubbles(app.coach.draft)
        VStack(alignment: .leading, spacing: Space.xs) {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, p in Bubble(text: p, mine: false) }
            if parts.isEmpty {
                HStack(spacing: Space.s) {
                    Image(systemName: "ellipsis").symbolEffect(.variableColor.iterative, options: .repeating).font(.ui(.title3))
                    Text(app.coach.status ?? "Thinking").font(.ui(.subheadline))
                }
                .foregroundStyle(.inkSoft).padding(.horizontal, Space.m).frame(minHeight: 40)
            }
        }
        .padding(.top, Space.xs)
    }
}

struct Bubble: View {
    let text: String
    let mine: Bool

    var body: some View {
        Text(text).foregroundStyle(mine ? Color.onAccent : .ink).textSelection(.enabled)
            .padding(.horizontal, Space.l).padding(.vertical, Space.s)
            .background(mine ? Color.accent : Color.surface, in: .corner(.bubble))
            .frame(maxWidth: 300, alignment: mine ? .trailing : .leading)
            .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }
}

private struct MessageRow: View {
    @Environment(AppModel.self) private var app
    let message: ChatMessage

    var body: some View {
        switch message.role {
        case .activity:
            Label(message.text, systemImage: message.symbol.flatMap { UIImage(systemName: $0) != nil ? $0 : nil } ?? "checkmark")
                .font(.ui(.footnote, .medium)).foregroundStyle(.inkSoft).padding(.vertical, Space.xs).padding(.leading, Space.xs)
        case .notice:
            Text(message.text).font(.ui(.subheadline)).foregroundStyle(.inkSoft).padding(Space.m).background(Color.raised, in: .corner(.bubble))
        case .user:
            VStack(alignment: .trailing, spacing: Space.xs) {
                ForEach(message.attachments) { AttachmentThumb(attachment: $0) }
                if !message.text.isEmpty { Bubble(text: message.text, mine: true) }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        case .coach:
            VStack(alignment: .leading, spacing: Space.xs) {
                if !message.text.isEmpty { Bubble(text: message.text, mine: false) }
                if let l = message.link { LinkCard(link: l) }
                if let s = message.sources {
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(s.prefix(6), id: \.self) { s in
                                if let u = URL(string: s.url), ["http", "https"].contains(u.scheme) {
                                    Link(destination: u) { Text(u.host()?.replacingOccurrences(of: "www.", with: "") ?? s.title).font(.ui(.caption, .medium)).padding(.horizontal, Space.s).frame(minHeight: 32).background(Color.raised, in: .capsule) }
                                }
                            }
                        }
                    }
                    .scrollIndicators(.hidden).foregroundStyle(.inkSoft).accessibilityLabel("Sources")
                }
            }
        }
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
                    .frame(width: size, height: size).clipShape(.corner(size > 100 ? .bubble : .small))
                    .task { if image == nil { image = await UIImage(contentsOfFile: AttachmentFiles.url(attachment.id).path)?.byPreparingThumbnail(ofSize: CGSize(width: size * 3, height: size * 3)) } }
                    .accessibilityLabel(attachment.name)
            } else {
                Label(attachment.name, systemImage: attachment.kind == .pdf ? "doc.richtext" : "doc.text").font(.ui(.subheadline, .medium)).lineLimit(1)
                    .padding(.horizontal, Space.m).frame(minHeight: 44).background(Color.raised, in: .capsule)
            }
        }
    }
}

private struct LinkCard: View {
    @Environment(AppModel.self) private var app
    let link: ChatMessage.Link
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        Group {
            switch link {
            case .movement(let k):
                if let m = MovementLibrary.movement(k) {
                    Button { app.sheet = .movement(k) } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            FigureView(movement: m, interactive: false).frame(height: 220)
                            HStack { Text(m.name).font(.ui(.headline)); Spacer(); Image(systemName: "rotate.3d").foregroundStyle(.inkSoft) }.padding(Space.l)
                        }
                        .background(Color.surface, in: .corner(.card))
                    }
                    .buttonStyle(.plain)
                }
            case .plan:
                row("list.bullet.rectangle", app.store.plan?.title ?? "Your plan", "See the plan") { app.tab = .plan }
            case .workout(let id):
                if let w = app.store.workout(id) { row("dumbbell.fill", w.title, "Start") { app.start(w) } }
            case .connect(let what): connect(what)
            }
        }
        .frame(maxWidth: 300)
    }

    private func row(_ symbol: String, _ title: String, _ action: String, done: Bool = false, _ run: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Label(title, systemImage: symbol).font(.ui(.headline))
            if let problem { Text(problem).font(.ui(.subheadline)).foregroundStyle(.inkSoft) }
            if done { Label("Connected", systemImage: "checkmark").font(.ui(.subheadline, .medium)).foregroundStyle(.inkSoft) }
            else { Button(action, action: run).buttonStyle(.primary).disabled(busy) }
        }
        .card()
    }

    @ViewBuilder private func connect(_ what: String) -> some View {
        switch what {
        case "health":
            VStack(alignment: .leading, spacing: Space.s) {
                row("heart.fill", "Apple Health", "Connect", done: app.store.prefs.healthConnected) {
                    guard !app.store.isDemo else { problem = "Demo mode keeps away from your real Health data."; return }
                    busy = true
                    Task { problem = await app.connectHealth(); busy = false; if problem == nil { app.coach.send("Connected Apple Health") } }
                }
                Text("Includes anything that syncs to Health, like Whoop, Oura, Garmin or your scale. Summaries your coach reads are sent to Anthropic.").font(.ui(.caption)).foregroundStyle(.inkSoft).padding(.horizontal, Space.xs)
            }
        case "notifications":
            row("bell.fill", "Let me check in on you", "Turn on", done: app.store.prefs.notifications) {
                busy = true
                Task { if await !app.connectNotifications() { problem = "Notifications are off. You can turn them on in the Settings app." }; busy = false }
            }
        default:
            row("calendar", "Your calendar", "Connect", done: app.store.prefs.calendarConnected) {
                guard !app.store.isDemo else { problem = "Demo mode keeps away from your real calendar."; return }
                busy = true
                Task { if await !app.connectCalendar() { problem = "Calendar access is off. You can turn it on in the Settings app." }; busy = false }
            }
        }
    }
}

struct Composer: View {
    @Environment(AppModel.self) private var app
    var compact = false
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
    private var placeholder: String { app.store.openQuestion?.question?.placeholder ?? (compact ? "What needs to change?" : "Message") }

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
            HStack(alignment: .bottom, spacing: Space.s) {
                Menu {
                    Button("Photos", systemImage: "photo.on.rectangle") { pickingPhotos = true }
                    if UIImagePickerController.isSourceTypeAvailable(.camera) { Button("Camera", systemImage: "camera") { camera = true } }
                    Button("PDF or file", systemImage: "doc") { pickingFile = true }
                    if !compact { Button("Form check", systemImage: "figure.strengthtraining.traditional") { app.sheet = .formCheck(exercise: nil) } }
                } label: {
                    Image(systemName: "plus").font(.ui(.headline)).frame(width: 44, height: 44).contentShape(.circle)
                }
                .foregroundStyle(.ink).floating(.circle).accessibilityLabel("Add")

                HStack(alignment: .bottom, spacing: Space.xs) {
                    TextField(voice.isListening ? "Listening" : placeholder, text: $text, axis: .vertical).lineLimit(1...6).focused($focused).padding(.vertical, Space.m).padding(.leading, Space.l)
                    Button(action: tapTrailing) {
                        Image(systemName: canSend ? "arrow.up" : voice.isListening ? "stop.fill" : "mic.fill").font(.ui(.subheadline, .bold))
                            .foregroundStyle(canSend || voice.isListening ? Color.onAccent : .inkSoft).frame(width: 34, height: 34)
                            .background(canSend || voice.isListening ? Color.accent : .clear, in: .circle).frame(width: 44, height: 44).contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.plain).accessibilityLabel(canSend ? "Send" : voice.isListening ? "Stop listening" : "Talk")
                }
                .floating(.corner(.field), interactive: false)
            }
        }
        .padding(.horizontal, Space.m).padding(.bottom, Space.s)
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
        .fullScreenCover(isPresented: $camera) { CameraPicker { if let a = try? Media.photo($0) { attachments.append(a) } }.ignoresSafeArea() }
        .onChange(of: voice.text) { _, t in if voice.isListening { text = t } }
        .onAppear { take() }
        .onChange(of: app.composerText) { take() }
        .onDisappear { voice.stop() }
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
