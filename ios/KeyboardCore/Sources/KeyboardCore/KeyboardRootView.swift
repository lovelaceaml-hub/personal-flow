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

/// The keyboard.
///
/// Phase 3B put dictation at the top of it as a **Start pill**, and made recording replace
/// the key rows entirely, following Anthony's reference screenshots. The old design put a
/// mic key in the bottom row next to `space` — one key competing with letters for a product
/// whose entire point is that you stop using letters.
public struct KeyboardRootView: View {
    @State private var dictation: KeyboardDictation
    @State private var plane: KeyboardPlane = .letters
    @State private var shift: ShiftState = .oneShot   // iOS starts a sentence capitalised
    @State private var shiftIsAutomatic = true
    @State private var lastShiftTap = Date.distantPast
    @State private var lastSpaceAt = Date.distantPast
    @State private var showDiagnostics = false
    @State private var pressedKey: Key?
    @State private var backspaceTimer: Timer?
    private weak var target: (any KeyboardTextTarget)?
    private let diagnosticsText: () -> String

    public init(
        dictation: KeyboardDictation,
        target: any KeyboardTextTarget,
        diagnosticsText: @escaping () -> String
    ) {
        _dictation = State(initialValue: dictation)
        self.target = target
        self.diagnosticsText = diagnosticsText
    }

    private static let keySpacing: CGFloat = 5

