import SwiftUI

struct WelcomeView: View {
    @State private var path: [Step] = []
    enum Step { case idea, connect }

    var body: some View {
        NavigationStack(path: $path) {
            Hero { path.append(.idea) }
                .navigationDestination(for: Step.self) { s in
                    switch s {
                    case .idea: Idea { path.append(.connect) }
                    case .connect: ConnectBrain()
                    }
                }
        }
        .tint(.ink)
    }
}

/// A finished quilt, sewn in front of you.
private struct Hero: View {
    var next: () -> Void
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        Group {
            if type.isAccessibilitySize {
                // Too much to fit at once: the words scroll and the button stays put.
                ScrollView { VStack(spacing: 0) { SampleQuilt().frame(height: 160); words } }
                    .fades().safeAreaInset(edge: .bottom, spacing: 0) { start.padding(.horizontal, Space.xl).padding(.vertical, Space.s).pinned() }
            } else {
                VStack(spacing: 0) {
                    SampleQuilt().frame(minHeight: 120, maxHeight: .infinity)
                    words
                    start.padding(.horizontal, Space.xl).padding(.top, Space.l + Space.m).padding(.bottom, Space.l)
                }
            }
        }
        .ignoresSafeArea(edges: .top).onCanvas().environment(\.colorScheme, .dark).statusBarHidden()
        .toolbarVisibility(.hidden, for: .navigationBar)
    }

    private var start: some View { Button("Meet your coach", action: next).buttonStyle(.cloth(.mustard)) }

    private var words: some View {
            VStack(alignment: .leading, spacing: Space.m) {
                Text("Every day you show up gets sewn in.").display(36).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Text("You pick the goal. I'll handle the plan. We only count what's in your control.").foregroundStyle(.inkSoft).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Space.xl).padding(.top, Space.xxl)
    }
}

/// Days, workouts and a couple of misses. Nobody's data, just the idea.
struct SampleQuilt: View {
    @State private var sewn = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let kinds = [6, 0, 7, 4, 1, -1, 5, 2, 6, 3, 6, 2]

    var body: some View {
        GeometryReader { g in
            let side = g.size.width / 3, rows = max(1, Int((g.size.height / side).rounded(.up)))
            ZStack(alignment: .topLeading) {
                Color.batting
                ForEach(0..<rows * 3, id: \.self) { i in
                    block(i, side).frame(width: side, height: side)
                        .opacity(i < sewn ? 1 : 0).scaleEffect(i < sewn ? 1 : 1.06).rotationEffect(.degrees(i < sewn ? 0 : -2)).offset(y: i < sewn ? 0 : -14)
                        .offset(x: CGFloat(i % 3) * side, y: CGFloat(i / 3) * side)
                }
            }
        }
        .clipped().accessibilityHidden(true)
        .task {
            guard !reduceMotion else { sewn = 99; return }
            while sewn < 24, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(110))
                withAnimation(.sew) { sewn += 1 }
            }
        }
    }

    @ViewBuilder private func block(_ i: Int, _ side: CGFloat) -> some View {
        let kind = kinds[i % kinds.count]
        if kind <= 0 {
            let cloths: [Cloth] = kind == 0 ? [.sky, .pink, .mustard, .pink, .lilac] : [.sky, .navy, .crimson, .pink, .plum, .mustard, .lilac]
            let p = cloths.enumerated().map { LogCabin.Patch(id: "\($0)", cloth: $1, state: .done) }
            CabinView(cabin: LogCabin(centre: [p[0]], strips: p.dropFirst().map { [$0] }))
        } else {
            let shapes = DayBlock.pieces(kind, key: "sample-\(i)").map { $0.scaled(to: CGSize(width: side, height: side)) }
            ForEach(Array(shapes.enumerated()), id: \.offset) { n, o in
                let b = o.bounds
                ClothPiece(outline: o.moved(x: -b.minX, y: -b.minY), cloth: Cloth.allCases[(i * 3 + n * 5 + i / 3) % 8], sewn: i == 7 && n == 1 ? .missed : .kept)
                    .frame(width: b.width, height: b.height).offset(x: b.minX, y: b.minY)
                    .frame(width: side, height: side, alignment: .topLeading)
            }
        }
    }
}

/// The philosophy in one interactive screen: same plan, different reliability.
private struct Idea: View {
    var next: () -> Void
    @State private var rate = 0.6

