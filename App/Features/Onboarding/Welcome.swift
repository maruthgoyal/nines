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
        .tint(.accent)
    }
}

/// Dots light up one by one, a few stay empty, and the number still climbs.
private struct Hero: View {
    var next: () -> Void
    @State private var lit = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let columns = 10, rows = 10
    private let gaps: Set<Int> = [13, 38, 46, 71, 85, 92]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 12)
            Canvas { g, size in
                let step = min(size.width / CGFloat(columns), size.height / CGFloat(rows)), r = step * 0.3
                for i in 0..<columns * rows {
                    let rect = CGRect(x: CGFloat(i % columns) * step + step / 2 - r, y: CGFloat(i / columns) * step + step / 2 - r, width: r * 2, height: r * 2)
                    if i >= lit { g.fill(Path(ellipseIn: rect.insetBy(dx: r * 0.55, dy: r * 0.55)), with: .color(.inkGhost)) }
                    else if gaps.contains(i) { g.stroke(Path(ellipseIn: rect.insetBy(dx: 1, dy: 1)), with: .color(.inkSoft), lineWidth: Stroke.line) }
                    else { g.fill(Path(ellipseIn: rect), with: .color(.accent)) }
                }
            }
            .aspectRatio(1, contentMode: .fit).frame(maxWidth: 360).padding(.horizontal, -4)
            .accessibilityHidden(true)
            Spacer(minLength: 28)
            Text("Reliable\nbeats perfect.").font(.display(.largeTitle)).fixedSize(horizontal: false, vertical: true)
            Text("A coach that builds your plan around your life, then helps you keep it.")
                .font(.ui(.title3)).foregroundStyle(.inkSoft).padding(.top, Space.m).fixedSize(horizontal: false, vertical: true)
            Button("Get started", action: next).buttonStyle(.primary).padding(.top, Space.xxl)
        }
        .padding(Space.xl)
        .background(Color.canvas.ignoresSafeArea())
        .task {
            guard lit == 0 else { return }
            if reduceMotion { lit = 100; return }
            try? await Task.sleep(for: .seconds(0.4))
            while lit < 100, !Task.isCancelled {
                lit += 1
                try? await Task.sleep(for: .milliseconds(22))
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
                    .font(.display(.title)).fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: Space.l) {
                    NinesText(rate: rate, size: 72)
                    Text("\(kept) of 156 workouts in a year").font(.ui(.headline)).monospacedDigit()
                    Slider(value: $rate, in: 0.4...0.99).tint(.accent).accessibilityLabel("Reliability").accessibilityValue(Fmt.percent(rate))
                    Text(line).foregroundStyle(.inkSoft).frame(maxWidth: .infinity, minHeight: 48, alignment: .topLeading).animation(.standard, value: line)
                }
                .card(Space.l)
                VStack(alignment: .leading, spacing: Space.l) {
                    point("checkmark.circle.fill", "We agree on a few promises", "Things you fully control, like training or getting to bed.")
                    point("arrow.up.right", "Then we make them reliable", "If you're slipping, the plan changes before you quit.")
                    point("hand.raised.fill", "Bad days get one tap", "Owning it always beats a gap in the log.")
                }
            }
            .padding(Space.xl)
        }
        .safeAreaInset(edge: .bottom) { Button("Makes sense", action: next).buttonStyle(.primary).padding(.horizontal, Space.xl).padding(.vertical, Space.m).background(Color.canvas) }
        .background(Color.canvas.ignoresSafeArea())
        .sensoryFeedback(.selection, trigger: kept / 4)
    }

    private func point(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: Space.m) {
            Image(systemName: symbol).font(.ui(.title3)).foregroundStyle(Color.accent).frame(width: 28)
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
                Text("Wake up your coach").font(.display(.title))
                Text("Your coach is Claude. It runs on your own Anthropic API key, which you pay for by use.").foregroundStyle(.inkSoft)
                KeyField(key: $key)
                if let problem { Text(problem).font(.ui(.subheadline)).foregroundStyle(Color.accent) }
                Button { connect() } label: { if checking { ProgressView().tint(.onAccent) } else { Text("Meet my coach") } }
                    .buttonStyle(.primary).disabled(key.count < 20 || checking)
                VStack(alignment: .leading, spacing: Space.m) {
                    note("lock.fill", "The key stays in this iPhone's Keychain.")
                    note("arrow.up.forward", "What you share with your coach goes to Anthropic to get a reply: messages, photos, files, logs, and Health summaries if you connect Health.")
                    note("iphone", "Everything else stays on this phone.")
                }
                .card()
                Button("Look around with a demo coach") { app.start(.demo) }.buttonStyle(.quiet)
                if app.mode == nil, Keychain.claudeKey != nil {
                    Button("Continue with the key on this phone") { app.start(.live) }.buttonStyle(.quiet)
                }
            }
            .padding(Space.xl)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.canvas.ignoresSafeArea())
    }

    private func note(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            Image(systemName: symbol).font(.ui(.footnote)).foregroundStyle(.inkSoft).frame(width: 18)
            Text(text).font(.ui(.subheadline)).foregroundStyle(.inkSoft)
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
                SecureField("sk-ant-…", text: $key).textContentType(.none).autocorrectionDisabled().textInputAutocapitalization(.never).font(.code)
                PasteButton(payloadType: String.self) { s in Task { @MainActor in key = (s.first ?? "").trimmingCharacters(in: .whitespacesAndNewlines) } }.labelStyle(.iconOnly).buttonBorderShape(.capsule).tint(.inkSoft)
            }
            .padding(.leading, Space.l).padding(.trailing, Space.s).frame(minHeight: 54).background(Color.surface, in: .capsule)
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
            guard status == 200 else {
                return ClaudeError.http(status: status, type: "", message: (try? JSON(parsing: data))?["error"]?["message"]?.string ?? "Something went wrong.").errorDescription
            }
            return Keychain.setClaudeKey(key) ? nil : "Couldn't save the key to the Keychain."
        } catch { return "Couldn't reach Anthropic. Check your connection and try again." }
    }
}
