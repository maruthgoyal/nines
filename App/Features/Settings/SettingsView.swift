import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var hasKey = Keychain.claudeKey != nil
    @State private var editingKey = false
    @State private var checking = false
    @State private var problem: String?
    @State private var confirmWipe = false
    @State private var confirmLeave = false

    var body: some View {
        NavigationStack {
            Form {
                if app.store.isDemo {
                    Section {
                        Text("You're in the demo. Everything here is sample data.")
                        Button("Leave the demo") { confirmLeave = true }
                    }
                } else { brain }
                Section {
                    toggle("Apple Health", on: app.store.prefs.healthConnected, note: "Demo mode keeps away from your real Health data.") { problem = await app.connectHealth() }
                    if app.store.prefs.healthConnected { Toggle("Save workouts to Health", isOn: pref(\.saveWorkoutsToHealth)) }
                    toggle("Calendar", on: app.store.prefs.calendarConnected, note: "Demo mode keeps away from your real calendar.") { if await !app.connectCalendar() { problem = "Calendar access is off. Turn it on in the Settings app." } }
                    toggle("Notifications", on: app.store.prefs.notifications, note: nil) { if await !app.connectNotifications() { problem = "Notifications are off. Turn them on in the Settings app." } }
                } header: { Text("Connections") } footer: {
                    Text(problem ?? "Whoop, Oura, Garmin, scales and most apps can sync into Apple Health, and your coach reads them there.")
                }
                Section("Coach") {
                    Toggle("Checks in on its own", isOn: pref(\.proactive))
                    Picker("Thinks", selection: pref(\.effort)) {
                        Text("Quick").tag("low")
                        Text("Balanced").tag("medium")
                        Text("Deep, costs more").tag("high")
                    }
                }
                Section("Training") {
                    Picker("Weights", selection: Binding(get: { app.store.profile.weightUnit }, set: { v in app.store.updateProfile { $0.weightUnit = v } })) { Text("kg").tag("kg"); Text("lb").tag("lb") }
                    Picker("Reliability target", selection: Binding(get: { app.store.profile.reliabilityTarget }, set: { v in app.store.updateProfile { $0.reliabilityTarget = v } })) {
                        ForEach(targets, id: \.self) { Text(Fmt.percent($0)).tag($0) }
                    }
                    Toggle("Timer sounds", isOn: pref(\.sounds))
                }
                if !app.store.profile.facts.isEmpty {
                    Section("What your coach remembers") {
                        ForEach(app.store.profile.facts) { Text($0.text) }
                            .onDelete { i in app.store.updateProfile { $0.facts.remove(atOffsets: i) } }
                    }
                }
                if !app.store.isDemo {
                    Section { Button("Erase everything", role: .destructive) { confirmWipe = true } }
                }
            }
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close", systemImage: "xmark") { dismiss() } } }
            .confirmationDialog("Leave the demo?", isPresented: $confirmLeave, titleVisibility: .visible) {
                Button("Leave") { dismiss(); app.leave() }
            } message: { Text("The sample data goes away. You can connect your own coach next.") }
            .confirmationDialog("Erase everything?", isPresented: $confirmWipe, titleVisibility: .visible) {
                Button("Erase everything", role: .destructive) { dismiss(); app.store.wipe(); Keychain.setClaudeKey(nil); app.leave() }
            } message: { Text("Your plan, logs, workouts, photos, chat and Claude key are deleted from this phone. Anything already saved to Apple Health stays there. This can't be undone.") }
        }
    }

    private var targets: [Double] { Array(Set([0.7, 0.8, 0.85, 0.9, 0.95, 0.99, app.store.profile.reliabilityTarget])).sorted() }

    private var brain: some View {
        Section {
            if hasKey, !editingKey {
                LabeledContent("Claude key") { Text("In your Keychain") }
                Button("Change key") { editingKey = true }
                Button("Remove key", role: .destructive) { _ = Keychain.setClaudeKey(nil); hasKey = false }
            } else {
                SecureField("sk-ant-…", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(checking ? "Checking" : "Save key") {
                    checking = true
                    Task {
                        problem = await KeyField.save(key)
                        checking = false
                        if problem == nil { key = ""; hasKey = true; editingKey = false }
                    }
                }
                .disabled(key.count < 20 || checking)
            }
        } header: { Text("Brain") } footer: { Text("Your messages, photos, files, logs and any Health summaries your coach reads go to Anthropic with your key.") }
    }

    private func pref<T>(_ k: WritableKeyPath<Prefs, T>) -> Binding<T> {
        Binding(get: { app.store.prefs[keyPath: k] }, set: { v in app.store.updatePrefs { $0[keyPath: k] = v } })
    }

    @ViewBuilder private func toggle(_ name: String, on: Bool, note: String?, connect: @escaping () async -> Void) -> some View {
        LabeledContent(name) {
            if on { Text("On") }
            else { Button("Connect") { if app.store.isDemo, let note { problem = note } else { problem = nil; Task { await connect() } } } }
        }
    }
}
