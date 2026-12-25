import SwiftUI

/// The key to the backup, from Settings: the code to write down, or the way back in when the key isn't here.
struct BackupKey: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                if app.backup?.needsKey == true { Unlock { dismiss() } } else {
                    ScreenTitle(title: "Recovery code", beside: true) { CloseButton() }
                    if let code = app.backup?.lock?.code {
                        Text("Only your devices can open your backup. We can't.").foregroundStyle(.inkSoft)
                        // Two groups to a line, the way it's easiest to copy by hand.
                        Text(Self.lines(code)).font(.system(.title2, design: .monospaced).weight(.semibold)).lineSpacing(Space.s).minimumScaleFactor(0.5)
                            .frame(maxWidth: .infinity).card()
                            .accessibilityLabel(code.map { $0 == "-" ? "," : String($0) }.joined(separator: " ")).accessibilityIdentifier("recovery-code")
                        Button { UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: code]], options: [.localOnly: true, .expirationDate: Date.now + 300]); copied = true } label: { Text(copied ? "Copied" : "Copy") }.buttonStyle(.primary)
                        VStack(alignment: .leading, spacing: Space.m) {
                            Note("icloud.fill", "iCloud Keychain brings the key to your next phone by itself, if it's on. Look in iPhone Settings, under your name, then iCloud, then Passwords.")
                            Note("exclamationmark.triangle.fill", "If it's off, or you lose every device, this code is the only way back in. We can't make you a new one.")
                            Note("lock.fill", "Keep it somewhere safe, like your password app. Anyone with it and your Apple Account can open your backup.")
                        }
                        .card()
                    }
                }
            }
            .padding(.horizontal, Space.page).padding(.vertical, Space.xl)
        }
        .onCanvas()
    }

    private static func lines(_ code: String) -> String {
        let g = code.split(separator: "-")
        return stride(from: 0, to: g.count, by: 2).map { g[$0..<min($0 + 2, g.count)].joined(separator: "-") }.joined(separator: "\n")
    }
}

/// They have a backup, and the key to it isn't on this phone.
struct Unlock: View {
    var leave: () -> Void
    @Environment(AppModel.self) private var app
    @State private var code = ""
    @State private var busy = false
    @State private var problem: String?
    @State private var startingOver = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            Text("Your backup is locked").display(34).accessibilityAddTraits(.isHeader)
            Text("Only your devices have the key. On a new phone it comes through iCloud Keychain, which can take a few minutes.").foregroundStyle(.inkSoft)
            Button { run { try await app.openBackup() } } label: { if busy { ProgressView().tint(.canvas) } else { Text("Look again") } }.buttonStyle(.primary).disabled(busy)
            VStack(alignment: .leading, spacing: Space.m) {
                Text("Or type your recovery code").font(.ui(.subheadline, .semibold))
                TextField(text: $code, prompt: Text("7 groups of 4").foregroundStyle(.inkSoft), axis: .vertical) { Text("Recovery code") }
                    .font(.system(.body, design: .monospaced)).textInputAutocapitalization(.characters).autocorrectionDisabled().lineLimit(1...3)
                    .padding(Space.m).frame(minHeight: 50).background(Color.surface, in: .corner(.button))
                    .overlay { RoundedRectangle(cornerRadius: Corner.button.rawValue).inset(by: 0.5).stroke(Color.hairline) }.accessibilityIdentifier("recovery-field")
                Button("Unlock") { run { try await app.unlock(code: code) } }.buttonStyle(QuietButton(height: 50)).disabled(busy || code.count < 28)
            }
            .card()
            if let problem { Text(problem).font(.ui(.subheadline, .medium)) }
            Button("Start a new backup") { startingOver = true }.buttonStyle(.admit).disabled(busy)
                .confirmationDialog("Start a new backup?", isPresented: $startingOver, titleVisibility: .visible) {
                    Button("Delete the old one", role: .destructive) { run { try await app.startBackupOver() } }
                } message: { Text("The old backup is deleted for good. Do this only if every device with the key is gone and you don't have the code. The new one starts with what's on this phone.") }
            Button("Not now", action: leave).buttonStyle(.quiet).disabled(busy)
        }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        busy = true
        problem = nil
        Task {
            do { try await work() } catch is NeedsKey { problem = "The key isn't here yet." } catch { problem = error.spoken }
            busy = false
        }
    }
}
