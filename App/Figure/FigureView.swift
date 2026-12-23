import SceneKit
import SwiftUI

/// The spinning, pinchable 3D demo.
struct FigureView: UIViewRepresentable {
    let movement: Movement
    var interactive = true
    var playing = true
    var speed = 1.0
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    final class Holder { var scene: FigureScene?; var key = "" }
    func makeCoordinator() -> Holder { Holder() }

    func makeUIView(context: Context) -> SCNView {
        let v = SCNView()
        v.backgroundColor = .clear
        v.antialiasingMode = .multisampling4X
        v.rendersContinuously = true
        v.isPlaying = true
        v.preferredFramesPerSecond = 60
        return v
    }

    func updateUIView(_ v: SCNView, context: Context) {
        let key = "\(movement.id)-\(scheme)"
        if context.coordinator.key != key, let skin = FigureScene.skin {
            let s = FigureScene(movement: movement, look: scheme == .dark ? .dark : .light, skin: skin)
            let pov = context.coordinator.scene?.movement.id == movement.id ? v.pointOfView?.simdTransform : nil
            context.coordinator.scene = s
            context.coordinator.key = key
            v.scene = s.scene
            v.delegate = s
            if let pov { s.camera.simdTransform = pov }
            v.pointOfView = s.camera
        }
        v.allowsCameraControl = interactive
        v.isUserInteractionEnabled = interactive
        if interactive {
            let c = v.defaultCameraController
            c.interactionMode = .orbitTurntable
            c.minimumVerticalAngle = -4
            c.maximumVerticalAngle = 85
            c.inertiaEnabled = true
            if let f = context.coordinator.scene?.focus { c.target = SCNVector3(f) }
        }
        context.coordinator.scene?.playing = playing && !reduceMotion
        context.coordinator.scene?.speed = speed
        v.isAccessibilityElement = true
        v.accessibilityLabel = "3D demo of \(movement.name)"
    }

    static func dismantleUIView(_ v: SCNView, coordinator: Holder) {
        v.delegate = nil
        v.isPlaying = false
        v.scene = nil
    }
}

struct MovementView: View {
    let movement: Movement
    @Environment(\.dismiss) private var dismiss
    @State private var playing = true
    @State private var slow = false
    @State private var reset = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    FigureView(movement: movement, playing: playing, speed: slow ? 0.4 : 1).id(reset)
                        .frame(height: 400).background(Color.surface, in: .rect(cornerRadius: 28, style: .continuous)).clipShape(.rect(cornerRadius: 28, style: .continuous))
                        .overlay(alignment: .bottom) {
                            HStack(spacing: 10) {
                                control(playing ? "Pause" : "Play", playing ? "pause.fill" : "play.fill") { playing.toggle() }
                                control(slow ? "Normal speed" : "Slow motion", slow ? "hare.fill" : "tortoise.fill") { slow.toggle() }
                                control("Reset view", "arrow.counterclockwise") { reset += 1 }
                            }
                            .padding(14)
                        }
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(Array(movement.steps.enumerated()), id: \.offset) { i, s in
                            HStack(alignment: .firstTextBaseline, spacing: 14) {
                                Text("\(i + 1)").font(.display(.headline)).foregroundStyle(Color.ember).frame(width: 20)
                                Text(s)
                            }
                        }
                    }
                    .card(20)
                    VStack(alignment: .leading, spacing: 10) {
                        muscles("Main muscles", movement.primary)
                        if !movement.secondary.isEmpty { muscles("Also working", movement.secondary) }
                    }
                    .padding(.horizontal, 4)
                }
                .padding(16)
            }
            .background(Color.canvas.ignoresSafeArea())
            .navigationTitle(movement.name).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close", systemImage: "xmark") { dismiss() } } }
        }
    }

    private func control(_ name: String, _ symbol: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Image(systemName: symbol).frame(width: 44, height: 44).contentShape(.circle) }
            .foregroundStyle(.primary).glassEffect(.regular.interactive(), in: .circle).accessibilityLabel(name)
    }
    private func muscles(_ title: String, _ m: [Muscle]) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(.secondary).frame(width: 120, alignment: .leading)
            Text(m.map(\.rawValue).joined(separator: ", ").capitalizedFirst)
        }
        .font(.subheadline)
    }
}

/// Shows the demo, or says plainly that there isn't one.
struct ExerciseDemo: View {
    @Environment(AppModel.self) private var app
    let exercise: Exercise
    var height: CGFloat = 260

    var movement: Movement? { MovementLibrary.movement(exercise.movement) ?? MovementLibrary.match(name: exercise.name) }

    var body: some View {
        if let m = movement {
            FigureView(movement: m).frame(height: height)
                .overlay(alignment: .topTrailing) {
                    Button { app.sheet = .movement(m.id) } label: { Image(systemName: "arrow.up.left.and.arrow.down.right").font(.subheadline).frame(width: 44, height: 44).contentShape(.circle) }
                        .foregroundStyle(.secondary).accessibilityLabel("Open demo")
                }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "figure.stand").font(.largeTitle).foregroundStyle(.tertiary)
                Text("No 3D demo for this one yet").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                Button("Ask how to do it") { app.coach.send("How do I do \(exercise.name)? Talk me through it."); if app.showSession { app.sheet = .sessionChat } else { app.tab = .coach } }.font(.subheadline.weight(.semibold))
            }
            .frame(maxWidth: .infinity).frame(height: height)
        }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
