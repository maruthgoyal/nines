import PhotosUI
import SwiftUI

/// Snap it, say it, done. The coach does the numbers.
struct FoodSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var photo: Attachment?
    @State private var picked: PhotosPickerItem?
    @State private var camera = false
    @State private var problem: String?
    @FocusState private var focused: Bool

    private var usual: [FoodEntry] {
        var seen = Set<String>()
        return app.store.foods.sorted { $0.at > $1.at }.filter { seen.insert($0.title.lowercased()).inserted }.prefix(6).map { $0 }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if let photo {
                        AttachmentThumb(attachment: photo, size: 200).frame(maxWidth: .infinity)
                            .overlay(alignment: .bottom) { Button("Remove photo") { self.photo = nil }.font(.subheadline.weight(.semibold)).padding(.horizontal, 14).frame(minHeight: 36).background(.regularMaterial, in: .capsule).padding(10) }
                    } else {
                        HStack(spacing: 12) {
                            if UIImagePickerController.isSourceTypeAvailable(.camera) { Button { camera = true } label: { tile("Snap it", "camera.fill") }.buttonStyle(.plain) }
                            PhotosPicker(selection: $picked, matching: .images) { tile("Pick a photo", "photo.fill") }.buttonStyle(.plain)
                        }
                    }
                    TextField(photo == nil ? "Or just say what you ate" : "Anything I can't see? Oil, sauce, seconds", text: $text, axis: .vertical).lineLimit(2...5).focused($focused).padding(18).background(Color.surface, in: .rect(cornerRadius: 22, style: .continuous))
                    if let problem { Text(problem).font(.subheadline).foregroundStyle(.secondary) }
                    if !usual.isEmpty, photo == nil, text.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            SectionTitle("Same again")
                            VStack(spacing: 0) {
                                ForEach(Array(usual.enumerated()), id: \.element.id) { i, f in
                                    if i > 0 { Divider().padding(.leading, 18) }
                                    Button {
                                        app.store.saveFood(FoodEntry(at: .now, title: f.title, detail: f.detail, nutrients: f.nutrients, estimated: f.estimated))
                                        Haptics.success()
                                        dismiss()
                                    } label: {
                                        HStack {
                                            Text(f.title).multilineTextAlignment(.leading)
                                            Spacer()
                                            if let k = f.nutrients["kcal"] { Text("\(Fmt.number(k.rounded())) kcal").font(.subheadline).foregroundStyle(.secondary).monospacedDigit() }
                                            Image(systemName: "plus").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ember)
                                        }
                                        .padding(.horizontal, 18).frame(minHeight: 52).contentShape(.rect)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .background(Color.surface, in: .rect(cornerRadius: 24, style: .continuous))
                        }
                    }
                }
                .padding(20)
            }
            .background(Color.canvas.ignoresSafeArea())
            .navigationTitle("Add food").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Close", systemImage: "xmark") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                if photo != nil || !text.isEmpty { Button("Log it") { send() }.buttonStyle(.primary).padding(20).disabled(app.coach.isWorking) }
            }
            .onChange(of: picked) { _, p in
                guard let p else { return }
                Task {
                    if let d = try? await p.loadTransferable(type: Data.self), let i = UIImage(data: d), let a = try? Media.photo(i, name: "Meal") { photo = a } else { problem = "That photo wouldn't load." }
                    picked = nil
                }
            }
            .fullScreenCover(isPresented: $camera) { CameraPicker(onImage: { photo = try? Media.photo($0, name: "Meal") }).ignoresSafeArea() }
        }
    }

    private func tile(_ t: String, _ s: String) -> some View {
        VStack(spacing: 10) { Image(systemName: s).font(.title2).foregroundStyle(Color.ember); Text(t).font(.headline) }
            .frame(maxWidth: .infinity, minHeight: 120).background(Color.surface, in: .rect(cornerRadius: 24, style: .continuous)).contentShape(.rect)
    }

    private func send() {
        app.coach.send(text.isEmpty ? "Log this meal" : "Log this food: \(text)", attachments: photo.map { [$0] } ?? [])
        dismiss()
        if !app.showSession { app.tab = .coach }
    }
}
