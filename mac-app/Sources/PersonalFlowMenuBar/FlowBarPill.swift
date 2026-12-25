import AppKit
import PersonalFlowContracts
import SwiftUI

@MainActor
@Observable
final class FlowPillModel {
    enum Mode: Equatable {
        case hidden
        case recording(isHandsFree: Bool, appLabel: String, toneName: String, micName: String, elapsedSeconds: Int, maxSeconds: Int)
        case commandRecording(appLabel: String, selectionPreview: String, elapsedSeconds: Int, maxSeconds: Int, trouble: String?)
        /// One command for the Mac. `question` is set while it waits for a yes.
        case control(appLabel: String, question: String?)
        case processing(stage: String)
        case toast(message: String, actionTitle: String?, isError: Bool)
    }

    var mode: Mode = .hidden
    var levels: [Float] = Array(repeating: 0.08, count: 22)
    /// The choices in the menu that is on screen: for a dictation, or for selected text.
    var styles: [ToneProfile] = []
    var styleID = ToneProfile.automaticID
    var defaultStyleID = ToneProfile.automaticID
    /// Set while Automatic is tuned to an app: the app, and the style that would go further there.
    struct Tuned { let app, style: String }
    var tuned: Tuned?
    var liveTranscript: String = ""

    var onStop: (() -> Void)?
    var onCancel: (() -> Void)?
    var onApprove: (() -> Void)?
    var onToastAction: (() -> Void)?
    var onPickStyle: ((String) -> Void)?
    var onUseSuited: (() -> Void)?
    var onMakeDefault: (() -> Void)?
    var onRewrite: ((ToneProfile) -> Void)?

    func pushLevel(_ level: Float) {
        var next = levels
        if !next.isEmpty { next.removeFirst() }
        next.append(max(0.08, min(1.0, level)))
        levels = next
    }

    func resetLevels() {
        levels = Array(repeating: 0.08, count: 22)
    }
}

