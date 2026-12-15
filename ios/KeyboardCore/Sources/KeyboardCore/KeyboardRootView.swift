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
    var documentID: UUID { get }
    var documentRevision: Int { get }
    var hasSelection: Bool { get }
    var allowsSwipeTyping: Bool { get }
    var autocapitalization: TypingBehavior.Autocapitalization { get }
    var returnKeyLabel: String { get }
    func playClick()
    var canInsert: Bool { get }
}

public struct KeyboardRootView: View {
    @State private var dictation: KeyboardDictation
    @State private var showingEmoji = false
    @State private var plane: KeyboardPlane = .letters
    @State private var shift: ShiftState = .oneShot
    @State private var shiftIsAutomatic = true
    @State private var lastShiftTap = Date.distantPast
    @State private var lastSpace: (at: TimeInterval, document: KeyboardDocument)?
    @GestureState private var isBackspaceHeld = false
    @GestureState private var isSpacebarHeld = false
    @State private var backspaceRepeat: Task<Void, Never>?
    @State private var isTrackpadActive = false
    @State private var lastTrackpadStep = 0
    @State private var undoHideWork: Task<Void, Never>?
    @State private var undoDocument: KeyboardDocument?
    @State private var suggestions: WordSuggestions?
    @State private var emojiIndex: EmojiSuggestions?
    @State private var spaceAfterEmoji: KeyboardDocument?
    @AppStorage("suggestEmoji") private var suggestEmoji = true
    @AppStorage("emojiTone") private var emojiTone = 0
    @AppStorage("swipeTypingEnabled") private var swipeTypingEnabled = true
    @State private var swipeResult: SwipeResult?
    @State private var levels: [Float] = Array(repeating: 0.1, count: 16)

    private weak var target: (any KeyboardTextTarget)?
    private let checker = UITextChecker()
    private let impactLight = UIImpactFeedbackGenerator(style: .light)
    private let selectionFeedback = UISelectionFeedbackGenerator()

    public init(dictation: KeyboardDictation, target: any KeyboardTextTarget) {
        _dictation = State(initialValue: dictation)
        self.target = target
    }