    public var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 6) {
                if case .recording = dictation.phase {
                    // The key rows are REPLACED, not dimmed. While he is speaking there is
                    // exactly one thing to do — stop — and two ways to do it.
                    recordingPanel
                } else {
                    dictationBar
                    if showDiagnostics { diagnostics }
                    keyRows(available: proxy.size.width)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 3)
        .padding(.vertical, 5)
        .font(.system(size: 22))
        .onAppear {
            syncAutoShift()
            // A dictation that finished while the keyboard was off screen is waiting. Now
            // that there is a live input session again, try it.
            autoInsertIfAllowed()
        }
        // A gesture cancelled by the keyboard being torn down would otherwise leave the
        // repeat timer deleting a character every 100 ms.
        .onDisappear { stopBackspaceRepeat() }
        .onChange(of: phaseToken) { _, _ in autoInsertIfAllowed() }
    }

    private func keyRows(available: CGFloat) -> some View {
        // Widths are computed, not implied.
        //
        // This used to be `.frame(maxWidth: .infinity)` on every key plus a
        // `.layoutPriority(key.relativeWidth)`. That reads like "make the space bar four
        // times wider", and it is not what layoutPriority does: an HStack offers space to
        // its HIGHEST-priority child first, and a child that accepts infinite width takes
        // all of it. So the space bar swallowed the entire bottom row. Anthony found it the
        // only way it could be found: by trying to type a number.
        ForEach(Array(layout.rows.enumerated()), id: \.offset) { _, row in
            HStack(spacing: Self.keySpacing) {
                ForEach(Array(row.enumerated()), id: \.offset) { _, key in
                    keyView(key).frame(width: width(of: key, in: row, available: available))
                }
            }
        }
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

    // MARK: - The dictation bar

    /// ☰ on the left, the Start pill on the right — the reference layout. The pill is the
    /// largest control on the keyboard because it is the reason the keyboard exists.
    private var dictationBar: some View {
        HStack(spacing: 8) {
            Button {
                showDiagnostics.toggle()
            } label: {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 34, height: 34)
                    .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Personal Flow diagnostics")

            statusLabel

            Spacer(minLength: 4)

            if case .ready(let ready) = dictation.phase, !ready.mayAutoInsert {
                // The document moved while he was speaking, so the text is offered rather
                // than typed. The contract forbids silently typing text we cannot attribute
                // to the field he is looking at.
                Button("Insert") { insert(ready) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                Button {
                    dictation.clearResult()
                } label: {
                    Image(systemName: "xmark").font(.footnote)
                }
                .accessibilityLabel("Discard this dictation")
            }

            startPill
        }
        .frame(height: 38)
        .padding(.horizontal, 3)
    }

    private var startPill: some View {
        Button {
            switch dictation.phase {
            case .recording: dictation.finish()
            case .ready: dictation.clearResult()
            case .preparing, .uploading: break        // busy: no second dictation on top
            default: dictation.start()
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: pillSymbol)
                    .font(.system(size: 15, weight: .semibold))
                Text(pillLabel)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, 16)
            .frame(height: 38)
            .foregroundStyle(pillForeground)
            .background(pillBackground, in: .capsule)
        }
        .buttonStyle(.plain)
        .disabled(!dictation.allowsDictation && !isDismissable)
        .accessibilityLabel(pillAccessibilityLabel)
    }

    private var isDismissable: Bool {
        if case .ready = dictation.phase { return true }
        return false
    }

    private var pillSymbol: String {
        switch dictation.phase {
        case .uploading, .preparing: return "ellipsis"
        case .ready: return "checkmark"
        default: return "waveform"
        }
    }

    private var pillLabel: String {
        switch dictation.phase {
        case .preparing: return "Starting"
        case .uploading: return "Writing"
        case .ready: return "Done"
        default: return "Start"
        }
    }

    private var pillAccessibilityLabel: String {
        switch dictation.phase {
        case .preparing, .uploading: return "Personal Flow is working"
        case .ready: return "Dismiss this dictation"
        default: return "Start dictating with Personal Flow"
        }
    }

    private var pillForeground: Color {
        dictation.allowsDictation || isDismissable ? Color(.label) : Color(.secondaryLabel)
    }

    private var pillBackground: Color {
        dictation.allowsDictation || isDismissable
            ? Color(.systemBackground)
            : Color(.tertiarySystemFill)
    }

    @ViewBuilder
    private var statusLabel: some View {
        if let text = statusText {
            Text(text)
                .font(.footnote)
                .foregroundStyle(statusTint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    /// Nothing at all when there is nothing to say. A permanent "Personal Flow" caption
    /// above every keystroke is noise; a line that only appears when it means something is
    /// a line he will read.
    private var statusText: String? {
        if let blocker = dictation.blocker, !dictation.phase.isBusy {
            if case .failed(let message, _) = dictation.phase { return message }
            return blocker.message
        }
        switch dictation.phase {
        case .idle: return nil
        case .preparing: return nil
        case .recording: return nil
        case .uploading: return nil
        case .ready(let ready):
            // `.ready` means "not in the document yet" — a successful insert calls
            // clearResult() and leaves this state immediately. Saying "Inserted" here was a
            // flat lie in exactly the case where nothing had been inserted at all.
            // (Found by the Phase 3B review.)
            return ready.isPolished ? "Ready to insert" : "Ready to insert · not cleaned up"
        case .failed(let message, _): return message
        }
    }

    private var statusTint: Color {
        switch dictation.phase {
        case .failed(_, let kept): return kept ? .orange : .red
        case .ready(let ready): return ready.isPolished ? .secondary : .orange
        default: return dictation.blocker == nil ? .secondary : .red
        }
    }

    // MARK: - Recording

    /// ✕ cancel on the left, ✓ done on the right, a live level meter between them, and the
    /// input route named — so "is it hearing me, and through what?" never needs guessing.
    private var recordingPanel: some View {
        VStack(spacing: 14) {
            HStack(spacing: 8) {
                Circle()
                    .fill(.red)
                    .frame(width: 8, height: 8)
                    .opacity(dictation.inputLevel > 0.02 ? 1 : 0.45)
                Text("Listening")
                    .font(.system(size: 17, weight: .semibold))
                Text("· \(dictation.routeName ?? "Microphone")")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "%.0f:%02.0f",
                            (dictation.recordedSeconds / 60).rounded(.down),
                            dictation.recordedSeconds.truncatingRemainder(dividingBy: 60)))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            levelMeter

            HStack(spacing: 12) {
                Button {
                    target?.playClick()
                    dictation.cancel()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 18, weight: .semibold))
                        .frame(width: 54, height: 46)
                        .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cancel this dictation")

                Spacer()

                Button {
                    target?.playClick()
                    dictation.finish()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark")
                        Text("Done").fontWeight(.semibold)
                    }
                    .font(.system(size: 17))
                    .padding(.horizontal, 26)
                    .frame(height: 46)
                    .foregroundStyle(Color(.systemBackground))
                    .background(Color(.label), in: .capsule)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Finish dictating and insert the text")
            }
        }
        .padding(.horizontal, 14)
        .frame(maxHeight: .infinity)
    }

    /// A row of bars driven by the live input level. Deliberately not a real waveform: the
    /// question it has to answer is "is the microphone hearing me", and 24 bars answer that
    /// at a glance for a fraction of the cost inside an extension's memory budget.
    private var levelMeter: some View {
        GeometryReader { proxy in
            let bars = 24
            let level = CGFloat(min(1, max(0, dictation.inputLevel)))
            HStack(spacing: 3) {
                ForEach(0..<bars, id: \.self) { index in
                    // A fixed profile scaled by the live level, so the bars in the middle
                    // move most — the shape reads as a voice rather than a progress bar.
                    let profile = 0.25 + 0.75 * sin(Double(index + 1) / Double(bars + 1) * .pi)
                    let height = max(3, proxy.size.height * level * CGFloat(profile))
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(height: height)
                        .frame(maxHeight: .infinity)
                }
            }
            .animation(.easeOut(duration: 0.1), value: dictation.inputLevel)
        }
        .frame(height: 44)
        .accessibilityHidden(true)
    }

    // MARK: - Inserting

    /// Changes whenever the phase changes, so `onChange` fires for auto-insert.
    private var phaseToken: String { String(describing: dictation.phase) }

    private func autoInsertIfAllowed() {
        guard case .ready(let ready) = dictation.phase, ready.mayAutoInsert else { return }
        insert(ready)
    }

    private func insert(_ ready: KeyboardDictation.Phase.Ready) {
        // Never claim an insert we cannot perform. With no live input session insertText
        // does nothing at all, and clearing the result afterwards would lose his words
        // while the status line said "Inserted". (Found by the Phase 3 review.)
        //
        // Returning silently was not enough either: the phase stayed "ready to auto-insert"
        // forever, so no Insert button appeared and the only enabled control discarded the
        // text. It is downgraded to a button instead. (Found by the Phase 3B review.)
        guard let target, target.canInsert else {
            dictation.demoteToManualInsert()
            return
        }
        target.insertText(ready.text)
        dictation.clearResult()
        syncAutoShift()
    }

    // MARK: - Diagnostics

    private var diagnostics: some View {
        // The keyboard's height is fixed (see KeyboardViewController) and every row of key
        // caps below competes for the same space. A multi-line diagnostics block was
        // getting silently squeezed and ellipsis-truncated before it ever reached the
        // memory figure — found on real hardware 2026-08-05 while checking the Phase 0B
        // "extension memory" gate. One compact horizontally-scrolling line survives any
        // amount of vertical squeeze instead of truncating the exact number we need to read.
        ScrollView(.horizontal, showsIndicators: false) {
            Text(diagnosticsText() + "  field \(target?.fieldDescription ?? "?")")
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

    private func keyBackground(_ key: Key) -> Color {
        switch key {
        case .character: return Color(.secondarySystemBackground)
        default: return Color(.tertiarySystemFill)
        }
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
