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

    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    ScreenTitle(title: "Add food", beside: true) { CloseButton() }
                    if let photo {
                        AttachmentThumb(attachment: photo, size: 200).frame(maxWidth: .infinity)
                            .overlay(alignment: .bottom) { Button("Remove photo") { self.photo = nil }.font(.ui(.subheadline, .semibold)).padding(.horizontal, Space.m).frame(minHeight: 44).background(Color.surface, in: .corner(.button)).padding(Space.s) }
                    } else {
                        HStack(spacing: Space.m) {
                            if UIImagePickerController.isSourceTypeAvailable(.camera) { Button { camera = true } label: { tile("Snap it", "camera.fill") }.buttonStyle(.plain) }
                            PhotosPicker(selection: $picked, matching: .images) { tile("Pick a photo", "photo.fill") }.buttonStyle(.plain)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    TextField(text: $text, prompt: Text(photo == nil ? "Or just say what you ate" : "Anything I can't see? Oil, sauce, seconds").foregroundStyle(.inkSoft), axis: .vertical) { Text("What you ate") }.lineLimit(2...5).focused($focused).padding(Space.l).background(Color.surface, in: .corner(.card))
                    if let problem { Text(problem).font(.ui(.subheadline)).foregroundStyle(.inkSoft) }
                    if !usual.isEmpty, photo == nil, text.isEmpty {
                        VStack(alignment: .leading, spacing: Space.m) {
                            SectionTitle("Same again")
                            VStack(spacing: 0) {
                                ForEach(Array(usual.enumerated()), id: \.element.id) { i, f in
                                    if i > 0 { Divider().padding(.leading, Space.l) }
                                    Button {
                                        let again = FoodEntry(at: .now, title: f.title, detail: f.detail, nutrients: f.nutrients, estimated: f.estimated)
                                        app.store.saveFood(again)
                                        if let m = app.replacing { try? app.store.replaced(m, with: again.id) }
                                        Haptics.success()
                                        dismiss()
                                    } label: {
                                        let row = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                                        HStack {
                                            row {
                                                Text(f.title.label()).multilineTextAlignment(.leading)
                                                if !type.isAccessibilitySize { Spacer() }
                                            if let k = f.nutrients["kcal"] { Text("\(Fmt.number(k.rounded())) kcal").font(.ui(.subheadline)).foregroundStyle(.inkSoft).monospacedDigit() }
                                            }
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            Image(systemName: "plus").font(.ui(.subheadline, .semibold)).foregroundStyle(Color.ink)
                                        }
                                        .padding(.horizontal, Space.l).frame(minHeight: 52).contentShape(.rect)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .background(Color.surface, in: .corner(.card))
                        }
                    }
                }
                .padding(Space.page)
            }
            .scrollDismissesKeyboard(.interactively)
            .onCanvas()
            .toolbarVisibility(.hidden, for: .navigationBar)
            .fades(photo != nil || !text.isEmpty).safeAreaInset(edge: .bottom, spacing: 0) {
                if photo != nil || !text.isEmpty { Button("Log it") { send() }.buttonStyle(.cloth(app.foodCloth)).padding(.horizontal, Space.page).padding(.vertical, Space.s).pinned().disabled(app.coach.isWorking) }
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
        VStack(spacing: Space.s) { Image(systemName: s).font(.ui(.title2)).foregroundStyle(Color.ink); Text(t).font(.ui(.headline)) }
            .frame(maxWidth: .infinity, minHeight: 120, maxHeight: .infinity).background(Color.surface, in: .corner(.card)).contentShape(.rect)
    }

    private func send() {
        // The coach works out the numbers. The planned meal is settled either way.
        if let m = app.replacing { try? app.store.replaced(m, with: nil) }
        app.coach.send(text.isEmpty ? "Log this meal" : "Log this food: \(text)", attachments: photo.map { [$0] } ?? [])
        dismiss()
        if !app.showSession { app.tab = .coach }
    }
}

extension AppModel {
    /// The cloth of the promise that food counts towards.
    var foodCloth: Cloth { (store.commitments.first { $0.check?.source == "food" && $0.isActive(on: .today) } ?? store.commitments.first { $0.kind == "nutrition" && $0.isActive(on: .today) })?.cloth ?? .crimson }
}
