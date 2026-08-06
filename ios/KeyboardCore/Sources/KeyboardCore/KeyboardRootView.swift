#if canImport(UIKit)
import SwiftUI
import UIKit

/// What the keyboard is allowed to do to the document. Kept as a protocol so the view can
/// be previewed and reasoned about without a live `UIInputViewController`.
@MainActor
public protocol KeyboardTextTarget: AnyObject {
    func insertText(_ text: String)
    func deleteBackward()
    func advanceToNextInputMode()
    var needsGlobeKey: Bool { get }
    /// Field traits, used for the Phase 0B "keyboard availability in his real apps" gate.
    var fieldDescription: String { get }
}

public struct KeyboardRootView: View {
    @State private var session: KeyboardSession
    @State private var plane: KeyboardPlane = .letters
    @State private var shift: ShiftState = .oneShot   // iOS starts a sentence capitalised
    @State private var lastShiftTap = Date.distantPast
    @State private var showDiagnostics = false
    private weak var target: (any KeyboardTextTarget)?

    public init(session: KeyboardSession, target: any KeyboardTextTarget) {
        _session = State(initialValue: session)
        self.target = target
    }

    public var body: some View {
        VStack(spacing: 6) {
            statusBar
            if showDiagnostics { diagnostics }
            ForEach(Array(layout.rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 5) { ForEach(Array(row.enumerated()), id: \.offset) { _, key in keyView(key) } }
            }
        }
        .padding(.horizontal, 3)
        .padding(.vertical, 5)
        .font(.system(size: 22))
    }

    private var layout: KeyboardLayout {
        KeyboardLayout.layout(for: plane, hasGlobeKey: target?.needsGlobeKey ?? false)
    }

    // MARK: - Status

    @ViewBuilder
    private var statusBar: some View {
        HStack(spacing: 8) {
            Text(statusText)
                .font(.footnote)
                .foregroundStyle(session.status.isBlocking ? .red : .secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            Spacer()

            // An explicit Insert button whenever ownership could not be proven — the
            // contract forbids silently typing text we cannot attribute to this field.
            if case .resultReady(let text, let autoInserted) = session.status, !autoInserted {
                Button("Insert") {
                    target?.insertText(text)
                    session.clearResult()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            Button {
                showDiagnostics.toggle()
            } label: {
                Image(systemName: "info.circle").font(.footnote)
            }
            .accessibilityLabel("Diagnostics")
        }
        .padding(.horizontal, 6)
        .frame(height: 22)
        .onChange(of: statusToken) { _, _ in autoInsertIfAllowed() }
    }

    /// Changes whenever the status changes, so `onChange` fires for auto-insert.
    private var statusToken: String { String(describing: session.status) }

    private func autoInsertIfAllowed() {
        guard case .resultReady(let text, true) = session.status else { return }
        target?.insertText(text)
        session.clearResult()
    }

    private var statusText: String {
        switch session.status {
        case .idle: return "Personal Flow"
        case .noFullAccess: return "Turn on Full Access in Settings"
        case .appGroupUnavailable: return "Shared storage unavailable"
        case .waitingForHost: return "Starting…"
        case .recording: return "Listening… tap the mic to stop"
        case .deadSession: return "Open Personal Flow to start a session"
        case .resultReady(_, let auto): return auto ? "Inserted" : "Ready to insert"
        case .failed(let message): return message
        }
    }

    private var diagnostics: some View {
        // The keyboard's height is fixed (see KeyboardViewController) and every row of key
        // caps below this competes for the same space. A multi-line diagnostics block was
        // getting silently squeezed and ellipsis-truncated before it ever reached the
        // memory figure — found on real hardware 2026-08-05 while checking the Phase 0B
        // "extension memory" gate. One compact horizontally-scrolling line survives any
        // amount of vertical squeeze instead of truncating the exact number we need to read.
        ScrollView(.horizontal, showsIndicators: false) {
            Text(session.diagnosticsText)
                .lineLimit(1)
                .fixedSize()
        }
        .font(.system(size: 10, design: .monospaced))
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
    }

    // MARK: - Keys

    private func keyView(_ key: Key) -> some View {
        Button {
            handle(key)
        } label: {
            Group {
                switch key {
                case .character(let text):
                    Text(shift.producesUppercase ? text.uppercased() : text)
                case .shift:
                    Image(systemName: shift == .locked ? "capslock.fill" : (shift == .oneShot ? "shift.fill" : "shift"))
                case .backspace:
                    Image(systemName: "delete.left")
                case .plane(_, let label):
                    Text(label).font(.system(size: 15))
                case .space:
                    Text("space").font(.system(size: 14)).foregroundStyle(.secondary)
                case .return:
                    Text("return").font(.system(size: 14))
                case .globe:
                    Image(systemName: "globe")
                case .dictate:
                    Image(systemName: micSymbol).foregroundStyle(micTint)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 42)
            .background(keyBackground(key), in: .rect(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .layoutPriority(key.relativeWidth)
        .accessibilityLabel(key.accessibilityLabel)
        .disabled(isDisabled(key))
    }

    private var micSymbol: String {
        switch session.status {
        case .recording: return "mic.fill"
        case .waitingForHost: return "mic.badge.plus"
        case .noFullAccess, .appGroupUnavailable, .deadSession, .failed: return "mic.slash"
        default: return "mic"
        }
    }

    private var micTint: Color {
        switch session.status {
        case .recording: return .red
        case .noFullAccess, .appGroupUnavailable, .deadSession, .failed: return .secondary
        default: return .accentColor
        }
    }

    private func keyBackground(_ key: Key) -> Color {
        switch key {
        case .character: return Color(.secondarySystemBackground)
        default: return Color(.tertiarySystemFill)
        }
    }

    /// The mic is the only key the blocking states disable — Anthony must always be able
    /// to keep typing, even when dictation is unavailable.
    private func isDisabled(_ key: Key) -> Bool {
        key == .dictate && session.status.isBlocking && session.status != .deadSession
    }

    private func handle(_ key: Key) {
        switch key {
        case .character(let text):
            target?.insertText(shift.producesUppercase ? text.uppercased() : text)
            shift.consumedByCharacter()
            if plane != .letters, ".,?!'".contains(text) { plane = .letters }
        case .shift:
            let now = Date()
            shift.tapped(withinDoubleTapWindow: now.timeIntervalSince(lastShiftTap) < 0.3)
            lastShiftTap = now
        case .backspace:
            target?.deleteBackward()
        case .plane(let next, _):
            plane = next
        case .space:
            target?.insertText(" ")
            shift.consumedByCharacter()
        case .return:
            target?.insertText("\n")
        case .globe:
            target?.advanceToNextInputMode()
        case .dictate:
            switch session.status {
            case .recording: session.stopDictation()
            case .deadSession, .idle: session.startDictation()
            default: break
            }
        }
    }
}
#endif