    public var body: some View {
        Group {
            switch dictation.phase {
            case .recording:
                KeyboardDictationPanel(
                    content: .recording(ready: dictation.isMicrophoneReady,
                                        seconds: dictation.recordedSeconds, levels: levels,
                                        caption: dictation.partialTranscript),
                    cancel: {
                        impactLight.impactOccurred()
                        dictation.cancelDictation()
                    },
                    confirm: {
                        impactLight.impactOccurred()
                        dictation.stopDictation()
                    },
                    nextKeyboard: panelKeyboardSwitch
                )
                .padding(.horizontal, 6)
            case .ready(let result) where !result.mayAutoInsert:
                KeyboardDictationPanel(
                    content: .review(text: result.text),
                    cancel: { dictation.dismissResult() },
                    confirm: { insertSmart(result.text, rawText: result.rawText) },
                    nextKeyboard: panelKeyboardSwitch
                )
                .padding(.horizontal, 6)
            case .warmIdle where showingEmoji, .failed where showingEmoji:
                EmojiPanel(
                    dictation: dictation, needsGlobe: target?.needsGlobeKey == true,
                    inputController: target as? UIInputViewController,
                    nextKeyboard: { target?.advanceToNextInputMode() },
                    onSelect: insertEmoji,
                    onDelete: performSingleBackspace,
                    onClose: { setEmojiPanel(false) }
                )
            default:
                VStack(spacing: 6) {
                    topFlowBar
                        .frame(height: 44)
                        .padding(.horizontal, 6)
                    keyboardRows
                        .opacity(isTrackpadActive ? 0.35 : 1.0)
                }
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 4)
        .background(Color(.systemGroupedBackground).opacity(0.6))
        .onAppear {
            if swipeTypingEnabled {
                Task.detached(priority: .utility) { _ = SwipeDecoder.english }
            }
            recomputeAutomaticShift()
            tryDeliverReadyResult()
        }
        .task(id: needsEmojiIndex) {
            guard needsEmojiIndex else { return }
            let loaded = await Task.detached(priority: .userInitiated) { EmojiSuggestions.shared }.value
            if !Task.isCancelled { emojiIndex = loaded }
        }
        .onDisappear {
            stopBackspaceRepeat()
            showingEmoji = false
            spaceAfterEmoji = nil
            swipeResult = nil
            suggestions = nil
            lastSpace = nil
            clearUndo()
        }
        .onChange(of: isBackspaceHeld) { _, held in
            if !held { stopBackspaceRepeat() }
        }
        .onChange(of: isSpacebarHeld) { _, held in
            if !held { endTrackpad() }
        }
        .onChange(of: swipeTypingEnabled) { _, enabled in
            swipeResult = nil
            dictation.refreshSwipeWords(enabled: enabled)
            if enabled {
                Task.detached(priority: .utility) { _ = SwipeDecoder.english }
            }
        }
        .onChange(of: dictation.phase) { _, phase in
            if phase.isBusy {
                showingEmoji = false
                suggestions = nil
                spaceAfterEmoji = nil
            }
            if phase == .recording {
                levels = Array(repeating: 0.1, count: levels.count)
                stopBackspaceRepeat()
            }
            swipeResult = nil
            tryDeliverReadyResult()
        }
        #if DEBUG
        .onChange(of: suggestedEmoji.first?.id) { _, glyph in
            dictation.firstEmojiSuggestion = glyph
        }
        .onChange(of: dictation.testAction) { _, action in
            switch action {
            case .swipe:
                if let currentDocument {
                    let trace = KeyboardSelfTest.helloTrace()
                    finishSwipe(trace.points, keys: trace.keys, document: currentDocument)
                }
            case .undo: replaceLastInserted(with: "")
            case .insert:
                if case .ready(let result) = dictation.phase {
                    insertSmart(result.text, rawText: result.rawText)
                }
            case .typeLove:
                for letter in "I love" { tapCharacter(String(letter)) }
            case .chooseHeart:
                if let first = suggestedEmoji.first, let document = emojiDocument {
                    acceptEmoji(first.glyph(tone: emojiTone), from: document)
                }
            case .typeNext: tapCharacter("a")
            case .clearTest:
                spaceAfterEmoji = nil
                suggestions = nil
                recomputeAutomaticShift()
            case .openEmoji: setEmojiPanel(true)
            default: break
            }
        }
        #endif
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
        let matches = suggestedEmoji
        if let result = swipeResult, !result.choices.isEmpty, canUseSwipeResults {
            HStack(spacing: 6) {
                keyboardSettings
                ForEach(result.choices, id: \.self) { word in
                    Button {
                        chooseSwipeWord(word)
                    } label: {
                        Text(word)
                            .font(.callout.weight(.medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(result.insertion.isEmpty ? "Inserts this word" : "Replaces the last swipe word")
                }
                if let first = matches.first {
                    emojiChip(first, document: result.document)
                }
                Button {
                    swipeResult?.choices = []
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss swipe suggestions")
                if dictation.blocker == nil {
                    dictationButton
                }
            }
            .padding(.horizontal, 4)
        } else if let document = emojiDocument, !matches.isEmpty {
            HStack(spacing: 4) {
                keyboardSettings
                suggestionChips
                if suggestions?.words.isEmpty != false { Spacer(minLength: 0) }
                ForEach(matches.prefix(suggestions?.words.isEmpty == false ? 2 : 3)) { entry in
                    emojiChip(entry, document: document)
                }
                if suggestions?.words.isEmpty != false { Spacer(minLength: 0) }
                if dictation.blocker == nil {
                    dictationButton
                } else {
                    Button {
                        suggestions = nil
                        swipeResult = nil
                    } label: {
                        Image(systemName: "xmark").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Dismiss suggestions")
                }
            }
            .padding(.horizontal, 4)
        } else if let blocker = dictation.blocker {
            HStack(spacing: 8) {
                keyboardSettings
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.caption)
                Text(blocker.message)
                    .font(.caption.weight(.medium))
                    .lineLimit(2)
                Spacer()
                if blocker == .notProvisioned {
                    Link("Open App", destination: URL(string: "personalflow://setup")!)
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
                        replaceLastInserted(with: undo.rawText)
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.quaternary, in: Capsule())
                }
                Button("Undo") {
                    replaceLastInserted(with: "")
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(.quaternary, in: Capsule())
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.ultraThinMaterial, in: Capsule())
        } else if dictation.phase == .processing {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Transcribing & Polishing…")
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                Spacer()
                Button("Cancel") { dictation.cancelDictation() }
                    .font(.caption.weight(.semibold))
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
        } else {
            HStack(spacing: 6) {
                keyboardSettings
                suggestionChips
                if suggestions?.words.isEmpty != false { Spacer(minLength: 0) }
                dictationButton
            }
            .padding(.horizontal, 4)
        }
    }

    private var dictationButton: some View {
        Button {
            swipeResult = nil
            impactLight.impactOccurred()
            dictation.startDictation(context: FieldContext(
                surroundingText: ReferenceContextPolicy.keyboardWindow(
                    before: target?.textBeforeCursor,
                    after: target?.textAfterCursor
                )
            ))
        } label: {
            Image(systemName: "mic.fill")
                .font(.system(size: 18, weight: .semibold))
                .frame(width: 44, height: 44)
                .background(Color.accentColor, in: Circle())
                .foregroundStyle(.white)
        }
        .accessibilityLabel("Dictate")
    }

    private var keyboardSettings: some View {
        Menu {
            Picker("Writing tone", selection: Binding(
                get: { dictation.activeToneID },
                set: { dictation.setTone($0) }
            )) {
                ForEach(ToneProfile.builtInDefaults) { tone in
                    Text(tone.name).tag(tone.id)
                }
            }
            .pickerStyle(.menu)
            Toggle("Emoji suggestions", isOn: $suggestEmoji)
            Toggle("Swipe to Type", isOn: $swipeTypingEnabled)
            Link("Open Personal Flow Settings", destination: URL(string: "personalflow://settings")!)
        } label: {
            Image(systemName: "gearshape.fill")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .background(.ultraThinMaterial, in: Circle())
        }
        .accessibilityLabel("Keyboard settings")
    }

    @ViewBuilder
    private var suggestionChips: some View {
        if let suggestions, !suggestions.words.isEmpty {
            HStack(spacing: 4) {
                ForEach(suggestions.words, id: \.self) { word in
                    Button {
                        acceptSuggestion(word)
                    } label: {
                        Text(word)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .padding(.horizontal, 8)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var panelKeyboardSwitch: (() -> Void)? {
        guard let target, target.needsGlobeKey else { return nil }
        return { [weak target] in target?.advanceToNextInputMode() }
    }

    // MARK: - Keyboard Rows

    private var keyboardRows: some View {
        let layout = KeyboardLayout.layout(
            for: plane,
            hasGlobeKey: target?.needsGlobeKey ?? true,
            returnLabel: target?.returnKeyLabel ?? "return"
        )
        return GeometryReader { geo in
            let spacing: CGFloat = 5
            let rowSpacing: CGFloat = 8
            let rowHeight = max(1, (geo.size.height - rowSpacing * 3) / 4)
            let rows = layout.rows.enumerated().map { index, row in
                let weight = row.reduce(0) { $0 + $1.relativeWidth }
                let available = max(1, geo.size.width - spacing * CGFloat(row.count - 1))
                var x: CGFloat = 0
                return row.map { key in
                    let width = available * key.relativeWidth / weight
                    defer { x += width + spacing }
                    return (key, CGRect(x: x, y: CGFloat(index) * (rowHeight + rowSpacing),
                                        width: width, height: rowHeight))
                }
            }
            VStack(spacing: rowSpacing) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: spacing) {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, pair in
                            keyView(for: pair.0, width: pair.1.width, height: rowHeight)
                        }
                    }
                }
            }
            .overlay {
                if plane == .letters && swipeTypingEnabled {
                    let keys = Dictionary(uniqueKeysWithValues: rows.flatMap { $0 }.compactMap { key, frame in
                        if case .character(let letter) = key { return (letter, frame) }
                        return nil
                    } as [(String, CGRect)])
                    SwipeTouchSurface(keys: keys, canTrack: {
                        canUseSwipeResults && target?.canInsert == true
                            && target?.allowsSwipeTyping == true && target?.hasSelection == false
                    }, onStart: { currentDocument }, onTap: { letter in
                        tapCharacter(shift == .off ? letter : letter.uppercased())
                    }, onSwipe: { points, document in
                        finishSwipe(points, keys: keys, document: document)
                    })
                    .accessibilityHidden(true)
                }
            }
        }
        .padding(.horizontal, 3)
    }

    @ViewBuilder
    private func keyView(for key: Key, width: CGFloat, height: CGFloat) -> some View {
        switch key {
        case .character(let ch):
            let display = (plane == .letters && shift != .off) ? ch.uppercased() : ch
            Button {
                tapCharacter(display)
            } label: {
                Text(display)
                    .font(.system(size: 24, weight: .regular))
                    .frame(width: width, height: height)
                    .background(keyBackground(isSpecial: false, isPressed: false))
                    .foregroundStyle(.primary)
            }
            .buttonStyle(.plain)

        case .shift:
            Button {
                tapShift()
            } label: {
                Image(systemName: shift == .locked ? "capslock.fill" : (shift == .oneShot ? "shift.fill" : "shift"))
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: width, height: height)
                    .background(keyBackground(isSpecial: shift == .off, isPressed: shift != .off))
                    .foregroundStyle(shift != .off ? Color.accentColor : .primary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Shift")
            .accessibilityValue(shift == .locked ? "Caps Lock" : (shift == .oneShot ? "On" : "Off"))

        case .backspace:
            Image(systemName: "delete.left")
                .font(.system(size: 17, weight: .medium))
                .frame(width: width, height: height)
                .background(keyBackground(isSpecial: true, isPressed: isBackspaceHeld))
                .foregroundStyle(.primary)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .updating($isBackspaceHeld) { _, held, _ in held = true }
                        .onChanged { _ in startBackspaceRepeat() }
                        .onEnded { _ in stopBackspaceRepeat() }
                )
                .accessibilityLabel("Backspace")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { performSingleBackspace() }

        case .plane(let nextPlane, let label):
            Button {
                target?.playClick()
                swipeResult?.choices = []
                plane = nextPlane
            } label: {
                Text(label)
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: width, height: height)
                    .background(keyBackground(isSpecial: true, isPressed: false))
                    .foregroundStyle(.primary)
            }
            .buttonStyle(.plain)

        case .emoji:
            Button { setEmojiPanel(true) } label: {
                Image(systemName: "face.smiling")
                    .font(.system(size: 20))
                    .frame(width: width, height: height)
                    .background(keyBackground(isSpecial: true, isPressed: false))
                    .foregroundStyle(.primary)
            }
            .buttonStyle(.plain)
            .disabled(!canUseSwipeResults)
            .accessibilityLabel("Emoji")

        case .globe:
            KeyboardGlobe(controller: target as? UIInputViewController,
                          fallback: { target?.advanceToNextInputMode() })
                .frame(width: width, height: height)
                .background(keyBackground(isSpecial: true, isPressed: false))

        case .space:
            Text(isTrackpadActive ? "◀  cursor  ▶" : "space")
                .font(.system(size: 14))
                .foregroundStyle(isTrackpadActive ? Color.accentColor : .secondary)
                .frame(width: width, height: height)
                .background(keyBackground(isSpecial: false, isPressed: isTrackpadActive))
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .updating($isSpacebarHeld) { _, held, _ in held = true }
                        .onChanged { value in
                            if isTrackpadActive || abs(value.translation.width) > 18 {
                                if !isTrackpadActive {
                                    isTrackpadActive = true
                                    swipeResult = nil
                                    suggestions = nil
                                    clearUndo()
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
                            endTrackpad()
                        }
                )
                .accessibilityLabel("Space")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { tapSpace() }

        case .return(let label):
            let isAction = label != "return"
            Button {
                swipeResult = nil
                clearUndo()
                target?.playClick()
                target?.insertText("\n")
                recomputeAutomaticShift()
                updateSuggestions()
            } label: {
                Text(label.capitalized)
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: width, height: height)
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

    private func setEmojiPanel(_ visible: Bool) {
        guard !visible || canUseSwipeResults else { return }
        stopBackspaceRepeat()
        endTrackpad()
        lastSpace = nil
        swipeResult = nil
        suggestions = nil
        clearUndo()
        plane = .letters
        showingEmoji = visible
        if !visible { recomputeAutomaticShift() }
    }

    private func insertEmoji(_ glyph: String) -> Bool {
        guard showingEmoji, canUseSwipeResults, let target, target.canInsert else { return false }
        target.playClick()
        target.insertText(glyph)
        shift.consumedByCharacter()
        return true
    }

    private func tapCharacter(_ ch: String) {
        clearUndo()
        target?.playClick()
        let pending = swipeResult?.expectsSpace == true ? swipeResult?.document : spaceAfterEmoji
        let pendingSpace = pending.map { snapshot in currentDocument.map(snapshot.matches) == true } ?? false
        spaceAfterEmoji = nil
        swipeResult = nil
        if pendingSpace && (ch.first?.isLetter == true || ch.first?.isNumber == true) {
            target?.insertText(" ")
        }
        if ".!?,;:".contains(ch), TypingBehavior.shouldCapitalizeStandaloneI(before: target?.textBeforeCursor) {
            target?.deleteBackward()
            target?.insertText("I")
        }
        target?.insertText(ch)
        shift.consumedByCharacter()
        recomputeAutomaticShift()
        updateSuggestions()
    }

    private func tapShift() {
        target?.playClick()
        let now = Date()
        shift.tapped(withinDoubleTapWindow: now.timeIntervalSince(lastShiftTap) < 0.35)
        shiftIsAutomatic = false
        lastShiftTap = now
    }

    private func tapSpace() {
        guard let target else { return }
        clearUndo()
        swipeResult = nil
        target.playClick()
        let now = ProcessInfo.processInfo.systemUptime
        if TypingBehavior.shouldCapitalizeStandaloneI(before: target.textBeforeCursor) {
            target.deleteBackward()
            target.insertText("I")
        }
        let document = currentDocument
        if let lastSpace, let document, lastSpace.document.matches(document),
           TypingBehavior.completesSentence(before: document.before, secondsSincePreviousSpace: now - lastSpace.at) {
            target.deleteBackward()
            target.insertText(". ")
            self.lastSpace = nil
        } else {
            target.insertText(" ")
            lastSpace = document.map { (now, $0.afterInserting(" ", revision: target.documentRevision)) }
        }
        if plane != .letters { plane = .letters }
        recomputeAutomaticShift()
        updateSuggestions()
    }

    private func endTrackpad() {
        isTrackpadActive = false
        lastTrackpadStep = 0
    }

    private func startBackspaceRepeat() {
        guard backspaceRepeat == nil else { return }
        performSingleBackspace()
        backspaceRepeat = Task { @MainActor in
            let clock = ContinuousClock()
            let wordRepeatStart = clock.now + .milliseconds(1_615)
            do {
                try await Task.sleep(for: .milliseconds(425))
                while !Task.isCancelled {
                    guard target?.canInsert == true else { return }
                    if clock.now >= wordRepeatStart {
                        deleteWordBackward()
                    } else {
                        performSingleBackspace()
                    }
                    try await Task.sleep(for: .milliseconds(85))
                }
            } catch {
                return
            }
        }
    }

    private func stopBackspaceRepeat() {
        backspaceRepeat?.cancel()
        backspaceRepeat = nil
    }

    private func performSingleBackspace() {
        swipeResult = nil
        clearUndo()
        target?.playClick()
        target?.deleteBackward()
        guard !showingEmoji else { return }
        recomputeAutomaticShift()
        updateSuggestions()
    }

    private func deleteWordBackward() {
        guard let target else { return }
        let reversed = (target.textBeforeCursor ?? "").reversed()
        let spaces = reversed.prefix(while: \.isWhitespace).count
        let word = reversed.dropFirst(spaces).prefix { !$0.isWhitespace }.count
        for _ in 0..<max(1, spaces + word) {
            target.deleteBackward()
        }
        recomputeAutomaticShift()
        updateSuggestions()
    }

    private func recomputeAutomaticShift() {
        guard plane == .letters, shift != .locked else { return }
        if shift == .oneShot && !shiftIsAutomatic { return }
        let should = TypingBehavior.shouldCapitalizeNext(
            before: target?.textBeforeCursor,
            mode: target?.autocapitalization ?? .sentences
        )
        shift = should ? .oneShot : .off
        shiftIsAutomatic = should
    }

    private struct WordSuggestions {
        let document: KeyboardDocument
        let originalWord: String
        let words: [String]
    }

    private func updateSuggestions() {
        guard let target, target.allowsSwipeTyping,
              let document = currentDocument, !document.hasSelection else {
            suggestions = nil
            return
        }
        guard let word = TypingBehavior.suggestionWord(before: target.textBeforeCursor, after: document.after) else {
            suggestions = document.before.last == " "
                ? WordSuggestions(document: document, originalWord: "", words: []) : nil
            return
        }
        let range = NSRange(word.startIndex..<word.endIndex, in: word)
        let guesses = checker.guesses(forWordRange: range, in: word, language: "en_US") ?? []
        let completions = checker.completions(forPartialWordRange: range, in: word, language: "en_US") ?? []
        var seen: Set<String> = [word]
        let words = Array((guesses + completions).filter { seen.insert($0).inserted }.prefix(2))
        suggestions = WordSuggestions(document: document, originalWord: word, words: words)
    }

    private func acceptSuggestion(_ word: String) {
        guard let target, let suggestions, let current = currentDocument,
              target.allowsSwipeTyping, suggestions.document.matches(current),
              TypingBehavior.suggestionWord(before: target.textBeforeCursor, after: current.after) == suggestions.originalWord
        else {
            self.suggestions = nil
            return
        }
        clearUndo()
        for _ in suggestions.originalWord { target.deleteBackward() }
        target.insertText(TypingBehavior.suggestionInsertion(word, after: current.after))
        self.suggestions = currentDocument.map { WordSuggestions(document: $0, originalWord: "", words: []) }
        recomputeAutomaticShift()
    }

    // MARK: - Emoji suggestions

    private var emojiDocument: KeyboardDocument? {
        guard suggestEmoji, !showingEmoji, dictation.phase == .warmIdle,
              dictation.lastInsertedUndoInfo == nil else { return nil }
        if let result = swipeResult { return result.insertion.isEmpty ? nil : result.document }
        return suggestions?.document
    }

    private var needsEmojiIndex: Bool {
        emojiIndex == nil && emojiDocument != nil
    }

    private var suggestedEmoji: [EmojiEntry] {
        guard let document = emojiDocument, let emojiIndex else { return [] }
        return emojiIndex.matches(in: document)
    }

    private func emojiChip(_ entry: EmojiEntry, document: KeyboardDocument) -> some View {
        let glyph = entry.glyph(tone: emojiTone)
        return Button { acceptEmoji(glyph, from: document) } label: {
            Text(glyph).font(.system(size: 26)).lineLimit(1)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Insert \(entry.name)")
        .accessibilityHint("Replaces the matching word or phrase")
    }

    private func acceptEmoji(_ glyph: String, from document: KeyboardDocument) {
        defer {
            swipeResult = nil
            suggestions = nil
        }
        guard let target, target.allowsSwipeTyping, let current = currentDocument,
              emojiDocument == document,
              let edit = emojiIndex?.replacement(glyph, from: document, at: current,
                                                 beforeCursor: target.textBeforeCursor) else { return }
        clearUndo()
        lastSpace = nil
        target.playClick()
        for _ in edit.trigger { target.deleteBackward() }
        target.insertText(edit.text)
        spaceAfterEmoji = edit.text.last == " " ? nil : currentDocument
        EmojiRecents.record(glyph)
        shift.consumedByCharacter()
        recomputeAutomaticShift()
    }

    // MARK: - Swipe Typing

    private struct SwipeResult {
        var document: KeyboardDocument
        let original: KeyboardDocument
        var choices: [String]
        var insertion: String

        var expectsSpace: Bool { insertion.last?.isLetter == true }
    }

    private var canUseSwipeResults: Bool {
        switch dictation.phase {
        case .warmIdle, .failed: return true
        case .recording, .processing, .ready: return false
        }
    }

    private var currentDocument: KeyboardDocument? {
        guard let target, target.canInsert else { return nil }
        return KeyboardDocument(id: target.documentID, revision: target.documentRevision,
                                before: target.textBeforeCursor, after: target.textAfterCursor,
                                hasSelection: target.hasSelection)
    }

    private func finishSwipe(_ points: [CGPoint], keys: [String: CGRect], document: KeyboardDocument) {
        guard canUseSwipeResults, target?.allowsSwipeTyping == true,
              let current = currentDocument, document.matches(current),
              let first = keys["q"], let second = keys["a"] else { return }
        let width = max(1, first.width + 5)
        let height = max(1, second.midY - first.midY)
        func normalize(_ point: CGPoint) -> CGPoint {
            CGPoint(x: point.x / width, y: point.y / height)
        }
        let centers = "abcdefghijklmnopqrstuvwxyz".compactMap { letter in
            keys[String(letter)].map { normalize(CGPoint(x: $0.midX, y: $0.midY)) }
        }
        let candidates = SwipeDecoder.english.candidates(
            for: points.map(normalize), centers: centers, personal: dictation.personalDecoder
        )
        guard !candidates.isEmpty else {
            swipeResult?.choices = []
            return
        }
        let words = candidates.map { item in
            if shift == .locked { return item.word.uppercased() }
            if shift == .oneShot || target?.autocapitalization == .words {
                return item.word.prefix(1).uppercased() + item.word.dropFirst()
            }
            return item.word
        }
        suggestions = nil
        var result = SwipeResult(document: current, original: current, choices: words, insertion: "")
        if SwipeDecoder.shouldInsert(candidates), let first = words.first {
            result.choices.removeFirst()
            insertSwipeWord(first, result: &result)
        }
        swipeResult = result
    }

    private func chooseSwipeWord(_ word: String) {
        guard var result = swipeResult, let current = currentDocument,
              result.document.matches(current) else {
            swipeResult = nil
            return
        }
        for _ in result.insertion { target?.deleteBackward() }
        result.choices = []
        insertSwipeWord(word, result: &result)
        swipeResult = result
    }

    private func insertSwipeWord(_ word: String, result: inout SwipeResult) {
        guard let target else { return }
        let insertion = TypingBehavior.smartInsertionText(word, before: result.original.before,
                                                          after: result.original.after)
        clearUndo()
        target.playClick()
        target.insertText(insertion)
        result.insertion = insertion
        result.document = result.original.afterInserting(insertion, revision: target.documentRevision)
        shift.consumedByCharacter()
        recomputeAutomaticShift()
    }

    // MARK: - Result Insertion & Undo

    private func tryDeliverReadyResult() {
        guard case .ready(let ready) = dictation.phase, ready.mayAutoInsert else { return }
        guard dictation.canAutoInsertNow(), target?.canInsert == true else {
            // The field changed or cannot take text: keep the result on screen for an explicit Insert.
            dictation.keepResultForManualInsert()
            return
        }
        insertSmart(ready.text, rawText: ready.rawText)
    }

    private func insertSmart(_ text: String, rawText: String) {
        guard let target, let document = currentDocument else { return }
        let before = target.textBeforeCursor
        let after = target.textAfterCursor
        let formatted = TypingBehavior.smartInsertionText(text, before: before, after: after)
        // Use Raw deletes the inserted characters, so its replacement carries the same spacing.
        let formattedRaw = TypingBehavior.smartInsertionText(rawText, before: before, after: after)
        target.insertText(formatted)
        undoDocument = document.afterInserting(formatted, revision: target.documentRevision)
        dictation.markInserted(text: formatted, rawText: formattedRaw)
        recomputeAutomaticShift()

        undoHideWork?.cancel()
        undoHideWork = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            clearUndo()
        }
    }

    private func clearUndo() {
        guard undoDocument != nil || dictation.lastInsertedUndoInfo != nil else { return }
        undoHideWork?.cancel()
        undoHideWork = nil
        undoDocument = nil
        dictation.clearUndoBanner()
    }

    private func replaceLastInserted(with replacement: String) {
        defer { clearUndo() }
        guard let target, let undo = dictation.lastInsertedUndoInfo,
              let current = currentDocument, undoDocument?.matches(current) == true,
              target.textBeforeCursor?.hasSuffix(undo.insertedText) == true else { return }
        for _ in undo.insertedText { target.deleteBackward() }
        if !replacement.isEmpty { target.insertText(replacement) }
        recomputeAutomaticShift()
        updateSuggestions()
    }
}
#endif
