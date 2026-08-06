#if canImport(UIKit)
import SwiftUI
import UIKit

/// What the keyboard is allowed to do to the document, and what it is allowed to know
/// about it. Kept as a protocol so the view can be previewed and reasoned about without a
/// live `UIInputViewController`.
@MainActor
public protocol KeyboardTextTarget: AnyObject {
    func insertText(_ text: String)
    func deleteBackward()
    func advanceToNextInputMode()
    var needsGlobeKey: Bool { get }
    /// The document text before the cursor — all a keyboard extension gets, and what the
    /// auto-capitalisation and double-space rules are decided from. `nil` in a field the
    /// system will not share (a secure field never renders this keyboard at all).
    var textBeforeCursor: String? { get }
    var autocapitalization: TypingBehavior.Autocapitalization { get }
    /// "return", "go", "search"… whatever this field's return key should say.
    var returnKeyLabel: String { get }
    /// The system keyboard click. Silent unless the user has key clicks on, exactly like
    /// Apple's own keyboard.
    func playClick()
    /// Whether the keyboard is on screen with a live input session. `insertText` is a
    /// **silent no-op** when it is not, so auto-inserting without checking would report
    /// "Inserted" and throw the text away. (Found by the Phase 3 review.)
    var canInsert: Bool { get }
    /// Field traits, recorded for the Phase 0B "keyboard availability in his real apps" gate.
    var fieldDescription: String { get }
}

public struct KeyboardRootView: View {
    @State private var session: KeyboardSession
    @State private var plane: KeyboardPlane = .letters
    @State private var shift: ShiftState = .oneShot   // iOS starts a sentence capitalised
    @State private var shiftIsAutomatic = true
    @State private var lastShiftTap = Date.distantPast
    @State private var lastSpaceAt = Date.distantPast
    @State private var showDiagnostics = false
    @State private var pressedKey: Key?
    @State private var backspaceTimer: Timer?
    private weak var target: (any KeyboardTextTarget)?

    public init(session: KeyboardSession, target: any KeyboardTextTarget) {
        _session = State(initialValue: session)
        self.target = target
    }

    private static let keySpacing: CGFloat = 5

