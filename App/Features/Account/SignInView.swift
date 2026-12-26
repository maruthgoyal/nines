import AuthenticationServices
import SwiftUI

/// Signing in, saying yes to what leaves the phone, and getting their things back.
struct SignInView: View {
    @Environment(AppModel.self) private var app
    @State private var busy = false
    @State private var problem: String?
    /// They're new and have said yes. What's free and what isn't comes before their coach does.
    @State private var picking = false
    /// They have a backup, and its key isn't here.
    @State private var isLocked = false

    var body: some View {
        if isLocked, app.cloud.me != nil { ScrollView { Unlock { app.cloud.signOut(); isLocked = false }.padding(Space.xl) }.onCanvas() }
        else if picking, app.cloud.me != nil { PlansView { try await app.enter() } } else { signIn }
    }

    private var signIn: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                BackButton().padding(.bottom, Space.xs - Space.xl)
                if let me = app.cloud.me, !me.consented { Consent(busy: busy, problem: problem, agree: agree) { app.cloud.signOut() } } else { start }
            }
            .animation(.reveal, value: app.cloud.me?.id)
            .padding(.horizontal, Space.page).padding(.top, Space.s).padding(.bottom, Space.xl)
        }
        // Each step starts at its top, however far down the last one was.
        .id(app.cloud.me?.consented == false)
        .onCanvas().clearTop()
    }

    @ViewBuilder private var start: some View {
        Text("Save your spot").display(34).accessibilityAddTraits(.isHeader)
        Text("Your account keeps your plan and your quilt safe, so a new phone picks up where you left off.").foregroundStyle(.inkSoft)
        if app.cloud.me != nil {
            Button { go {} } label: { if busy { ProgressView().tint(.canvas) } else { Text("Continue") } }.buttonStyle(.primary).disabled(busy)
            if let e = app.cloud.me?.email { Text("Signed in as \(e)").font(.ui(.footnote)).foregroundStyle(.inkSoft) }
            Button("Use another account") { app.cloud.signOut() }.buttonStyle(.quiet).disabled(busy)
        } else {
            AppleButton(busy: $busy, problem: $problem) { go {} }
        }
        if let problem { Text(problem).font(.ui(.subheadline, .medium)) }
        VStack(alignment: .leading, spacing: Space.m) {
            Note("sparkles", "It starts with a free trial, no card needed. You'll see what it costs after that before you begin.")
            Note("hand.raised.fill", "You see exactly what's shared, and say yes, before anything is.")
        }
        .card()
        Button("Look around with a demo coach") { app.start(.demo) }.buttonStyle(.quiet).disabled(busy)
    }

    private func agree() {
        go {
            try await app.cloud.agree()
            if app.cloud.me?.plan.isPaid == false { picking = true }
        }
    }

    /// On to their coach, unless there's something to agree to first.
    private func go(_ first: @escaping () async throws -> Void) {
        busy = true
        problem = nil
        Task {
            do {
                try await first()
                if app.cloud.me?.consented == true, !picking { try await app.enter() }
            } catch is NeedsKey { isLocked = true } catch { problem = error.spoken }
            busy = false
        }
    }
}

/// For someone in the middle of things whose sign-in ran out.
struct SignInAgain: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var problem: String?
    @State private var was: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                ScreenTitle(title: "Sign in again", beside: true) { CloseButton() }
                if let me = app.cloud.me, !app.cloud.isExpired, !me.consented {
                    Consent(busy: busy, problem: problem, agree: { go { try await app.cloud.agree() } }) { dismiss() }
                } else {
                    Text("Everything you've logged is still on this phone.").foregroundStyle(.inkSoft)
                    AppleButton(busy: $busy, problem: $problem) { go {} }
                    if let problem { Text(problem).font(.ui(.subheadline, .medium)) }
                }
            }
            .padding(.horizontal, Space.page).padding(.vertical, Space.xl)
        }
        .onCanvas()
        .onAppear { was = app.cloud.me?.id }
        // Someone else signed in and didn't agree. They can't be left inside this person's log.
        .onDisappear { if let me = app.cloud.me, me.id != was, !me.consented { app.signOut() } }
    }

    private func go(_ first: @escaping () async throws -> Void) {
        busy = true
        Task {
            do {
                try await first()
                if let me = app.cloud.me, me.consented {
                    dismiss()
                    // Someone else gets their own things, not these.
                    if me.id != was {
                        // Without the key to their backup, or a connection, they carry on from the welcome screen. Never in this person's log.
                        do { try await app.enter() } catch { app.leave() }
                    } else { app.resumeCoach(); await app.sync() }
                }
            } catch { problem = error.spoken }
            busy = false
        }
    }
}

