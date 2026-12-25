import SwiftUI

/// One way to answer a question.
struct Answer {
    enum Kind { case main, erases }
    let title: String
    var kind = Kind.main
    let run: () -> Void
    init(_ title: String, _ kind: Kind = .main, run: @escaping () -> Void) { self.title = title; self.kind = kind; self.run = run }
}

extension View {
    /// Asks before something big, in a sheet from the bottom. Pulling it down means `stay`.
    func question(_ title: String, isPresented: Binding<Bool>, message: String? = nil, stay: String, answers: [Answer]) -> some View {
        modifier(Question(title: title, isPresented: isPresented, message: message, stay: stay, answers: answers))
    }
}

private struct Question: ViewModifier {
    let title: String
    @Binding var isPresented: Bool
    let message: String?, stay: String, answers: [Answer]
    /// What they picked. It happens once the sheet is gone, so whatever comes next has the screen to itself.
    @State private var picked: (() -> Void)?

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented) { let run = picked; picked = nil; run?() } content: {
            QuestionSheet(title: title, message: message, stay: stay, answers: answers) { run in picked = run; isPresented = false }
        }
    }
}

private struct QuestionSheet: View {
    let title: String, message: String?, stay: String, answers: [Answer]
    let pick: ((() -> Void)?) -> Void
    @State private var height: CGFloat = 320

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).display(28).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                if let message { Text(message.tied).font(.ui(.body)).foregroundStyle(.inkSoft).fixedSize(horizontal: false, vertical: true).padding(.top, Space.s) }
                VStack(spacing: Space.m) {
                    ForEach(answers, id: \.title) { a in
                        if a.kind == .erases { Button(a.title) { pick(a.run) }.buttonStyle(ErasesButton()) } else { Button(a.title) { pick(a.run) }.buttonStyle(SolidButton(height: 56)) }
                    }
                    Button { pick(nil) } label: { Text(stay).display(18, .bold).multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 56).contentShape(.rect) }.buttonStyle(.plain).accessibilityIdentifier("stay")
                }
                .padding(.top, Space.xl)
            }
            .padding(.horizontal, Space.page).padding(.top, Space.xxl).padding(.bottom, Space.s).frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize).foregroundStyle(.ink)
        .presentationDetents([.height(height)]).presentationDragIndicator(.visible).presentationBackground(Color.canvas)
    }
}

/// Throws something away. Never filled, so it doesn't pull the eye.
struct ErasesButton: ButtonStyle {
    var height: CGFloat = 56
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.display(18, .bold).foregroundStyle(Cloth.crimson.digit).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.5)
            .padding(.horizontal, Space.m).frame(maxWidth: .infinity, minHeight: height)
            .background(Color.raised, in: .corner(.button)).scaleEffect(configuration.isPressed ? 0.97 : 1).animation(.quick, value: configuration.isPressed)
    }
}
