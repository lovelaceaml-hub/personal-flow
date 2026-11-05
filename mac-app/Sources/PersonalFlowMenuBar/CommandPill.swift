import AppKit
import PersonalFlowCore

/// The overlay pill Command Mode shows while it is reading, listening, and working
/// (PLAN.md Phase 4: *overlay pill "Command…"*).
///
/// **It must never take focus.** The whole feature ends in a synthesised ⌘V into the app
/// Anthony was already in; a window that activates would move the keyboard focus and the
/// rewrite would land in the pill instead of his document. Three things enforce that
/// together, and all three are load-bearing:
///
/// - `.nonactivatingPanel` — clicking it cannot activate the app;
/// - `ignoresMouseEvents = true` — it cannot be clicked at all, so there is nothing to
///   mis-handle. Esc is the cancel, from the event tap, which works wherever he is typing;
/// - `orderFrontRegardless()` rather than `makeKeyAndOrderFront` — shown without ever
///   asking to be key.
///
/// It also shows elapsed seconds. That is not decoration either: a command runs the long
/// model over a whole selection and can take several seconds cold, and a status line that
/// never changes is indistinguishable from a hung app.
@MainActor
final class CommandPill {

    private var panel: NSPanel?
    private var label: NSTextField?
    private var ticker: Timer?
    private var state: CommandPillState = .readingSelection
    private var startedAt: Date?

    func show(_ state: CommandPillState) {
        self.state = state
        if state == .listening, startedAt == nil {
            startedAt = Date()
        }
        ensurePanel()
        refreshText()
        panel?.orderFrontRegardless()
        startTicking()
    }

    func hide() {
        ticker?.invalidate()
        ticker = nil
        startedAt = nil
        panel?.orderOut(nil)
    }

    // MARK: - Panel

    private func ensurePanel() {
        guard panel == nil else {
            position()
            return
        }
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 260, height: 44),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.collectionBehavior = [
            .canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle
        ]

        let background = NSVisualEffectView(frame: panel.contentView?.bounds ?? .zero)
        background.material = .hudWindow
        background.blendingMode = .behindWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 22
        background.layer?.masksToBounds = true
        background.autoresizingMask = [.width, .height]

        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .labelColor
        label.alignment = .center
        label.frame = NSRect(x: 12, y: 13, width: 236, height: 18)
        label.autoresizingMask = [.width]
        background.addSubview(label)

        panel.contentView = background
        self.panel = panel
        self.label = label
        position()
    }

    /// Bottom-centre of whichever screen holds the mouse — where he is working, not where
    /// the menu bar happens to be.
    private func position() {
        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(
            x: frame.midX - size.width / 2,
            y: frame.minY + 96
        ))
    }

    private func startTicking() {
        guard ticker == nil else { return }
        // `.common` so the countdown keeps moving while a menu is open — the Phase 3 timer
        // lesson in docs/HANDOFF.md.
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshText() }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func refreshText() {
        let elapsed = startedAt.map { Int(Date().timeIntervalSince($0)) } ?? 0
        let seconds = elapsed > 0 ? "  \(elapsed)s" : ""
        switch state {
        case .readingSelection:
            label?.stringValue = "Command… reading selection"
        case .listening:
            label?.stringValue = "Command… listening\(seconds)   Esc to cancel"
        case .working:
            label?.stringValue = "Command… rewriting\(seconds)"
        }
    }
}