private struct AppleButton: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var scheme
    @Binding var busy: Bool
    @Binding var problem: String?
    var done: () -> Void
    @State private var nonce = Cloud.nonce()

    var body: some View {
        SignInWithAppleButton(.continue) { r in
            nonce = Cloud.nonce()
            r.requestedScopes = [.email]
            r.nonce = Cloud.hashed(nonce)
        } onCompletion: { result in
            switch result {
            case .success(let a):
                guard let c = a.credential as? ASAuthorizationAppleIDCredential, let t = c.identityToken.flatMap({ String(data: $0, encoding: .utf8) }) else { problem = "Apple's sign-in came back empty. Try again."; return }
                run { try await app.cloud.signIn(identity: t, code: c.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }, nonce: nonce) }
            case .failure(let e):
                if (e as? ASAuthorizationError)?.code != .canceled { problem = "Apple's sign-in didn't finish. Try again." }
            }
        }
        .signInWithAppleButtonStyle(scheme == .dark ? .white : .black).id(scheme)
        .frame(height: 60).clipShape(.corner(.button)).opacity(busy ? 0.35 : 1).disabled(busy).overlay { if busy { ProgressView() } }
        #if DEBUG
        if UserDefaults.standard.string(forKey: "devlogin") != nil {
            Button("Sign in for testing") { run { try await app.cloud.signInForDevelopment(UserDefaults.standard.string(forKey: "devlogin")!) } }.buttonStyle(.quiet).disabled(busy)
        }
        #endif
    }

    private func run(_ work: @escaping () async throws -> Void) {
        busy = true
        problem = nil
        Task {
            do { try await work(); busy = false; done() } catch { busy = false; problem = error.spoken }
        }
    }
}

/// Apple asks for a clear yes before anything personal goes to an AI company. So would we.
private struct Consent: View {
    var busy: Bool
    var problem: String?
    var agree: () -> Void
    var notNow: () -> Void

    var body: some View {
        Text("What your coach sees").display(34).accessibilityAddTraits(.isHeader)
        VStack(alignment: .leading, spacing: Space.l) {
            Note("bubble.left.and.text.bubble.right.fill", "Your coach is Claude, an AI made by Anthropic. To answer you, and to check in if notifications are on, it's sent your messages, photos, files, plan and logs, and Health and calendar details if you connect them.")
            Note("lock.fill", "Chats pass through our server on the way to Claude. It never stores or logs what's in them. Your backup is locked with a key that only your devices have, so we can't read it. Photos aren't backed up.")
            Note("speaker.wave.2.fill", "Hands-free, a company called ElevenLabs makes the coach's voice. It gets the lines to say out loud, like your next set, never who you are. You can turn the voice off.")
            Note("nosign", "None of it is sold or used for ads.")
            Note("stethoscope", "It's a coach, not a doctor. It can be wrong. Check with a doctor before a new routine, and about anything medical.")
        }
        .card()
        if let problem { Text(problem).font(.ui(.subheadline, .medium)) }
        Button(action: agree) { if busy { ProgressView().tint(.canvas) } else { Text("I agree") } }.buttonStyle(.primary).disabled(busy)
        Button("Not now", action: notNow).buttonStyle(.quiet).disabled(busy)
        LegalLinks()
    }
}

struct Note: View {
    let symbol: String, text: String
    init(_ symbol: String, _ text: String) { self.symbol = symbol; self.text = text }
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        // At the largest sizes the picture goes on top, so the words get the whole width.
        let big = size.isAccessibilitySize
        (big ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.xs)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.m))) {
            Image(systemName: symbol).font(.ui(.footnote)).foregroundStyle(.inkSoft).frame(width: big ? nil : 22).accessibilityHidden(true)
            Text(text).font(.ui(.subheadline)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct LegalLinks: View {
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: Space.m)) : AnyLayout(HStackLayout(spacing: Space.xl))
        layout {
            Link("Privacy", destination: Server.home.appending(path: "privacy"))
            Link("Terms", destination: Server.home.appending(path: "terms"))
            Link("Help", destination: Server.home.appending(path: "support"))
        }
        .font(.ui(.footnote, .semibold)).foregroundStyle(.inkSoft).frame(maxWidth: .infinity, minHeight: 44)
    }
}