struct FlowPillView: View {
    let model: FlowPillModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 8) {
            if showLiveCaption {
                LiveCaptionCard(text: model.liveTranscript)
            }

            HStack(spacing: 12) {
                switch model.mode {
                case .hidden:
                    EmptyView()

                case .recording(let handsFree, let appLabel, let toneName, let micName, let elapsed, let maxSec):
                    Circle()
                        .fill(Color.red)
                        .frame(width: 8, height: 8)
                        .shadow(color: .red.opacity(0.6), radius: 4)

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(handsFree ? "Flow Locked" : "Listening")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                            // "Automatic for Mail" already names the app.
                            if !appLabel.isEmpty, model.tuned == nil {
                                Text("· \(appLabel)")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.65))
                                    .lineLimit(1)
                            }
                            styleMenu(model.tuned.map { "\(toneName) for \($0.app)" } ?? toneName)
                        }
                        Text(micName)
                            .font(.system(size: 10, weight: .regular))
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                            .frame(maxWidth: 220, alignment: .leading)
                    }

                    WaveformBars(levels: model.levels, reduceMotion: reduceMotion)

                    Text(formatTime(elapsed, maxSeconds: maxSec))
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(maxSec - elapsed <= 60 ? Color.orange : .white.opacity(0.75))

                    if handsFree {
                        Button {
                            model.onStop?()
                        } label: {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(.green)
                        }
                        .buttonStyle(.plain)
                        .help("Finish & Paste")
                    }

                    Button {
                        model.onCancel?()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 17))
                            .foregroundStyle(.white.opacity(0.65))
                    }
                    .buttonStyle(.plain)
                    .help("Cancel (Esc)")

                case .commandRecording(let appLabel, let selectionPreview, let elapsed, let maxSec, let trouble):
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(FlowTheme.accent.color(for: .dark))

                    VStack(alignment: .leading, spacing: 1) {
                        Text(appLabel.isEmpty ? "Voice Edit" : "Edit · \(appLabel)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                        if let detail = trouble ?? (selectionPreview.isEmpty ? nil : "“\(selectionPreview)”") {
                            Text(detail)
                                .font(.system(size: 10))
                                .foregroundStyle(.white.opacity(0.6))
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: 160, alignment: .leading)

                    WaveformBars(levels: model.levels, reduceMotion: reduceMotion, tint: FlowTheme.accent.color(for: .dark))

                    Text(formatTime(elapsed, maxSeconds: maxSec))
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.75))

                    if !model.styles.isEmpty {
                        Menu {
                            ForEach(model.styles) { style in
                                Button(style.mayAddWords ? "\(style.name) (may add words)" : style.name) { model.onRewrite?(style) }
                            }
                        } label: {
                            Image(systemName: "sparkles")
                                .font(.system(size: 13))
                                .foregroundStyle(FlowTheme.accent.color(for: .dark))
                                .padding(5)
                                .background(.white.opacity(0.12), in: Circle())
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .help("Rewrite in a style")
                        .accessibilityLabel("Rewrite in a style")
                    }

                    Button {
                        model.onCancel?()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 17))
                            .foregroundStyle(.white.opacity(0.65))
                    }
                    .buttonStyle(.plain)

                case .control(let appLabel, let question):
                    Image(systemName: "cursorarrow.rays")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(FlowTheme.accent.color(for: .dark))
                    if let question {
                        Text(question)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(5)
                            .frame(width: Self.questionWidth(question), alignment: .leading)
                        Button("Do It") { model.onApprove?() }
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(.white.opacity(0.18), in: Capsule())
                            .foregroundStyle(.white)
                            .buttonStyle(.plain)
                            .help("Return")
                    } else {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Control the Mac")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                            Text(appLabel.isEmpty ? "Say one command" : "Say one command · \(appLabel)")
                                .font(.system(size: 10))
                                .foregroundStyle(.white.opacity(0.6))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: 220, alignment: .leading)
                        WaveformBars(levels: model.levels, reduceMotion: reduceMotion, tint: FlowTheme.accent.color(for: .dark))
                    }
                    Button { model.onCancel?() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 17))
                            .foregroundStyle(.white.opacity(0.65))
                    }
                    .buttonStyle(.plain)
                    .help("Cancel (Esc)")
                    .accessibilityLabel("Cancel")

                case .processing(let stage):
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                    Text(stage)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white)

                case .toast(let message, let actionTitle, let isError):
                    Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(isError ? .orange : .green)
                    Text(message)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 420, alignment: .leading)
                    if let actionTitle {
                        Button(actionTitle) {
                            model.onToastAction?()
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.white.opacity(0.18), in: Capsule())
                        .foregroundStyle(.white)
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.black.opacity(0.84))
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(.white.opacity(0.16), lineWidth: 0.75)
                    )
            )
            .shadow(color: .black.opacity(0.35), radius: 16, y: 6)
        }
        .padding(8)
    }

    /// The style of this dictation, always by name. A click opens the others.
    private func styleMenu(_ name: String) -> some View {
        Menu {
            if let tuned = model.tuned {
                Section("Automatic is tuned for \(tuned.app)") {
                    Button("Always use \(tuned.style) in \(tuned.app)") { model.onUseSuited?() }
                }
            }
            StyleMenuItems(styles: model.styles, selected: model.styleID, pick: { model.onPickStyle?($0) },
                           makeDefault: model.styleID == model.defaultStyleID ? nil : { model.onMakeDefault?() })
        } label: {
            HStack(spacing: 3) {
                Text(name)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 7, weight: .bold))
            }
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(.white.opacity(0.14), in: Capsule())
            .foregroundStyle(.white.opacity(0.9))
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Style for this dictation")
        .accessibilityLabel("Style")
        .accessibilityValue(name)
    }

    private var showLiveCaption: Bool {
        guard !model.liveTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        switch model.mode {
        case .recording, .commandRecording:
            return true
        case .control(_, let question):
            return question == nil
        case .hidden, .processing, .toast:
            return false
        }
    }

    /// A yes must not cover words that were cut off. The panel asks for the ideal size, which is one
    /// line, so a long question needs a fixed width before it wraps.
    private static func questionWidth(_ question: String) -> CGFloat? {
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        return (question as NSString).size(withAttributes: [.font: font]).width > 320 ? 320 : nil
    }

    private func formatTime(_ seconds: Int, maxSeconds: Int) -> String {
        let mins = seconds / 60
        let secs = seconds % 60
        if maxSeconds >= 600 && seconds >= 60 {
            return String(format: "%d:%02d / %d:00", mins, secs, maxSeconds / 60)
        }
        return String(format: "%d:%02d", mins, secs)
    }
}

