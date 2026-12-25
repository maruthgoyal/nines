import SwiftUI

/// Everything saved here in one file for the new Nines, and keeping this one quiet after that.
struct MoveSettings: View {
    @Environment(AppModel.self) private var app
    @State private var making = false
    @State private var problem: String?
    @State private var offer = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            SectionTitle("The new Nines")
            Rows {
                Button(action: make) {
                    HStack(spacing: Space.m) {
                        VStack(alignment: .leading, spacing: Space.hair) {
                            Text("Move to the new Nines")
                            Text(making ? "Making the file" : "Everything here, in one file").font(.ui(.footnote)).foregroundStyle(.inkSoft)
                        }
                        Spacer(minLength: 0)
                        if making { ProgressView() } else { Image(systemName: "square.and.arrow.up").font(.icon(16, .semibold)).foregroundStyle(.inkSoft) }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(.plain).disabled(making).accessibilityIdentifier("move-out")
                Toggle("Stop reminders here", isOn: Binding(get: { app.remindersOff != nil }, set: { app.stopReminders($0) }))
            }
            if let problem { Text(problem).font(.ui(.subheadline, .medium)).accessibilityIdentifier("move-problem") }
            Text("Send the file to yourself or save it to Files, then open it from the new Nines. Your Claude key and your Mac's address aren't in it.").font(.ui(.footnote)).foregroundStyle(.inkSoft)
            if app.remindersOff != nil {
                Text("No check-ins here, and your coach doesn't text you first. Workout and kitchen timers still ring. Nothing is deleted.").font(.ui(.footnote)).foregroundStyle(.inkSoft)
                if app.macMayStillText { Text("Your Mac hasn't heard yet, so it may still text you. It's told as soon as this app can reach it.").font(.ui(.footnote, .medium)) }
            }
        }
        .confirmationDialog("Stop reminders here?", isPresented: $offer, titleVisibility: .visible) {
            Button("Stop reminders here") { app.stopReminders(true) }
            Button("Keep them", role: .cancel) { }
        } message: { Text("With both apps on this phone you'd get everything twice. Nothing here is deleted, and you can turn them back on in Settings.") }
    }

    private func make() {
        making = true; problem = nil
        Task {
            do { try await MoveOut.make(app.store.records); ShareSheet.open(MoveOut.file) { shared in MoveOut.delete(); if shared, app.remindersOff == nil { offer = true } } } catch { problem = MoveOut.problem(error) }
            making = false
        }
    }
}

/// The system's own share sheet. Unlike a ShareLink it says when it's done, so the file can go.
/// Shown the UIKit way: inside a SwiftUI sheet it came up empty.
enum ShareSheet {
    @MainActor static func open(_ url: URL, done: @escaping @MainActor (_ shared: Bool) -> Void) {
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        guard var top = window?.rootViewController else { return done(false) }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        let c = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        // Everything about them doesn't belong on the clipboard, and a paste could come after the file is gone.
        c.excludedActivityTypes = [.copyToPasteboard]
        c.completionWithItemsHandler = { kind, completed, _, _ in
            // Backing out of Files or Mail leads back to this sheet, which still needs the file.
            if completed || kind == nil { done(completed) }
        }
        top.present(c, animated: true)
    }
}
