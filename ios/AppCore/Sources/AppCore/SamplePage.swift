#if os(iOS) && DEBUG
import Foundation

/// Opens one page for a screenshot: `-pfPage today`, `today-end` (the list scrolled down), `scratchpad`, `scratchpad-end`, `note`,
/// `voice`, `settings`, `sounds` (Settings at Touch and sound), `insights` or `listening` (Continuous dictation). The records were put there before.
@MainActor
enum SamplePage {
    static let name = UserDefaults.standard.string(forKey: "pfPage")
    static var showsEnd: Bool { name?.hasSuffix("-end") == true }

    /// Tells `scripts/app-pictures.py` that the page is up, so it does not have to guess.
    static func isUp() { FileManager.default.createFile(atPath: NSTemporaryDirectory() + "pf-page-is-up", contents: nil) }

    static func show(in host: SessionHost) {
        guard name != nil else { return }
        defer { isUp() }
        switch name {
        case "today", "today-end": host.go(to: .tab(.today))
        case "scratchpad", "scratchpad-end": host.go(to: .tab(.scratchpad))
        case "note":
            host.go(to: .tab(.scratchpad))
            if let first = host.records.rows(in: .notes).first { host.records.open(first.id) }
        case "voice": host.go(to: .tab(.myVoice))
        case "settings", "sounds": host.go(to: .side(.settings))
        case "insights": host.go(to: .side(.insights))
        case "listening": host.pretendDictation(seconds: 74)
        default: break
        }
    }
}
#endif