private struct LiveCaptionCard: View {
    let text: String

    var body: some View {
        // One size from the first word to the last. The panel takes its size from this card, so a card
        // that grew would move the pill, and one that reported less than it drew would push it off the panel.
        LiveWords(text, font: NSFont.systemFont(ofSize: 13.5, weight: .medium), maxLines: 3)
            .foregroundStyle(.white.opacity(0.95))
            .frame(width: 440)
            .fixedSize()
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.black.opacity(0.86))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(.white.opacity(0.16), lineWidth: 0.75)
                    )
            )
            .shadow(color: .black.opacity(0.32), radius: 12, y: 4)
    }
}

private struct WaveformBars: View {
    let levels: [Float]
    let reduceMotion: Bool
    var tint: Color = .white

    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(Array(levels.enumerated()), id: \.offset) { _, lvl in
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(tint.opacity(0.88))
                    .frame(width: 2.5, height: reduceMotion ? 10 : CGFloat(4 + lvl * 18))
            }
        }
        .frame(height: 22)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: levels)
    }
}

@MainActor
final class FlowBarPill {
    private let model = FlowPillModel()
    private var panel: NSPanel?
    private var hideWork: Task<Void, Never>?

    var onStop: (() -> Void)? {
        get { model.onStop }
        set { model.onStop = newValue }
    }
    var onCancel: (() -> Void)? {
        get { model.onCancel }
        set { model.onCancel = newValue }
    }
    var onApprove: (() -> Void)? {
        get { model.onApprove }
        set { model.onApprove = newValue }
    }
    var onPickStyle: ((String) -> Void)? {
        get { model.onPickStyle }
        set { model.onPickStyle = newValue }
    }
    var onUseSuited: (() -> Void)? {
        get { model.onUseSuited }
        set { model.onUseSuited = newValue }
    }
    var onMakeDefault: (() -> Void)? {
        get { model.onMakeDefault }
        set { model.onMakeDefault = newValue }
    }
    var onRewrite: ((ToneProfile) -> Void)? {
        get { model.onRewrite }
        set { model.onRewrite = newValue }
    }

    func setStyles(
        _ styles: [ToneProfile], selected: String = ToneProfile.automaticID, tuned: FlowPillModel.Tuned? = nil,
        defaultID: String = ToneProfile.automaticID
    ) {
        model.styles = styles
        model.tuned = tuned
        model.styleID = selected
        model.defaultStyleID = defaultID
    }

    func pushLevel(_ level: Float) {
        model.pushLevel(level)
    }

    func updateLiveTranscript(_ text: String) {
        model.liveTranscript = text
        if let panel, panel.isVisible { resize(panel) }
    }

    func showRecording(
        isHandsFree: Bool,
        appLabel: String,
        toneName: String,
        micName: String,
        elapsedSeconds: Int,
        maxSeconds: Int
    ) {
        hideWork?.cancel()
        model.mode = .recording(
            isHandsFree: isHandsFree,
            appLabel: appLabel,
            toneName: toneName,
            micName: micName,
            elapsedSeconds: elapsedSeconds,
            maxSeconds: maxSeconds
        )
        presentPanel()
    }