    private var kept: Int { Int((156 * rate).rounded()) }
    private var line: String {
        switch rate {
        case ..<0.55: "The perfect plan, dropped by February."
        case ..<0.75: "Where most people live. Good weeks, lost weeks."
        case ..<0.9: "Now it's working. Bad days stop turning into bad weeks."
        case ..<0.99: "One nine. This is where people change."
        default: "Two nines. You're the person others ask."
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                Text("You can't control the scale. You can control whether you show up.")
                    .display(30).fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: Space.l) {
                    NinesText(rate: rate, size: 72)
                    Text("\(kept) of 156 workouts in a year").font(.ui(.headline)).monospacedDigit()
                    Slider(value: $rate, in: 0.4...0.99).tint(.ink).accessibilityLabel("Reliability").accessibilityValue(Fmt.percent(rate))
                    Text(line).foregroundStyle(.inkSoft).frame(maxWidth: .infinity, minHeight: 48, alignment: .topLeading).animation(.standard, value: line)
                }
                .card(Space.l)
                VStack(alignment: .leading, spacing: Space.l) {
                    point(.open, "We agree on a few promises", "Things you fully control, like training or getting to bed.")
                    point(.kept, "Then we make them reliable", "If you're slipping, the plan changes before you quit.")
                    point(.missed, "Bad days get one tap", "Owning it always beats a gap in the log.")
                }
            }
            .padding(Space.xl)
        }
        .fades().safeAreaInset(edge: .bottom, spacing: 0) { Button("Makes sense", action: next).buttonStyle(.primary).padding(.horizontal, Space.xl).padding(.vertical, Space.m).pinned() }
        .onCanvas()
        .sensoryFeedback(.selection, trigger: kept / 4)
    }

    private func point(_ sewn: Sewn, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: Space.m) {
            Swatch(cloth: .teal, sewn: sewn, size: 30)
            VStack(alignment: .leading, spacing: Space.hair) {
                Text(title).font(.ui(.headline))
                Text(detail).font(.ui(.subheadline)).foregroundStyle(.inkSoft)
            }
        }
    }
}

struct ConnectBrain: View {
    @Environment(AppModel.self) private var app
    @State private var key = ""
    @State private var checking = false
    @State private var problem: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                Text("Wake up your coach").display(30)
                Text("Your coach is Claude. It runs on your own Anthropic API key, which you pay for by use.").foregroundStyle(.inkSoft)
                KeyField(key: $key)
                if let problem { Text(problem).font(.ui(.subheadline)).foregroundStyle(Color.ink) }
                Button { connect() } label: { if checking { ProgressView().tint(.canvas) } else { Text("Meet my coach") } }
                    .buttonStyle(.primary).disabled(key.count < 20 || checking)
                VStack(alignment: .leading, spacing: Space.m) {
                    note("lock.fill", "The key stays in this iPhone's Keychain.")
                    note("arrow.up.forward", "What you share with your coach goes to Anthropic to get a reply: messages, photos, files, logs, and Health summaries if you connect Health.")
                    note("iphone", "Everything else stays on this phone.")
                }
                .card()
                if app.mode == nil, let host = CoachServer.host {
                    Button("Use the coach on my Mac") { useServer(host) }.buttonStyle(.quiet).disabled(checking)
                }
                Button("Look around with a demo coach") { app.start(.demo) }.buttonStyle(.quiet)
                if app.mode == nil, Keychain.claudeKey != nil {
                    Button("Continue with the key on this phone") { app.start(.live) }.buttonStyle(.quiet)
                }
            }
            .padding(Space.xl)
        }
        .scrollDismissesKeyboard(.interactively)
        .onCanvas()
    }

    private func note(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            Image(systemName: symbol).font(.ui(.footnote)).foregroundStyle(.inkSoft).frame(width: 18)
            Text(text).font(.ui(.subheadline)).foregroundStyle(.inkSoft)
        }
    }

    private func useServer(_ host: String) {
        checking = true
        problem = nil
        Task {
            problem = await CoachServer.save(host)
            checking = false
            if problem == nil { app.start(.live) }
        }
    }

    private func connect() {
        checking = true
        problem = nil
        Task {
            problem = await KeyField.save(key)
            checking = false
            if problem == nil { app.start(.live) }
        }
    }
}

struct KeyField: View {
    @Binding var key: String

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack {
                SecureField(text: $key, prompt: Text("sk-ant-…").foregroundStyle(.inkSoft)) { EmptyView() }.textContentType(.none).autocorrectionDisabled().textInputAutocapitalization(.never).font(.code)
                PasteButton(payloadType: String.self) { s in Task { @MainActor in key = (s.first ?? "").trimmingCharacters(in: .whitespacesAndNewlines) } }.labelStyle(.iconOnly).buttonBorderShape(.capsule).tint(.inkSoft)
            }
            .padding(.leading, Space.l).padding(.trailing, Space.s).frame(minHeight: 54).background(Color.surface, in: .corner(.button))
            Link("Get a key from the Claude Console", destination: URL(string: "https://platform.claude.com/settings/keys")!).font(.ui(.subheadline)).padding(.leading, Space.xs)
        }
    }

    /// Checks the key with a free request before keeping it.
    static func save(_ key: String) async -> String? {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        var r = URLRequest(url: URL(string: "https://api.anthropic.com/v1/models/\(ClaudeClient.model)")!)
        r.setValue(key, forHTTPHeaderField: "x-api-key")
        r.setValue(ClaudeClient.version, forHTTPHeaderField: "anthropic-version")
        do {
            let (data, response) = try await URLSession(configuration: .ephemeral).data(for: r)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status != 401 else { return "That key didn't work. Check you copied all of it." }
            guard status == 200 else {
                return ClaudeError.http(status: status, type: "", message: (try? JSON(parsing: data))?["error"]?["message"]?.string ?? "Something went wrong.").errorDescription
            }
            return Keychain.setClaudeKey(key) ? nil : "Couldn't save the key to the Keychain."
        } catch { return "Couldn't reach Anthropic. Check your connection and try again." }
    }
}