    public var body: some View {
        // Widths are computed, not implied.
        //
        // This used to be `.frame(maxWidth: .infinity)` on every key plus a
        // `.layoutPriority(key.relativeWidth)`. That reads like "make the space bar four
        // times wider", and it is not what layoutPriority does: an HStack offers space to
        // its HIGHEST-priority child first, and a child that accepts infinite width takes
        // all of it. So the space bar (priority 4) swallowed the entire bottom row and
        // every other key on it — 123, the globe, the microphone, return — collapsed to
        // nothing. The letter rows looked fine because all their keys share one priority,
        // which is exactly why typing "Hello" in the Phase 0B gate never caught it.
        //
        // Anthony found it the only way it could be found: by trying to type a number.
        GeometryReader { proxy in
            VStack(spacing: 6) {
                statusBar
                if showDiagnostics { diagnostics }
                ForEach(Array(layout.rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: Self.keySpacing) {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, key in
                            keyView(key).frame(width: width(of: key, in: row, available: proxy.size.width))
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 3)
        .padding(.vertical, 5)
        .font(.system(size: 22))
        .onAppear { syncAutoShift() }
        // A gesture cancelled by the keyboard being torn down would otherwise leave the
        // repeat timer deleting a character every 100 ms.
        .onDisappear { stopBackspaceRepeat() }
    }

    /// Every key in a row is `relativeWidth` units wide, and the units divide whatever is
    /// left after the gaps. A row therefore always fills the width exactly, on any phone.
    private func width(of key: Key, in row: [Key], available: CGFloat) -> CGFloat {
        let units = row.reduce(0) { $0 + $1.relativeWidth }
        guard units > 0 else { return 0 }
        let gaps = Self.keySpacing * CGFloat(max(0, row.count - 1))
        let unit = max(0, available - gaps) / CGFloat(units)
        return unit * CGFloat(key.relativeWidth)
    }

    private var layout: KeyboardLayout {
        KeyboardLayout.layout(
            for: plane,
            hasGlobeKey: target?.needsGlobeKey ?? false,
            returnLabel: target?.returnKeyLabel ?? "return"
        )
    }

    // MARK: - Status

    @ViewBuilder
    private var statusBar: some View {
        HStack(spacing: 8) {
            Text(statusText)
                .font(.footnote)
                .foregroundStyle(statusTint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            Spacer()

            // An explicit Insert button whenever ownership could not be proven — the
            // contract forbids silently typing text we cannot attribute to this field.
            if case .resultReady(let result) = session.status, !result.autoInserted {
                Button("Insert") { insert(result) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                Button { dismiss(result) } label: { Image(systemName: "xmark").font(.footnote) }
                    .accessibilityLabel("Discard this dictation")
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
        guard case .resultReady(let result) = session.status, result.autoInserted else { return }
        insert(result)
    }

    private func insert(_ result: KeyboardSession.Status.Result) {
        // Never claim an insert we cannot perform. With no live input session insertText
        // does nothing at all, and clearing the result afterwards would lose his words
        // while the status line said "Inserted".
        guard let target, target.canInsert else { return }
        target.insertText(result.text)
        // The ack is what lets the app log that the text really landed in a document,
        // rather than assuming it because a file was written.
        session.acknowledge(requestID: result.requestID, outcome: .inserted)
        session.clearResult()
        syncAutoShift()
    }

    /// Drop a result he does not want, and tell the app so — otherwise the Insert button
    /// is the only way out of the state and the ack never gets written.
    private func dismiss(_ result: KeyboardSession.Status.Result) {
        session.acknowledge(requestID: result.requestID, outcome: .dismissed)
        session.clearResult()
    }

    private var statusText: String {
        switch session.status {
        case .idle: return "Personal Flow"
        case .noFullAccess: return "Turn on Full Access in Settings"
        case .appGroupUnavailable: return "Shared storage unavailable"
        case .waitingForHost: return "Starting…"
        case .recording: return "Listening… tap the mic to stop"
        case .uploading: return "Writing it out…"
        case .deadSession: return "Open Personal Flow to start a session"
        case .resultReady(let result):
            if !result.isPolished { return result.autoInserted ? "Inserted (not cleaned up)" : "Ready to insert (not cleaned up)" }
            return result.autoInserted ? "Inserted" : "Ready to insert"
        case .failed(let message): return message
        }
    }

    private var statusTint: Color {
        switch session.status {
        case .recording: return .red
        case .resultReady(let result) where !result.isPolished: return .orange
        default: return session.status.isBlocking ? .red : .secondary
        }
    }

    private var diagnostics: some View {
        // The keyboard's height is fixed (see KeyboardViewController) and every row of key
        // caps below competes for the same space. A multi-line diagnostics block was
        // getting silently squeezed and ellipsis-truncated before it ever reached the
        // memory figure — found on real hardware 2026-08-05 while checking the Phase 0B
        // "extension memory" gate. One compact horizontally-scrolling line survives any
        // amount of vertical squeeze instead of truncating the exact number we need to read.
        ScrollView(.horizontal, showsIndicators: false) {
            Text(session.diagnosticsText + "  field \(target?.fieldDescription ?? "?")")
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
                case .return(let label):
                    Text(label).font(.system(size: 14))
                case .globe:
                    Image(systemName: "globe")
                case .dictate:
                    Image(systemName: micSymbol).foregroundStyle(micTint)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 42)
            .background(keyBackground(key), in: .rect(cornerRadius: 5))
            .contentShape(.rect)
            // A key that does not visibly react feels dead even when it worked. This is
            // the cheapest honest substitute for Apple's key pop, which extensions cannot use.
            .opacity(pressedKey == key ? 0.55 : 1)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(key.accessibilityLabel)
        .disabled(isDisabled(key))
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in if pressedKey != key { pressedKey = key } }
                .onEnded { _ in pressedKey = nil }
        )
        .onLongPressGesture(minimumDuration: 0.4, perform: {}, onPressingChanged: { pressing in
            guard key == .backspace else { return }
            pressing ? startBackspaceRepeat() : stopBackspaceRepeat()
        })
    }

    private var micSymbol: String {
        switch session.status {
        case .recording: return "mic.fill"
        case .waitingForHost, .uploading: return "mic.badge.plus"
        case .noFullAccess, .appGroupUnavailable, .deadSession, .failed: return "mic.slash"
        default: return "mic"
        }
    }

    private var micTint: Color {
        switch session.status {
        case .recording: return .red
        case .uploading, .waitingForHost: return .orange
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
        key == .dictate && !session.status.allowsDictation
    }

    // MARK: - Backspace repeat

    /// iOS waits about this long before a held backspace starts repeating. Without the
    /// lead-in, an ordinary ~250 ms tap deleted three characters: two from the repeat plus
    /// one from the button's own action. (Found by the Phase 3 review.)
    private static let backspaceRepeatDelay: TimeInterval = 0.45

    private func startBackspaceRepeat() {
        stopBackspaceRepeat()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
            Task { @MainActor in
                target?.deleteBackward()
                target?.playClick()
            }
        }
        timer.fireDate = Date().addingTimeInterval(Self.backspaceRepeatDelay)
        RunLoop.main.add(timer, forMode: .common)
        backspaceTimer = timer
    }

    private func stopBackspaceRepeat() {
        backspaceTimer?.invalidate()
        backspaceTimer = nil
        syncAutoShift()
    }

    // MARK: - Typing

    private func handle(_ key: Key) {
        target?.playClick()
        switch key {
        case .character(let text):
            target?.insertText(shift.producesUppercase ? text.uppercased() : text)
            shift.consumedByCharacter()
            shiftIsAutomatic = false
            // Punctuation on the numbers plane returns to letters, the way iOS does.
            if plane != .letters, ".,?!'".contains(text) { plane = .letters }
            syncAutoShift()
        case .shift:
            let now = Date()
            shift.tapped(withinDoubleTapWindow: now.timeIntervalSince(lastShiftTap) < 0.3)
            lastShiftTap = now
            shiftIsAutomatic = false
        case .backspace:
            target?.deleteBackward()
            syncAutoShift()
        case .plane(let next, _):
            plane = next
        case .space:
            handleSpace()
        case .return:
            target?.insertText("\n")
            syncAutoShift()
        case .globe:
            target?.advanceToNextInputMode()
        case .dictate:
            switch session.status {
            case .recording: session.stopDictation()
            case .resultReady(let result): dismiss(result)   // clear it, then he can dictate again
            case .waitingForHost, .uploading: break          // busy: no second dictation on top
            default: session.startDictation()
            }
        }
    }

    private func handleSpace() {
        let now = Date()
        let elapsed = now.timeIntervalSince(lastSpaceAt)
        lastSpaceAt = now

        if TypingBehavior.completesSentence(before: target?.textBeforeCursor, secondsSincePreviousSpace: elapsed) {
            // Replace the space already in the document with ". ".
            target?.deleteBackward()
            target?.insertText(". ")
            lastSpaceAt = .distantPast     // the new space must not chain into another stop
        } else {
            target?.insertText(" ")
        }
        shift.consumedByCharacter()
        syncAutoShift()
    }

    /// Turns shift on at the start of a sentence, and only while he has not overridden it.
    /// A manual shift (or caps lock) is left alone — nothing is more irritating than a
    /// keyboard undoing a deliberate press.
    private func syncAutoShift() {
        guard shift != .locked else { return }
        let wanted = TypingBehavior.shouldCapitalizeNext(
            before: target?.textBeforeCursor,
            mode: target?.autocapitalization ?? .sentences
        )
        if wanted {
            if shift == .off { shift = .oneShot; shiftIsAutomatic = true }
        } else if shiftIsAutomatic, shift == .oneShot {
            shift = .off
        }
    }
}
#endif