    func showCommandRecording(appLabel: String, selectionPreview: String, elapsedSeconds: Int, maxSeconds: Int, trouble: String?) {
        hideWork?.cancel()
        model.mode = .commandRecording(
            appLabel: appLabel,
            selectionPreview: selectionPreview,
            elapsedSeconds: elapsedSeconds,
            maxSeconds: maxSeconds,
            trouble: trouble
        )
        presentPanel()
    }

    /// The question is what the person sees now, not something that came over it.
    func isShowing(question: String) -> Bool {
        if case .control(_, let shown?) = model.mode { shown == question } else { false }
    }

    var isShowingControl: Bool {
        if case .control = model.mode { true } else { false }
    }

    func contains(_ point: NSPoint) -> Bool { panel.map { $0.isVisible && $0.frame.contains(point) } ?? false }

    func showControl(appLabel: String, question: String? = nil) {
        hideWork?.cancel()
        model.mode = .control(appLabel: appLabel, question: question)
        presentPanel()
    }

    func showProcessing(_ stage: String) {
        hideWork?.cancel()
        model.mode = .processing(stage: stage)
        presentPanel()
    }

    /// A short remark that must not hide what is happening. A live recording keeps the pill; work
    /// in progress comes back after the remark.
    func showNotice(_ message: String) {
        switch model.mode {
        case .recording, .commandRecording, .control:
            return
        case .processing(let stage):
            showToast(message, isError: true, duration: 1.6)
            hideWork = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1.6))
                guard !Task.isCancelled else { return }
                self?.showProcessing(stage)
            }
        case .hidden, .toast:
            showToast(message, isError: true, duration: 3)
        }
    }

    /// Says why a style was not used. What is already on the pill, such as "Copied", stays and comes first.
    func addNotice(_ message: String) {
        switch model.mode {
        case .recording, .commandRecording, .control:
            return
        case .toast(let shown, let title, let isError):
            showToast(shown + "\n" + message, actionTitle: title, isError: isError, duration: 6, onAction: model.onToastAction)
        case .hidden, .processing:
            showToast(message, isError: true, duration: 5)
        }
    }

    func showToast(_ message: String, actionTitle: String? = nil, isError: Bool = false, duration: TimeInterval = 2.4, onAction: (() -> Void)? = nil) {
        hideWork?.cancel()
        model.liveTranscript = ""
        model.onToastAction = onAction
        model.mode = .toast(message: message, actionTitle: actionTitle, isError: isError)
        presentPanel()

        hideWork = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, duration) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        hideWork?.cancel()
        hideWork = nil
        model.mode = .hidden
        model.liveTranscript = ""
        model.onToastAction = nil
        model.resetLevels()
        panel?.orderOut(nil)
    }

    private func presentPanel() {
        let p = ensurePanel()
        if p.isVisible { resize(p) } else { positionBottomCenter(p) }
        p.orderFrontRegardless()
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 64),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.hidesOnDeactivate = false
        p.isMovableByWindowBackground = true

        let hosting = NSHostingView(rootView: FlowPillView(model: model))
        hosting.sizingOptions = [.minSize, .intrinsicContentSize]
        p.contentView = hosting
        self.panel = p
        return p
    }

    /// Grow or shrink around the bottom center, staying wherever he has dragged it.
    private func resize(_ panel: NSPanel) {
        panel.layoutIfNeeded()
        let size = panel.contentView?.fittingSize ?? panel.frame.size
        let old = panel.frame
        guard size != old.size else { return }
        panel.setFrame(NSRect(x: old.midX - size.width / 2, y: old.minY, width: size.width, height: size.height),
                       display: true)
    }

    private func positionBottomCenter(_ panel: NSPanel) {
        let mouseLoc = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouseLoc) } ?? NSScreen.main ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else { return }
        panel.layoutIfNeeded()
        let size = panel.contentView?.fittingSize ?? NSSize(width: 380, height: 60)
        panel.setContentSize(size)
        let x = visible.midX - size.width / 2
        let y = visible.minY + 26
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}
