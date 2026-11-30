#if canImport(UIKit)
import PersonalFlowContracts
import SwiftUI
import UIKit

@MainActor
public protocol KeyboardTextTarget: AnyObject {
    func insertText(_ text: String)
    func deleteBackward()
    func moveCursor(by offset: Int)
    func advanceToNextInputMode()
    var needsGlobeKey: Bool { get }
    var textBeforeCursor: String? { get }
    var textAfterCursor: String? { get }
    var autocapitalization: TypingBehavior.Autocapitalization { get }
    var returnKeyLabel: String { get }
    func playClick()
    var canInsert: Bool { get }
    var fieldDescription: String { get }
}

public struct KeyboardRootView: View {
    @State private var dictation: KeyboardDictation
    @State private var plane: KeyboardPlane = .letters
    @State private var shift: ShiftState = .oneShot
    @State private var shiftIsAutomatic = true
    @State private var lastShiftTap = Date.distantPast
    @State private var lastSpaceAt = Date.distantPast
    @State private var showDiagnostics = false
    @State private var pressedKey: Key?
    @State private var backspaceTimer: Timer?
    @State private var backspaceTicks = 0
    @State private var isTrackpadActive = false
    @State private var lastTrackpadStep = 0
    @State private var undoHideWork: Task<Void, Never>?
    @State private var suggestions: [String] = []
    @State private var levels: [Float] = Array(repeating: 0.1, count: 16)

    private weak var target: (any KeyboardTextTarget)?
    private let diagnosticsText: () -> String
    #if os(iOS) && canImport(WebKit)
    @State private var webMic: WebMicProbe?
    #endif
    private let checker = UITextChecker()
    private let impactLight = UIImpactFeedbackGenerator(style: .light)
    private let selectionFeedback = UISelectionFeedbackGenerator()

    public init(
        dictation: KeyboardDictation,
        target: any KeyboardTextTarget,
        diagnosticsText: @escaping () -> String
    ) {
        _dictation = State(initialValue: dictation)
        self.target = target
        self.diagnosticsText = diagnosticsText
    }

    #if os(iOS) && canImport(WebKit)
    /// SPIKE: shows a "Mic Test" chip that runs `WebMicProbe`.
    public init(
        dictation: KeyboardDictation,
        target: any KeyboardTextTarget,
        webMic: WebMicProbe,
        diagnosticsText: @escaping () -> String
    ) {
        self.init(dictation: dictation, target: target, diagnosticsText: diagnosticsText)
        _webMic = State(initialValue: webMic)
    }

