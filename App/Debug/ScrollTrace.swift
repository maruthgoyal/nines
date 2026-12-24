#if DEBUG && os(iOS)
import UIKit

/// Writes down where the chat is on every frame, so a jump shows up as a number instead of a feeling.
/// Debug port: `{"trace":"start"}`, then `{"trace":"stop"}` writes debug/trace.csv.
@MainActor final class ScrollTrace: NSObject {
    static let shared = ScrollTrace()
    private var link: CADisplayLink?, lines: [String] = [], shown: () -> Int = { 0 }
    private weak var scroll: UIScrollView?

    func start(shown: @escaping () -> Int) {
        self.shown = shown; scroll = nil
        lines = ["time,offset,content,height,bottomInset,shownCharacters"]
        link?.invalidate()
        link = CADisplayLink(target: self, selector: #selector(frame)); link?.add(to: .main, forMode: .common)
    }
    func stop(into folder: URL) {
        link?.invalidate(); link = nil
        try? lines.joined(separator: "\n").write(to: folder.appending(path: "trace.csv"), atomically: true, encoding: .utf8)
    }

    func up() { if let s = scroll { s.setContentOffset(CGPoint(x: 0, y: max(0, s.contentOffset.y - 500)), animated: false) } }

    @objc private func frame(_ l: CADisplayLink) {
        if scroll?.window == nil { scroll = find() }
        guard let s = scroll else { return }
        let y = s.layer.presentation()?.bounds.origin.y ?? s.contentOffset.y
        lines.append(String(format: "%.4f,%.1f,%.1f,%.1f,%.1f,%d", l.timestamp, y, s.contentSize.height, s.bounds.height, s.adjustedContentInset.bottom, shown()))
    }

    /// The tallest vertical scroll view that can be touched and is on top.
    private func find() -> UIScrollView? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        var all: [UIScrollView] = []
        func walk(_ v: UIView) {
            guard !v.isHidden, v.alpha > 0.01, v.isUserInteractionEnabled else { return }
            if let s = v as? UIScrollView, !(v is UITextView), s.bounds.height > 200 { all.append(s) }
            v.subviews.forEach(walk)
        }
        windows.forEach(walk)
        return all.last
    }
}
#endif
