#if os(iOS) && DEBUG
import UIKit

/// Opens one page for a screenshot: `-pfPage today`, `scratchpad` or `note`, each also with `-end` (scrolled down),
/// `voice`, `settings`, `family` (its page in Settings), `sounds` (Settings at Touch and sound), `insights` or `listening` (Continuous dictation). The records were put there before.
@MainActor
enum SamplePage {
    static let name = UserDefaults.standard.string(forKey: "pfPage")

    enum Place { case top, soundSwitches, end }

    /// Tells `scripts/app-pictures.py` that the page is up, so it does not have to guess.
    static func isUp(at place: Place = .top) async {
        if place != .top {
            // Rows get their height as they come into view, so the end moves a few times.
            for _ in 0..<8 {
                try? await Task.sleep(for: .milliseconds(300))
                scroll(to: place)
            }
        }
        FileManager.default.createFile(atPath: NSTemporaryDirectory() + "pf-page-is-up", contents: nil)
    }

    private static func scroll(to place: Place) {
        func all(in view: UIView) -> [UIScrollView] { ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap(all) }
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        for view in windows.flatMap(all) where view.window != nil {
            if place == .soundSwitches {
                // Touch and sound is the second section of Settings.
                if let list = view as? UICollectionView, list.numberOfSections > 1, list.numberOfItems(inSection: 1) > 0 {
                    list.scrollToItem(at: IndexPath(item: 0, section: 1), at: .centeredVertically, animated: false)
                }
            } else {
                let end = view.contentSize.height + view.adjustedContentInset.bottom - view.bounds.height
                if end > -view.adjustedContentInset.top { view.setContentOffset(CGPoint(x: view.contentOffset.x, y: end), animated: false) }
            }
        }
    }

    static func show(in host: SessionHost) async {
        guard let name else { return }
        switch name.replacingOccurrences(of: "-end", with: "") {
        case "today": host.go(to: .tab(.today))
        case "scratchpad": host.go(to: .tab(.scratchpad))
        case "note":
            host.go(to: .tab(.scratchpad))
            if let first = host.records.rows(in: .notes).first { host.records.open(first.id) }
        case "voice": host.go(to: .tab(.myVoice))
        case "settings", "sounds": host.go(to: .side(.settings))
        case "family":
            host.go(to: .side(.settings))
            host.settingsPage = .family
        case "insights": host.go(to: .side(.insights))
        case "listening": host.pretendDictation(seconds: 74)
        default: break
        }
        await isUp(at: name == "sounds" ? .soundSwitches : name.hasSuffix("-end") ? .end : .top)
    }
}
#endif