    @ViewBuilder private var webMicChip: some View {
        if let webMic {
            Button {
                webMic.run()
            } label: {
                Text(webMic.status.isEmpty ? "Mic Test" : webMic.status)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.orange.opacity(0.2), in: Capsule())
            }
            .disabled(webMic.isRunning)
        }
    }
    #else
    private var webMicChip: some View { EmptyView() }
    #endif

    public var body: some View {
        VStack(spacing: 6) {
            topFlowBar
                .frame(height: 40)
                .padding(.horizontal, 6)

            if dictation.phase == .recording {
                recordingPanel
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 6)
            } else {
                keyboardRows
                    .opacity(isTrackpadActive ? 0.35 : 1.0)
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 4)
        .background(Color(.systemGroupedBackground).opacity(0.6))
        .onAppear {
            dictation.refreshFromHost()
            recomputeAutomaticShift()
            tryDeliverReadyResult()
        }
        .onDisappear {
            stopBackspaceRepeat()
            dictation.stopObserving()
        }
        .onChange(of: dictation.phase) { _, _ in
            tryDeliverReadyResult()
        }
        .onChange(of: dictation.inputLevel) { _, lvl in
            if dictation.phase == .recording {
                var next = levels
                if !next.isEmpty { next.removeFirst() }
                next.append(max(0.1, min(1.0, lvl)))
                levels = next
            }
        }
    }

    // MARK: - Top Flow Bar

    @ViewBuilder
    private var topFlowBar: some View {
        if let blocker = dictation.blocker {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.caption)
                Text(blocker.message)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                Spacer()
                if blocker == .notProvisioned {
                    Link("Open App", destination: URL(string: "personalflow://start-flow")!)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.accentColor, in: Capsule())
                        .foregroundStyle(.white)
                }
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.ultraThinMaterial, in: Capsule())
        } else if let undo = dictation.lastInsertedUndoInfo {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.caption)
                Text("Inserted")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                if undo.rawText != undo.insertedText {
                    Button("Use Raw") {
                        replaceLastInserted(count: undo.insertedText.count, with: undo.rawText)
                        dictation.clearUndoBanner()
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.quaternary, in: Capsule())
                }
                Button("Undo") {
                    replaceLastInserted(count: undo.insertedText.count, with: "")
                    dictation.clearUndoBanner()
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(.quaternary, in: Capsule())
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.ultraThinMaterial, in: Capsule())
        } else if case .ready(let ready) = dictation.phase, !ready.mayAutoInsert {
            HStack(spacing: 8) {
                Text(ready.text)
                    .font(.caption)
                    .lineLimit(1)
                Spacer()
                Button("Insert") {
                    insertSmart(ready.text, rawText: ready.rawText)
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.accentColor, in: Capsule())
                .foregroundStyle(.white)
                Button {
                    dictation.dismissResult()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.ultraThinMaterial, in: Capsule())
        } else if dictation.phase == .processing {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Transcribing & Polishing…")
                    .font(.caption.weight(.medium))
                Spacer()
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.ultraThinMaterial, in: Capsule())
        } else if case .failed(let message) = dictation.phase {
            HStack(spacing: 8) {
                Image(systemName: "wifi.slash").foregroundStyle(.orange).font(.caption)
                Text(message).font(.caption).lineLimit(1)
                Spacer()
                Button("Dismiss") { dictation.dismissResult() }
                    .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.ultraThinMaterial, in: Capsule())
        } else if !dictation.isSessionWarm {
            HStack(spacing: 8) {
                webMicChip
                Spacer()
                Link(destination: URL(string: "personalflow://start-flow")!) {
                    HStack(spacing: 6) {
                        Image(systemName: "waveform")
                        Text("Start Flow")
                            .fontWeight(.semibold)
                    }
                    .font(.caption)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.accentColor, in: Capsule())
                    .foregroundStyle(.white)
                }
            }
            .padding(.horizontal, 6)
        } else {
            // Warm session ready: Tone picker + suggestions + inline Mic pill
            HStack(spacing: 8) {
                Menu {
                    ForEach(ToneProfile.builtInDefaults) { tone in
                        Button {
                            dictation.setTone(tone.id)
                        } label: {
                            if tone.id == dictation.activeToneID {
                                Label(tone.name, systemImage: "checkmark")
                            } else {
                                Text(tone.name)
                            }
                        }
                    }
                } label: {
                    let toneLabel = ToneProfile.builtInDefaults.first(where: { $0.id == dictation.activeToneID })?.name ?? "Auto"
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles")
                        Text(toneLabel)
                    }
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(.ultraThinMaterial, in: Capsule())
                }

                webMicChip

                Spacer()

                Button {
                    impactLight.impactOccurred()
                    dictation.startDictation()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "mic.fill")
                        Text("Dictate")
                            .fontWeight(.semibold)
                    }
                    .font(.caption)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Color.accentColor, in: Capsule())
                    .foregroundStyle(.white)
                }
            }
            .padding(.horizontal, 4)
        }
    }

    @ViewBuilder
    private var suggestionChips: some View {
        if !suggestions.isEmpty {
            HStack(spacing: 6) {
                ForEach(suggestions.prefix(2), id: \.self) { word in
                    Button(word) {
                        acceptSuggestion(word)
                    }
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.quaternary, in: Capsule())
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                }
            }
        }
    }

    // MARK: - Inline Recording Panel

    private var recordingPanel: some View {
        VStack(spacing: 14) {
            HStack {
                HStack(spacing: 6) {
                    Circle().fill(.red).frame(width: 8, height: 8)
                    Text("Listening")
                        .font(.subheadline.weight(.semibold))
                }
                Spacer()
                Text(String(format: "%d:%02d", Int(dictation.recordedSeconds) / 60, Int(dictation.recordedSeconds) % 60))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if !dictation.partialTranscript.isEmpty {
                Text(dictation.partialTranscript)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(4)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            HStack(spacing: 4) {
                ForEach(Array(levels.enumerated()), id: \.offset) { _, lvl in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(Color.accentColor)
                        .frame(width: 4, height: CGFloat(10 + lvl * 42))
                }
            }
            .frame(height: 54)
            .animation(.easeOut(duration: 0.08), value: levels)

            HStack(spacing: 16) {
                Button {
                    impactLight.impactOccurred()
                    dictation.cancelDictation()
                } label: {
                    Label("Cancel", systemImage: "xmark")
                        .font(.callout.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .foregroundStyle(.primary)

                Button {
                    impactLight.impactOccurred()
                    dictation.stopDictation()
                } label: {
                    Label("Done", systemImage: "checkmark")
                        .font(.callout.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .foregroundStyle(.white)
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - Keyboard Rows

    private var keyboardRows: some View {
        let layout = KeyboardLayout.layout(
            for: plane,
            hasGlobeKey: target?.needsGlobeKey ?? true,
            returnLabel: target?.returnKeyLabel ?? "return"
        )
        return VStack(spacing: 7) {
            ForEach(Array(layout.rows.enumerated()), id: \.offset) { _, row in
                GeometryReader { geo in
                    let totalWeight = row.reduce(0.0) { $0 + $1.relativeWidth }
                    let spacing: CGFloat = 5
                    let usableWidth = max(1, geo.size.width - spacing * CGFloat(max(0, row.count - 1)))
                    HStack(spacing: spacing) {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, key in
                            let w = usableWidth * (key.relativeWidth / totalWeight)
                            keyView(for: key, width: w)
                        }
                    }
                }
                .frame(height: 43)
            }
        }
        .padding(.horizontal, 3)
    }

    @ViewBuilder
    private func keyView(for key: Key, width: CGFloat) -> some View {
        switch key {
        case .character(let ch):
            let display = (plane == .letters && shift != .off) ? ch.uppercased() : ch
            Button {
                tapCharacter(display)
            } label: {
                Text(display)
                    .font(.system(size: 21, weight: .regular))
                    .frame(width: width, height: 43)
                    .background(keyBackground(isSpecial: false, isPressed: pressedKey == key))
                    .foregroundStyle(.primary)
            }
            .buttonStyle(.plain)

        case .shift:
            Button {
                tapShift()
            } label: {
                Image(systemName: shift == .capsLock ? "capslock.fill" : (shift == .oneShot ? "shift.fill" : "shift"))
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: width, height: 43)
                    .background(keyBackground(isSpecial: shift == .off, isPressed: shift != .off))
                    .foregroundStyle(shift != .off ? Color.accentColor : .primary)
            }
            .buttonStyle(.plain)

        case .backspace:
            Image(systemName: "delete.left")
                .font(.system(size: 17, weight: .medium))
                .frame(width: width, height: 43)
                .background(keyBackground(isSpecial: true, isPressed: pressedKey == key))
                .foregroundStyle(.primary)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            if pressedKey != key {
                                pressedKey = key
                                startBackspaceRepeat()
                            }
                        }
                        .onEnded { _ in
                            pressedKey = nil
                            stopBackspaceRepeat()
                        }
                )

        case .plane(let nextPlane, let label):
            Button {
                target?.playClick()
                plane = nextPlane
            } label: {
                Text(label)
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: width, height: 43)
                    .background(keyBackground(isSpecial: true, isPressed: false))
                    .foregroundStyle(.primary)
            }
            .buttonStyle(.plain)

        case .globe:
            Button {
                target?.advanceToNextInputMode()
            } label: {
                Image(systemName: "globe")
                    .font(.system(size: 17))
                    .frame(width: width, height: 43)
                    .background(keyBackground(isSpecial: true, isPressed: false))
                    .foregroundStyle(.primary)
            }
            .buttonStyle(.plain)

        case .space:
            Text(isTrackpadActive ? "◀  cursor  ▶" : "space")
                .font(.system(size: 14))
                .foregroundStyle(isTrackpadActive ? Color.accentColor : .secondary)
                .frame(width: width, height: 43)
                .background(keyBackground(isSpecial: false, isPressed: isTrackpadActive))
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if abs(value.translation.width) > 10 {
                                if !isTrackpadActive {
                                    isTrackpadActive = true
                                    lastTrackpadStep = 0
                                    selectionFeedback.prepare()
                                }
                                let step = Int(value.translation.width / 9.0)
                                let delta = step - lastTrackpadStep
                                if delta != 0 {
                                    lastTrackpadStep = step
                                    target?.moveCursor(by: delta)
                                    selectionFeedback.selectionChanged()
                                }
                            }
                        }
                        .onEnded { _ in
                            if !isTrackpadActive {
                                tapSpace()
                            }
                            isTrackpadActive = false
                            lastTrackpadStep = 0
                        }
                )

        case .return(let label):
            let isAction = label != "return"
            Button {
                target?.playClick()
                target?.insertText("\n")
                recomputeAutomaticShift()
                updateSuggestions()
            } label: {
                Text(label.capitalized)
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: width, height: 43)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isAction ? Color.accentColor : Color(.systemBackground).opacity(0.85))
                            .shadow(color: .black.opacity(0.18), radius: 0.5, y: 1)
                    )
                    .foregroundStyle(isAction ? .white : .primary)
            }
            .buttonStyle(.plain)
        }
    }

    private func keyBackground(isSpecial: Bool, isPressed: Bool) -> some View {
        let base: Color = isSpecial
            ? Color(.secondarySystemFill)
            : Color(.systemBackground).opacity(0.92)
        return RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(isPressed ? Color.accentColor.opacity(0.22) : base)
            .shadow(color: .black.opacity(0.18), radius: 0.5, y: 1)
    }

    // MARK: - Typing Actions

    private func tapCharacter(_ ch: String) {
        target?.playClick()
        if ".!?,;:".contains(ch), TypingBehavior.shouldCapitalizeStandaloneI(before: target?.textBeforeCursor) {
            target?.deleteBackward()
            target?.insertText("I")
        }
        target?.insertText(ch)
        if shift == .oneShot {
            shift = .off
            shiftIsAutomatic = false
        }
        recomputeAutomaticShift()
        updateSuggestions()
    }

    private func tapShift() {
        target?.playClick()
        let now = Date()
        if shift == .off {
            shift = .oneShot
        } else if shift == .oneShot && now.timeIntervalSince(lastShiftTap) < 0.35 {
            shift = .capsLock
        } else {
            shift = .off
        }
        shiftIsAutomatic = false
        lastShiftTap = now
    }

    private func tapSpace() {
        target?.playClick()
        let now = Date()
        if TypingBehavior.shouldCapitalizeStandaloneI(before: target?.textBeforeCursor) {
            target?.deleteBackward()
            target?.insertText("I")
        }
        if TypingBehavior.completesSentence(before: target?.textBeforeCursor, secondsSincePreviousSpace: now.timeIntervalSince(lastSpaceAt)) {
            target?.deleteBackward()
            target?.insertText(". ")
            lastSpaceAt = .distantPast
        } else {
            target?.insertText(" ")
            lastSpaceAt = now
        }
        if plane != .letters { plane = .letters }
        recomputeAutomaticShift()
        suggestions = []
    }

    private func startBackspaceRepeat() {
        performSingleBackspace()
        backspaceTicks = 0
        stopBackspaceRepeat()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.085, repeats: true) { _ in
            Task { @MainActor in
                backspaceTicks += 1
                if backspaceTicks < 5 { return }
                if backspaceTicks > 18 {
                    deleteWordBackward()
                } else {
                    performSingleBackspace()
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        backspaceTimer = timer
    }

    private func stopBackspaceRepeat() {
        backspaceTimer?.invalidate()
        backspaceTimer = nil
        backspaceTicks = 0
    }

    private func performSingleBackspace() {
        target?.playClick()
        target?.deleteBackward()
        recomputeAutomaticShift()
        updateSuggestions()
    }

    private func deleteWordBackward() {
        guard let before = target?.textBeforeCursor, !before.isEmpty else {
            target?.deleteBackward()
            return
        }
        var count = 0
        var idx = before.endIndex
        while idx > before.startIndex {
            let prev = before.index(before: idx)
            if !before[prev].isWhitespace { break }
            count += 1
            idx = prev
        }
        while idx > before.startIndex {
            let prev = before.index(before: idx)
            if before[prev].isWhitespace { break }
            count += 1
            idx = prev
        }
        for _ in 0..<max(1, count) {
            target?.deleteBackward()
        }
        recomputeAutomaticShift()
    }

    private func recomputeAutomaticShift() {
        guard plane == .letters, shift != .capsLock else { return }
        if shift == .oneShot && !shiftIsAutomatic { return }
        let should = TypingBehavior.shouldCapitalizeNext(
            before: target?.textBeforeCursor,
            mode: target?.autocapitalization ?? .sentences
        )
        shift = should ? .oneShot : .off
        shiftIsAutomatic = should
    }

    private func updateSuggestions() {
        guard let before = target?.textBeforeCursor,
              let lastWord = before.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).last,
              lastWord.count >= 2,
              !before.hasSuffix(" ") else {
            suggestions = []
            return
        }
        let word = String(lastWord)
        let nsRange = NSRange(location: 0, length: (word as NSString).length)
        let guesses = checker.guesses(forWordRange: nsRange, in: word, language: "en_US") ?? []
        let completions = checker.completions(forPartialWordRange: nsRange, in: word, language: "en_US") ?? []
        suggestions = Array((guesses + completions).prefix(3))
    }

    private func acceptSuggestion(_ word: String) {
        guard let before = target?.textBeforeCursor,
              let lastWord = before.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).last else { return }
        for _ in 0..<lastWord.count { target?.deleteBackward() }
        target?.insertText(word + " ")
        suggestions = []
        recomputeAutomaticShift()
    }

    // MARK: - Result Insertion & Undo

    private func tryDeliverReadyResult() {
        guard case .ready(let ready) = dictation.phase,
              ready.mayAutoInsert,
              dictation.canAutoInsertNow(),
              target?.canInsert == true else {
            return
        }
        insertSmart(ready.text, rawText: ready.rawText)
    }

    private func insertSmart(_ text: String, rawText: String) {
        let formatted = TypingBehavior.smartInsertionText(
            text,
            before: target?.textBeforeCursor,
            after: target?.textAfterCursor
        )
        target?.insertText(formatted)
        dictation.markInserted(text: formatted, rawText: rawText)
        recomputeAutomaticShift()

        undoHideWork?.cancel()
        undoHideWork = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            dictation.clearUndoBanner()
        }
    }

    private func replaceLastInserted(count: Int, with replacement: String) {
        guard let undo = dictation.lastInsertedUndoInfo,
              let before = target?.textBeforeCursor,
              before.hasSuffix(undo.insertedText) else {
            dictation.clearUndoBanner()
            return
        }
        for _ in 0..<count {
            target?.deleteBackward()
        }
        if !replacement.isEmpty {
            target?.insertText(replacement)
        }
    }

    private enum ShiftState: Equatable {
        case off, oneShot, capsLock
    }
}
#endif
