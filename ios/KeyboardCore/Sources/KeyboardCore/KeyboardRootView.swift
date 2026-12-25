#if canImport(UIKit)
import PersonalFlowContracts
import SwiftUI
import UIKit

public struct KeyboardRootView: View {
    /// Full and Split are equally tall, so choosing one never moves the text above the keyboard.
    public static func preferredHeight(for width: CGFloat, posture: KeyboardPosture? = nil) -> CGFloat {
        KeyboardGrid.preferredHeight(width: width, arrangement: posture?.opensSideways == true ? .wide : .standard,
                                     tallScreen: posture?.opensUpright == true)
    }

    @Environment(\.colorScheme) private var scheme
    private var preferences = KeyboardPreferences()
    @State private var dictation: KeyboardDictation
    @State private var showingEmoji = false
    @State private var showingSettings = false
    @State private var editor = KeyboardMessageEditor()
    /// There is a message or a selection that the wand and the formats can change.
    @State private var hasText = false
    @State private var lastDictation: (text: String, document: KeyboardDocument)?
    @State private var typedToken: TypedToken?
    @State private var lateHost = LateHost()
    @State private var typedContext: TypedContext?
    private var adaptation: KeyboardLearning { dictation.adaptation }
    @State private var pending = PendingEdits()
    /// What the suggestion bar was last computed for, so the host's echo of a key is not work twice.
    @State private var refreshed: (document: KeyboardDocument, swipe: Bool, caps: TypingBehavior.Autocapitalization)?
    @State private var settingsPage: KeyboardSettingsPanel.SettingsPage?
    @State private var plane: KeyboardPlane = .letters
    @State private var shift = ShiftKey()
    /// The field the current plane and Shift belong to.
    @State private var fieldID: UUID?
    @GestureState private var isBackspaceHeld = false
    @State private var backspaceRepeat: Task<Void, Never>?
    @State private var spacePresses = SpacePresses()
    private var isTrackpadActive: Bool { spacePresses.movesCursor }
    @GestureState private var isControlHeld = false
    @State private var controlPressed = false
    @State private var letterTouches = SwipeTouchSurface.Link()
    @State private var undoHideWork: Task<Void, Never>?
    @State private var suggestions: WordSuggestions?
    @State private var emojiIndex: EmojiSuggestions?
    @Environment(\.verticalSizeClass) private var sizeClass
    @State private var calibration = SwipeCalibration.loadLocal()
    @State private var correctionRetype: CorrectionRetype?
    @State private var correctionTimeout: Task<Void, Never>?
    @State private var spelling = TypingSpelling()
    @State private var swipeResult: SwipeResult?
    @State private var pendingLift: Task<Void, Never>?
    @State private var swipeLearning = SwipeLearning.loadLocal()
    @State private var levels: [Float] = Array(repeating: 0.1, count: 16)

    private weak var target: (any KeyboardTextTarget)?
    private let posture: KeyboardPosture
    private let impactLight = UIImpactFeedbackGenerator(style: .light)
    private let selectionFeedback = UISelectionFeedbackGenerator()

    public init(dictation: KeyboardDictation, target: any KeyboardTextTarget, posture: KeyboardPosture = KeyboardPosture()) {
        _dictation = State(initialValue: dictation)
        self.target = target
        self.posture = posture
    }

    private var arrangement: KeyboardArrangement {
        KeyboardArrangement(opensSideways: posture.opensSideways, prefersSplit: preferences.splitKeyboard)
    }

    public var body: some View {
        Group {
            if editor.showingPanel {
                MessageEditPanel(editor: editor, apply: applyRewrite) {
                    WandMenu(choices: .init(changesText: true, rewrites: offeredRewrites), isRound: true, actions: wandActions).equatable()
                }
            } else {
            switch dictation.phase {
            case .recording:
                KeyboardDictationPanel(
                    content: .recording(ready: dictation.isMicrophoneReady,
                                        seconds: dictation.recordedSeconds, levels: levels,
                                        caption: dictation.continuousWarning ?? dictation.partialTranscript,
                                        afterStop: dictation.showsWordsAfterRecording),
                    cancel: {
                        if preferences.keyboardHaptics { impactLight.impactOccurred() }
                        dictation.cancelKeepingRecording()
                    },
                    confirm: {
                        if preferences.keyboardHaptics { impactLight.impactOccurred() }
                        dictation.stopDictation(context: fieldContext)
                    },
                    wand: WandMenu(
                        choices: .init(dictationStyles: dictation.styles, dictationID: dictation.styleID,
                                       dictation: .thisOne(canKeep: dictation.styleID != dictation.defaultStyleID)),
                        isRound: true,
                        actions: .init(pickStyle: dictation.pickStyle, keepStyle: { dictation.setDefaultStyle(dictation.styleID) })),
                    microphone: dictation.microphoneName,
                    nextKeyboard: panelKeyboardSwitch
                )
                .accentColor(dictationTeal)
                .padding(.horizontal, 6)
            case .ready(let result) where !result.mayAutoInsert:
                KeyboardDictationPanel(
                    content: .review(text: result.text, insertFailed: result.insertFailed, notice: result.styleNotice),
                    cancel: { dictation.dismissResult() },
                    confirm: { insertSmart(result.text, rawText: result.rawText, styleNotice: result.styleNotice) },
                    nextKeyboard: panelKeyboardSwitch
                )
                .accentColor(dictationTeal)
                .padding(.horizontal, 6)
            case .warmIdle where showingSettings, .failed where showingSettings:
                KeyboardSettingsPanel(dictation: dictation, target: target,
                    settingsPage: $settingsPage, swipeResult: $swipeResult, calibration: $calibration,
                    swipeLearning: $swipeLearning, canFormat: hasText,
                    format: runQuickEdit, close: { setSettingsPanel(false) },
                    resetInput: { forgetTap(); suggestions = nil })
            case .warmIdle where showingEmoji, .failed where showingEmoji:
                EmojiPanel(
                    dictation: dictation, privateTyping: preferences.privateTyping, needsGlobe: target?.needsGlobeKey == true,
                    inputController: target as? UIInputViewController,
                    nextKeyboard: { target?.advanceToNextInputMode() },
                    onSelect: insertEmoji,
                    onDelete: performSingleBackspace,
                    onClose: { setEmojiPanel(false) }
                )
            default:
                VStack(spacing: 0) {
                    topFlowBar
                        .frame(height: 44)
                    keyboardRows
                        .opacity(isTrackpadActive ? 0.35 : 1.0)
                }
            }
            }
        }
        .environment(\.keyboardArrangement, arrangement)
        .padding(.top, 3)
        .padding(.bottom, showingEmoji ? 4 : 0)
        .frame(width: posture.openWidth)
        .frame(minWidth: 0, maxWidth: .infinity)
        // iOS draws the keyboard's background, past the edges of this view, so a solid tray would show as a box.
        // A trace of colour stays because iOS passes touches through where a keyboard draws nothing.
        .background(KeyboardPalette.tray(scheme).opacity(0.02))
        .clipped()
        // The safe area here is only the room below the last row, which `OpenKeyboard` already leaves.
        .ignoresSafeArea(.container, edges: posture.opensSideways ? .bottom : [])
        .onAppear {
            if preferences.automaticCorrection || preferences.predictWords || preferences.swipeTypingEnabled {
                prepareTyping()
            }
            fieldID = currentDocument?.id
            refreshAfterEdit()
            tryDeliverReadyResult()
        }
        .onChange(of: dictation.hostRevision) { _, _ in
            if editor.source != nil && !sourceIsCurrent() { editor.invalidate() }
            if editor.undo != nil, editor.source == nil, target?.hasSelection == true { editor.dismissFeedback() }
            if let undo = editor.undo, target?.documentID != undo.document.id { editor.dismissUndo() }
            let snapshot = currentDocument
            if let id = snapshot?.id, id != fieldID {
                if fieldID != nil { resetKeys() }
                fieldID = id
            }
            if let snapshot { lateHost.saw(snapshot) }
            reconcileEdits(at: snapshot)
            if pending.late != nil {
                correctLateWords()
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(LateWords.settling + 0.01))
                    correctLateWords()
                }
            }
            guard canUseSwipeResults, !showingEmoji, !showingSettings, !isTrackpadActive else { return }
            if var result = swipeResult, let snapshot {
                // SwiftUI may deliver a host refresh from the prior gesture
                // while the proxy still exposes its pre-insertion text.
                if result.waitingForInsertion(result.document, at: snapshot) { return }
                if result.acknowledge(at: snapshot) {
                    swipeResult = result
                    return
                }
            }
            cancelPendingLift()
            swipeResult = nil
            if let refreshed, let snapshot, refreshed.document.sameInsertionPoint(as: snapshot),
               refreshed.swipe == target?.allowsSwipeTyping, refreshed.caps == target?.autocapitalization { return }
            refreshAfterEdit()
        }
        .task(id: needsEmojiIndex) {
            guard needsEmojiIndex else { return }
            let loaded = await Task.detached(priority: .userInitiated) { EmojiSuggestions.shared }.value
            if !Task.isCancelled { emojiIndex = loaded }
        }
        .onDisappear {
            dictation.appLaunch.reset()
            adaptation.endSession()
            editor.close()
            lastDictation = nil
            forgetTap()
            pending = PendingEdits()
            lateHost = LateHost()
            refreshed = nil
            cancelPendingLift()
            stopBackspaceRepeat()
            showingSettings = false
            showingEmoji = false
            swipeResult = nil
            suggestions = nil
            resetKeys()
            clearUndo()
        }
        .onChange(of: isBackspaceHeld) { _, held in
            if !held { stopBackspaceRepeat() }
        }
        .onChange(of: arrangement) { _, _ in
            // Text, Shift, the page, corrections, panels and dictation all outlive a new arrangement.
            // Only a key still held on the old one has to stop.
            stopBackspaceRepeat()
        }
        .onChange(of: isControlHeld) { _, held in
            if !held { controlPressed = false }
        }
        .onChange(of: preferences.swipeTypingEnabled) { _, enabled in
            cancelPendingLift()
            if swipeResult?.insertion.isEmpty == true { swipeResult = nil }
            swipeResult?.dismissChoices()
            dictation.refreshSwipeWords(enabled: enabled)
            if enabled { prepareTyping() }
        }
        .onChange(of: dictation.swipeWords) { _, _ in
            cancelPendingLift()
            swipeResult?.dropEvidence()
            swipeResult?.dismissChoices()
            suggestions = nil
            forgetTap()
            if !showingSettings && !showingEmoji && !isTrackpadActive { refreshAfterEdit() }
        }
        .onChange(of: dictation.phase) { old, phase in
            // The key that cleared a failure has already updated the bar and the swipe choices.
            if case .failed = old, phase == .warmIdle { return }
            cancelPendingLift()
            stopBackspaceRepeat()
            refreshed = nil
            if phase.isBusy {
                forgetTap()
                pending.clearSpacing()
                dismissCorrection()
                showingSettings = false
                showingEmoji = false
                suggestions = nil
            }
            if phase == .recording {
                levels = Array(repeating: 0.1, count: levels.count)
            }
            swipeResult = nil
            tryDeliverReadyResult()
        }
        #if DEBUG
        .onChange(of: suggestions?.words) { _, words in
            KeyboardSelfTest.inspectWords?(words ?? [])
        }
        .onChange(of: suggestedEmoji.first?.id) { _, glyph in
            dictation.firstEmojiSuggestion = glyph
        }
        .onChange(of: dictation.testAction) { _, action in
            switch action {
            case .undo: replaceLastInserted(with: "")
            case .insert:
                if case .ready(let result) = dictation.phase {
                    insertSmart(result.text, rawText: result.rawText, styleNotice: result.styleNotice)
                }
            case .letters: switchPlane(to: .letters)
            case .numbers: switchPlane(to: .numbers)
            case .symbols: switchPlane(to: .symbols)
            case .showSettings: setSettingsPanel(true)
            case .showTyping: settingsPage = .typing
            case .showPrivacy: settingsPage = .privacy
            case .chooseExample(let word): acceptSuggestion(word)
            case .closeSettings: setSettingsPanel(false)
            case .learnLocalWords(let enabled):
                preferences.learnFrequentWords = enabled
            case .typeExample(let text):
                for ch in text {
                    if ch == " " { tapSpace() }
                    else if ch == "\u{8}" { performSingleBackspace() }
                    else if ch == "\n" { tapReturn() }
                    else { tapCharacter(String(ch)) }
                }
            case .typeWorld:
                for letter in "world" { tapCharacter(String(letter)) }
            case .typeThank:
                for ch in "Thank" { tapCharacter(String(ch)) }
                tapSpace()
            case .chooseYou:
                if suggestions?.words.first == "you" { acceptSuggestion("you") }
            case .typeDigits:
                if plane == .numbers { for digit in "123" { tapCharacter(String(digit)) } }
            case .typeSpace: tapSpace()
            case .typePeriod: tapCharacter(".")
            case .typeLove:
                for letter in "I love" { tapCharacter(String(letter)) }
            case .chooseHeart:
                if let first = suggestedEmoji.first, let document = emojiDocument {
                    acceptEmoji(first.glyph(tone: preferences.emojiTone), from: document)
                }
            case .typeNext: tapCharacter("a")
            case .manualSwipe: preferences.autoInsertSwipe = false
            case .autoSwipe: preferences.autoInsertSwipe = true
            case .acceptFirstSwipe:
                if let first = swipeResult?.choices.first { chooseSwipeWord(first) }
            case .previousSwipe: swipeResult?.switchWord()
            case .learnOn: preferences.learnSwipeCorrections = true
            case .learnOff: preferences.learnSwipeCorrections = false
            case .chooseGod:
                if let choice = swipeResult?.choices.first(where: { $0.lowercased() == "god" }) {
                    chooseSwipeWord(choice)
                }
            case .correctLastSwipe:
                if let choice = swipeResult?.choices.first(where: { $0.lowercased() == "help" }) {
                    chooseSwipeWord(choice)
                }
            case .typeTypo:
                for letter in "teh" { tapCharacter(String(letter)) }
                tapSpace()
            case .undoCorrection: undoCorrection()
            case .typeQuickText:
                for ch in "BrB" { tapCharacter(String(ch)) }
            case .typeSnippet:
                switchPlane(to: .symbols)
                tapCharacter(";")
                switchPlane(to: .letters)
                for ch in "Ab" { tapCharacter(String(ch)) }
            case .quickClean: runQuickEdit(.cleanUp)
            case .chooseFormat(let format): runQuickEdit(format)
            case .chooseStyle(let id):
                // What the menu offered, also when nothing may be sent by now.
                if let style = dictation.rewriteStyles.first(where: { $0.id == id }) { requestRewrite(style) }
            case .pickStyle(let id): wandActions.pickStyle(id)
            case .applyPreview: applyRewrite()
            case .undoMessage: undoMessageEdit()
            case .closeEditor: editor.close()
            case .undoReplacement: undoSnippet()
            case .clearTest:
                clearUndo()
                forgetTap()
                pending = PendingEdits()
                swipeResult = nil
                suggestions = nil
                refreshAfterEdit()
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

    private func topBar(hasEmoji: Bool) -> TopBar {
        var now = TopBar.Conditions()
        now.typing = canUseSwipeResults
        if case .failed = dictation.phase { now.failed = true }
        now.processing = dictation.phase == .processing
        now.blocked = dictation.blocker != nil
        now.editing = editor.busy
        now.editMessage = !editor.feedback.isEmpty
        // Undo belongs to the text it changed, not to another selection.
        now.editUndo = editor.undo != nil && (target?.hasSelection != true || target?.selectedText == editor.undo?.replacement)
        now.replacementUndo = pending.replacement != nil
        now.correction = pending.correction != nil
        now.swipeMissed = swipeResult?.missed == true
        now.swipeChoices = swipeResult?.showsChoices == true
        now.emoji = hasEmoji
        now.hasWork = hasText || suggestions?.words.isEmpty == false
        now.dictationUndo = dictation.lastInsertedUndoInfo != nil
        return TopBar.showing(now)
    }

    @ViewBuilder
    private var topFlowBar: some View {
        if arrangement == .standard {
            statusBar.padding(.horizontal, 6).tint(KeyboardPalette.accent(scheme))
        } else {
            FoldSides(.keys) {
                HStack(spacing: 0) {
                    threeLines
                    Spacer(minLength: 0)
                }
                statusBar.frame(maxWidth: .infinity).tint(KeyboardPalette.accent(scheme))
            }
        }
    }

    /// Everything above the keys on most screens. On the open screen it is only what sits over the
    /// right half, because the three lines and dictation have places of their own.
    @ViewBuilder
    private var statusBar: some View {
        let matches = suggestedEmoji
        switch topBar(hasEmoji: !matches.isEmpty) {
        case .failed:
            if case .failed(let failure) = dictation.phase { failureBar(failure) }
        case .editing:
            HStack {
                ProgressView().controlSize(.small)
                Text(editor.writing.map { "Your writing service is writing \($0.name)…" } ?? "Editing…")
                    .font(.subheadline).lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 4)
                Button("Cancel", action: editor.cancel).frame(minHeight: 44)
            }.padding(.horizontal, 12)
        case .editMessage:
            HStack {
                Text(editor.feedback).font(.caption).lineLimit(2)
                Spacer(minLength: 2)
                Button { editor.dismissFeedback() } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }.accessibilityLabel("Dismiss message")
            }.padding(.horizontal, 12)
        case .editUndo:
            HStack(spacing: 2) {
                keyboardSettings
                Button("Undo", action: undoMessageEdit).frame(minWidth: 52, minHeight: 44)
                Spacer(minLength: 0)
                Button { editor.dismissUndo() } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }.accessibilityLabel("Dismiss edit")
                wandAndDictation
            }.padding(.horizontal, 4)
        case .replacementUndo:
            HStack {
                keyboardSettings
                Text("Text replaced").font(.caption)
                Spacer()
                Button("Undo", action: undoSnippet).frame(minHeight: 44)
                Button { pending.replacement = nil } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }.accessibilityLabel("Dismiss replacement")
            }
        case .correction:
            HStack(spacing: 0) {
                keyboardSettings
                correctionButton
                suggestionChips(limit: 2)
                Spacer(minLength: 0)
                wandAndDictation
            }
        case .swipeMissed:
            HStack(spacing: 0) {
                keyboardSettings
                Text("No match. Swipe again")
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity)
                Button {
                    swipeResult?.missed = false
                } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss swipe hint")
                wandAndDictation
            }
            .padding(.horizontal, 4)
        case .swipeChoices:
            if let result = swipeResult {
            HStack(spacing: 0) {
                keyboardSettings
                if let earlier = result.previousWord, !result.insertion.isEmpty {
                    Button {
                        guard swipeResult?.document.sameInsertionPoint(as: result.document) == true else { return }
                        swipeResult?.switchWord()
                    } label: {
                        if result.reviewingPrevious {
                            HStack(spacing: 3) {
                                Text(earlier).lineLimit(1).truncationMode(.tail)
                                Image(systemName: "chevron.right").font(.caption.bold())
                            }
                            .font(.subheadline.weight(.semibold))
                            .frame(minWidth: 44, maxWidth: 84, minHeight: 44)
                        } else {
                            Image(systemName: "chevron.left")
                                .font(.subheadline.bold()).frame(width: 44, height: 44)
                        }
                    }
                    .accessibilityLabel(result.reviewingPrevious ? "Return to latest word" : "Correct previous word, \(earlier)")
                    .accessibilityHint(result.reviewingPrevious ? "Shows the latest swipe choices" : "Shows alternatives for \(earlier)")
                    suggestionDivider
                }
                if result.choices.isEmpty { suggestionChips(limit: 2) }
                ForEach(result.choices, id: \.self) { word in
                    if word != result.choices.first { suggestionDivider }
                    Button {
                        guard swipeResult?.document.sameInsertionPoint(as: result.document) == true,
                              result.reviewingPrevious == swipeResult?.reviewingPrevious else { return }
                        chooseSwipeWord(word)
                    } label: {
                        Text(word)
                            .font(.callout.weight(.medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(result.reviewingPrevious ? "Replaces the previous word" :
                        (result.insertion.isEmpty ? "Inserts this word" : "Replaces the last swipe word"))
                }
                if let first = matches.first, !result.reviewingPrevious,
                   result.previousWord == nil || result.choices.count < 2 {
                    suggestionDivider
                    emojiChip(first, document: result.document)
                }
                if pending.correction != nil {
                    correctionButton
                } else {
                    Button {
                        swipeResult?.dismissChoices()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.semibold))
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss swipe suggestions")
                }
                wandAndDictation
            }
            .padding(.horizontal, 4)
            }
        case .emoji:
            if let document = emojiDocument {
            HStack(spacing: 0) {
                keyboardSettings
                suggestionChips(limit: 2)
                if suggestions?.words.isEmpty != false { Spacer(minLength: 0) }
                ForEach(matches.prefix(suggestions?.words.isEmpty == false ? 1 : 3)) { entry in
                    if suggestions?.words.isEmpty == false || entry.id != matches.first?.id { suggestionDivider }
                    emojiChip(entry, document: document)
                }
                if suggestions?.words.isEmpty != false { Spacer(minLength: 0) }
                wandAndDictation
            }
            .padding(.horizontal, 4)
            }
        case .blockedTyping:
            HStack(spacing: 0) {
                keyboardSettings
                if suggestions?.words.isEmpty == false { suggestionChips(limit: 3) } else { Spacer(minLength: 0) }
                wand
            }.padding(.horizontal, 4)
        case .blocked:
            HStack(spacing: 8) {
                keyboardSettings
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.caption)
                Text(dictation.blocker?.message ?? "")
                    .font(.caption.weight(.medium))
                    .lineLimit(2)
                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.ultraThinMaterial, in: Capsule())
        case .dictationUndo:
            HStack(spacing: 0) {
                keyboardSettings
                if let notice = dictation.lastInsertedUndoInfo?.styleNotice {
                    // Two messages have a line each, and the second may need two.
                    Text(notice).font(.caption.weight(.medium)).lineLimit(notice.contains("\n") ? 3 : 2).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Spacer(minLength: 0)
                }
                if let undo = dictation.lastInsertedUndoInfo, undo.rawText != undo.insertedText {
                    Button("Use Raw") { replaceLastInserted(with: undo.rawText) }
                        .font(.caption.weight(.medium)).frame(minWidth: 56, minHeight: 44)
                }
                Button { replaceLastInserted(with: "") } label: {
                    Image(systemName: "arrow.uturn.backward").frame(width: 44, height: 44)
                }.accessibilityLabel("Undo dictation")
                wandAndDictation
            }.padding(.horizontal, 4)
        case .processing:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Transcribing & Polishing…")
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                Spacer()
                Button("Cancel") { dictation.cancelKeepingRecording() }
                    .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.ultraThinMaterial, in: Capsule())
        case .suggestions:
            HStack(spacing: 0) {
                keyboardSettings
                if suggestions?.words.isEmpty == false {
                    suggestionChips(limit: 3)
                } else {
                    Spacer(minLength: 0)
                }
                wandAndDictation
            }
            .padding(.horizontal, 4)
        }
    }

    private func failureBar(_ failure: DictationFailure) -> some View {
        HStack(spacing: 4) {
            keyboardSettings
            Image(systemName: failure.symbol).foregroundStyle(.orange).font(.caption).accessibilityHidden(true)
            Text(failure.message).font(.caption.weight(.medium)).lineLimit(2).minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity, alignment: .leading)
            if failure.offersApp {
                KeyboardRecordLink(dictation: dictation)
            } else if failure.retryID != nil {
                Button("Retry") { dictation.retryFailedDictation() }
                    .font(.caption.weight(.semibold)).frame(minWidth: 48, minHeight: 44)
            } else {
                Button { dictation.clearFailure() } label: {
                    Image(systemName: "xmark").font(.caption.weight(.semibold)).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss message")
            }
            if dictation.blocker == nil { dictationButton }
        }
        .padding(.horizontal, 4)
    }

    /// The right end of the bar, always in this order.
    @ViewBuilder
    private var wandAndDictation: some View {
        wand
        if dictation.blocker == nil { dictationButton }
    }

    /// The wand's menu for the text that is there, or for the next dictation.
    @ViewBuilder
    private var wand: some View {
        let choices = WandChoices(changesText: hasText, rewrites: offeredRewrites,
                                  dictationStyles: dictation.blocker == nil ? dictation.styles : [],
                                  dictationID: dictation.defaultStyleID)
        if !choices.isEmpty { WandMenu(choices: choices, actions: wandActions).equatable() }
    }

    private var wandActions: WandMenu.Actions {
        .init(cleanUp: { runQuickEdit(.cleanUp) }, rewrite: requestRewrite, pickStyle: dictation.setDefaultStyle)
    }

    /// Empty when nothing may be sent.
    private var offeredRewrites: [ToneProfile] {
        dictation.canRewrite && !preferences.privateTyping ? dictation.rewriteStyles : []
    }

    /// The waveform above the keys. On the open screen it is a key beside Return instead.
    @ViewBuilder
    private var dictationButton: some View {
        if arrangement == .standard { dictationButton(on: nil) }
    }

    private var fieldContext: FieldContext {
        FieldContext(
            surroundingText: ReferenceContextPolicy.keyboardWindow(
                before: target?.textBeforeCursor,
                after: target?.textAfterCursor
            ),
            isSingleLine: isSingleLineField
        )
    }

    private func dictationButton(on cell: KeyboardGrid.Cell?) -> some View {
        Button {
            letterTouches.flushPendingTaps()
            swipeResult = nil

            if preferences.keyboardHaptics { impactLight.impactOccurred() }
            dictation.startDictation(context: fieldContext)
        } label: {
            let bars = HStack(spacing: 2.5) {
                Capsule().frame(width: 2.5, height: 7)
                Capsule().frame(width: 2.5, height: 13)
                Capsule().frame(width: 2.5, height: 19)
                Capsule().frame(width: 2.5, height: 13)
                Capsule().frame(width: 2.5, height: 7)
            }
            if let cell {
                face(cell, fill: dictationTeal, outlined: scheme == .dark) { bars }
            } else {
                bars
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 34)
                    .background(dictationTeal, in: RoundedRectangle(cornerRadius: 10))
                    .overlay {
                        if scheme == .dark {
                            RoundedRectangle(cornerRadius: 10).strokeBorder(settingsAccent, lineWidth: 1)
                        }
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Dictate")
        .accessibilityHint("Starts recording")
    }

    private var correctionButton: some View {
        Button(action: undoCorrection) {
            Image(systemName: "arrow.uturn.backward.circle.fill")
                .font(.title2)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Undo correction")
        .accessibilityHint("Restores the original text and learning")
    }

    private var dictationTeal: Color { KeyboardPalette.teal }
    private var settingsAccent: Color { KeyboardPalette.accent(scheme) }

    /// On the open screen the three lines stand over the left half instead.
    @ViewBuilder
    private var keyboardSettings: some View {
        if arrangement == .standard { threeLines }
    }

    /// Opens the panel with the formats and the settings.
    private var threeLines: some View {
        Button {
            setSettingsPanel(true)
        } label: {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(Color.primary)
                .frame(width: 44, height: 44)
                .overlay(alignment: .bottomTrailing) {
                    if preferences.privateTyping {
                        Image(systemName: "lock.shield.fill").font(.system(size: 13)).foregroundStyle(settingsAccent).padding(3)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(preferences.privateTyping ? "Format and settings, private typing on" : "Format and settings")
    }

    private var suggestionDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.12))
            .frame(width: 0.75, height: 23)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func suggestionChips(limit: Int) -> some View {
        if let suggestions, !suggestions.words.isEmpty {
            HStack(spacing: 0) {
                ForEach(suggestions.words.prefix(limit), id: \.self) { word in
                    if word != suggestions.words.first { suggestionDivider }
                    Button {
                        acceptSuggestion(word)
                    } label: {
                        Text(word)
                            .font(.system(size: word.contains(" ") ? 14 : 16, weight: .medium))
                            .lineLimit(word.contains(" ") ? 2 : 1)
                            .multilineTextAlignment(.center)
                            .minimumScaleFactor(0.72)
                            .padding(.horizontal, 4)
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

    // MARK: - Message edits

    /// Reads the text when something is chosen, never before.
    private func startEdit() {
        letterTouches.flushPendingTaps()
        backspaceRepeat?.cancel()
        cancelPendingLift()
        forgetTap()
        swipeResult = nil
        dictation.clearFailure()
        if showingSettings { setSettingsPanel(false) }
        guard let target, target.allowsSwipeTyping, let document = currentDocument else {
            editor.begin(nil)
            return
        }
        let selected = target.selectedText, before = target.textBeforeCursor
        // Right after an edit of ours the person's own words are still known, so Undo keeps leading back to them.
        let source = editor.undo.flatMap { .capture(after: $0, document: document, selected: selected, before: before) }
            ?? MessageEdit.capture(document: document, selected: selected, before: before, lastDictation: lastDictation)
        keyClick()
        editor.begin(source)
    }

    /// Over a preview the wand works on the text that is shown there.
    private func prepareSource() -> Bool {
        if !editor.showingPanel { startEdit() }
        return editor.source != nil
    }

    private func sourceIsCurrent() -> Bool {
        guard let input = editor.source, let target, target.allowsSwipeTyping, let doc = currentDocument else { return false }
        return input.matches(doc, selected: target.selectedText, before: target.textBeforeCursor)
    }

    private func runQuickEdit(_ action: QuickTextEdit) {
        guard prepareSource() else { return }
        guard sourceIsCurrent() else { editor.invalidate(); return }
        let terms = preferences.privateTyping ? [] : dictation.protectedWords
        editor.run(action, protected: terms, level: preferences.correctionLevel, mayEnd: (target as? UIInputViewController)?.textDocumentProxy.isForSentences != false,
                   isCurrent: sourceIsCurrent, apply: applyRewrite)
    }

    private func requestRewrite(_ style: ToneProfile) {
        guard !preferences.privateTyping, prepareSource() else { return }
        editor.request(style, using: dictation, isCurrent: sourceIsCurrent)
    }

    private func applyRewrite() {
        guard let input = editor.source, let target, sourceIsCurrent(), !editor.invalid, !editor.busy,
              !input.needsSelection, let output = editor.proposed, !output.isEmpty else {
            editor.invalidate()
            return
        }
        // insertText replaces a live selection in one call. Only validated short
        // suffixes use backspaces, and only after a final live document check.
        prepareForReplacement()
        if input.scope == .selection {
            target.insertText(output)
        } else if replaceSuffix(input.text, with: output) == nil {
            editor.invalidate()
            return
        }
        editor.committed(input, replacement: output)
        refreshAfterEdit()
    }

    private func prepareForReplacement() {
        dismissCorrection()
        dismissDictationUndo()
        forgetTap()
        pending = PendingEdits()
        lastDictation = nil
        swipeResult = nil
    }

    private func undoMessageEdit() {
        guard let target, let undo = editor.undo, let current = currentDocument,
              target.allowsSwipeTyping, undo.canRestore(current, selected: target.selectedText,
                                                         before: target.textBeforeCursor) else {
            editor.restoreFailed()
            return
        }
        if current.hasSelection {
            target.insertText(undo.original)
        } else if replaceSuffix(undo.replacement, with: undo.original) == nil {
            editor.restoreFailed()
            return
        }
        editor.restored()
        refreshAfterEdit()
    }

    private func undoSnippet() {
        defer { pending.replacement = nil }
        guard !preferences.privateTyping, let undo = pending.replacement, target?.allowsSwipeTyping == true,
              let current = currentDocument, undo.receipt.isCurrent(at: current),
              replaceSuffix(undo.replacement, with: undo.original) != nil else { return }
        refreshAfterEdit()
    }

    /// The only way the keyboard replaces text. Nothing is deleted unless exactly that text is
    /// in front of the cursor now. Returns the field as it will read once the host catches up.
    /// Without `old` it only adds text, which is safe while the host is behind.
    private func replaceSuffix(_ old: String, with new: String) -> KeyboardEditReceipt? {
        guard let target, let current = currentDocument, !current.hasSelection,
              old.isEmpty || !lateHost.isBehind(at: current, edits: target.editCount) else { return nil }
        var shown = expectedDocument(at: current), start = target.editCount
        let before = shown.sameInsertionPoint(as: current) ? target.textBeforeCursor ?? "" : shown.before
        guard before.hasSuffix(old) else { return nil }
        func moved(to text: String) {
            let next = KeyboardDocument(id: current.id, revision: target.documentRevision, before: text,
                                        after: current.after, hasSelection: false)
            lateHost.moved(from: shown, to: next, start: start, edits: target.editCount)
            shown = next
            start = target.editCount
        }
        for count in 0..<old.count {
            target.deleteBackward()
            // Follow each letter of a word, not of a long dictation that is taken back.
            if old.count <= 64 || count == old.count - 1 { moved(to: String(before.dropLast(count + 1))) }
        }
        if !new.isEmpty {
            target.insertText(new)
            moved(to: before.dropLast(old.count) + new)
        }
        return KeyboardEditReceipt(shown)
    }

    // MARK: - Keyboard Rows

    private var keyboardRows: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let inset = arrangement != .standard || preferences.keyboardAlignment == 0 || width < 342 ? 0 : min(width - 300, max(42, width * 0.16))
            HStack(spacing: 0) {
                if inset > 0 && preferences.keyboardAlignment > 0 { sideControl.frame(width: inset) }
                keyGrid.frame(width: width - inset)
                if inset > 0 && preferences.keyboardAlignment < 0 { sideControl.frame(width: inset) }
            }
        }
    }

    private var sideControl: some View {
        KeyboardSideControl(mode: preferences.keyboardAlignment < 0 ? .left : .right) { mode in
            cancelPendingLift()
            preferences.keyboardAlignment = mode == .left ? -1 : (mode == .right ? 1 : 0)
        }
    }

    private var keyGrid: some View {
        let layout = KeyboardLayout.layout(
            for: plane,
            hasGlobeKey: target?.needsGlobeKey ?? true,
            returnLabel: target?.returnKeyLabel ?? "return",
            arrangement: arrangement
        )
        return GeometryReader { geo in
            let grid = KeyboardGrid(layout: layout, size: geo.size, arrangement: arrangement)
            ZStack(alignment: .topLeading) {
                ForEach(grid.rows.indices, id: \.self) { i in
                    ForEach(grid.rows[i].indices, id: \.self) { j in
                        let cell = grid.rows[i][j]
                        keyView(cell)
                            .position(x: cell.hit.midX, y: cell.hit.midY)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            #if DEBUG
            .onChange(of: geo.size, initial: true) { _, size in dictation.testGridSize = size }
            #endif
            .overlay {
                if plane == .letters && (preferences.swipeTypingEnabled || personalizingTaps) {
                    let landscape = sizeClass == .compact || geo.size.width > 600
                    let geometry = SwipeGeometry(grid, landscape: landscape,
                                                 profile: calibrating ? calibration : nil)
                    SwipeTouchSurface(grid: grid, canTrack: {
                        canUseSwipeResults && target?.canInsert == true && target?.documentID != nil
                            && target?.allowsSwipeTyping == true && target?.hasSelection == false
                    }, onStart: {
                        let spaced = typeHeldSpace()
                        cancelPendingLift()
                        return spaced ?? swipeStartDocument
                    }, swiping: preferences.swipeTypingEnabled, calibration: personalizingTaps ? adaptation.taps : nil,
                    typingLayout: arrangement == .split ? .split : (landscape ? .landscape : .portrait),
                    link: letterTouches,
                    onTap: { letter, evidence, source in
                        // A key held across a change of field must not type into the new one.
                        guard target?.documentID == source.id else { return }
                        tapCharacter(shift.state == .off ? letter : letter.uppercased(), evidence: evidence)
                    }, onSwipe: { points, document in
                        finishSwipe(points, grid: geometry, document: document)
                    })
                    .accessibilityHidden(true)
                }
            }
        }
    }

    private struct KeyStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.opacity(configuration.isPressed ? 0.53 : 1)
        }
    }

    /// Each space key follows its own thumb, so both can be down at once on a split keyboard.
    private struct SpaceKey<Face: View>: View {
        let slide: (DragGesture.Value) -> Void
        let lift: () -> Void
        /// The press is over, also when the system took the touch away or the key left the screen.
        let release: () -> Void
        @ViewBuilder let face: (Bool) -> Face
        @GestureState private var held = false

        var body: some View {
            face(held)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .updating($held) { _, held, _ in held = true }
                        .onChanged(slide)
                        .onEnded { _ in lift() }
                )
                .onChange(of: held) { _, held in if !held { release() } }
                .onDisappear(perform: release)
        }
    }

    /// Letters type when they lift, so a key outside the letters has to type any letter that
    /// is still held at the moment this key goes down. Otherwise "word " arrives as "wor d".
    private var typeHeldLettersFirst: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($isControlHeld) { _, held, _ in held = true }
            .onChanged { _ in
                guard !controlPressed else { return }
                controlPressed = true
                letterTouches.flushPendingTaps()
            }
            .onEnded { _ in controlPressed = false }
    }

    /// The visible key is inset inside a continuous tap area. The two centers can
    /// differ near the screen edges and beside Shift and Delete.
    private func face<Label: View>(_ cell: KeyboardGrid.Cell, pressed: Bool = false,
                                   fill action: Color? = nil, outlined: Bool = false,
                                   @ViewBuilder label: () -> Label) -> some View {
        let fill = action ?? KeyboardPalette.key(scheme)
        let radius = min(10, cell.face.height * 0.215)
        return label()
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .frame(width: cell.face.width, height: cell.face.height)
            .foregroundStyle(action != nil ? Color.white : Color.primary)
            .background(fill.opacity(pressed ? 0.5 : 1), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                if outlined {
                    RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(settingsAccent, lineWidth: 1)
                }
            }
            .position(x: cell.face.midX - cell.hit.minX, y: cell.face.midY - cell.hit.minY)
            .frame(width: cell.hit.width, height: cell.hit.height)
            .contentShape(Rectangle())
    }

    @ViewBuilder
    private func keyView(_ cell: KeyboardGrid.Cell) -> some View {
        switch cell.key {
        case .character(let ch):
            let display = (plane == .letters && shift.state != .off) ? ch.uppercased() : ch
            Button {
                tapCharacter(display)
            } label: {
                face(cell) {
                    Text(display)
                        .font(.system(size: plane == .letters && shift.state == .off ? 24 : 22,
                                      weight: plane == .letters && shift.state == .off ? .medium : .semibold))
                }
            }
            .buttonStyle(KeyStyle())

        case .shift:
            Button {
                tapShift()
            } label: {
                face(cell) {
                    Image(systemName: shift.state == .locked ? "capslock.fill" : (shift.state == .oneShot ? "shift.fill" : "shift"))
                        .font(.system(size: 19, weight: .semibold))
                }
            }
            .buttonStyle(KeyStyle())
            .simultaneousGesture(typeHeldLettersFirst)
            .accessibilityLabel("Shift")
            .accessibilityValue(shift.state == .locked ? "Caps Lock" : (shift.state == .oneShot ? "On" : "Off"))

        case .backspace:
            face(cell, pressed: isBackspaceHeld) {
                Image(systemName: "delete.left")
                    .font(.system(size: 19, weight: .semibold))
            }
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
                keyClick()
                switchPlane(to: nextPlane)
            } label: {
                face(cell) {
                    Text(label)
                        .font(.system(size: label == "#+=" ? 15 : 17, weight: .semibold))
                }
            }
            .buttonStyle(KeyStyle())
            .simultaneousGesture(typeHeldLettersFirst)

        case .emoji:
            Button { setEmojiPanel(true) } label: {
                face(cell) {
                    Image(systemName: "face.smiling")
                        .font(.system(size: 21, weight: .semibold))
                }
            }
            .buttonStyle(KeyStyle())
            .disabled(!canUseSwipeResults)
            .accessibilityLabel("Emoji")

        case .globe:
            face(cell) {
                KeyboardGlobe(controller: target as? UIInputViewController,
                              fallback: { target?.advanceToNextInputMode() })
            }

        case .space:
            let bar: SpacePresses.Bar = cell.isRepeat ? .second : .first
            SpaceKey(slide: { slideSpace(bar, $0) }, lift: {
                if spacePresses.lift(bar) { tapSpace() }
                endSpacePress(bar)
            }, release: { endSpacePress(bar) }) { held in
                face(cell, pressed: held) {
                    Text(spacePresses.movesCursor(bar) ? "◀  cursor  ▶" : "")
                        .font(.system(size: 14, weight: .medium))
                }
            }
                .accessibilityLabel("Space")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { tapSpace() }

        case .dictation:
            let unavailable = dictation.blocker != nil || !canUseSwipeResults || editor.busy
            dictationButton(on: cell)
                .opacity(unavailable ? 0.4 : 1)
                .disabled(unavailable)

        case .return(let label):
            let isAction = label != "return"
            Button {
                tapReturn()
            } label: {
                face(cell, fill: isAction ? Color.accentColor : nil) {
                    if isAction {
                        Text(label.capitalized).font(.system(size: 16, weight: .semibold))
                    } else {
                        Image(systemName: "return").font(.system(size: 20, weight: .semibold))
                    }
                }
            }
            .buttonStyle(KeyStyle())
            .simultaneousGesture(typeHeldLettersFirst)
            .accessibilityLabel(Text(label.capitalized))
        }
    }

    // MARK: - Typing Actions

    /// A new field starts on letters, with Shift following its text.
    private func resetKeys() {
        plane = .letters
        shift = ShiftKey()
        refreshed = nil
    }

    private func switchPlane(to nextPlane: KeyboardPlane) {
        letterTouches.flushPendingTaps()
        backspaceRepeat?.cancel()
        cancelPendingLift()
        swipeResult?.dismissChoices()
        plane = nextPlane
        if nextPlane == .letters, swipeResult == nil { refreshAfterEdit() }
    }

    private func setSettingsPanel(_ visible: Bool) {
        letterTouches.flushPendingTaps()
        dictation.appLaunch.reset()
        forgetTap()
        pending.clearSpacing()
        pending.snippet = nil
        cancelPendingLift()
        settingsPage = nil
        dismissCorrection()
        dictation.refreshSwipeWords(enabled: preferences.swipeTypingEnabled)
        if visible { dictation.refreshDictionary() }
        stopBackspaceRepeat()
        showingSettings = visible
        if !visible { resumeTyping() }
    }

    // Visiting a panel is not an edit. Retain spacing and corrections only
    // while the previously inserted word is still at the same cursor.
    private func resumeTyping() {
        if let result = swipeResult, let currentDocument, result.document.sameInsertionPoint(as: currentDocument),
           target?.allowsSwipeTyping == true {
            followText(currentDocument)
            offerNextWord(after: result)
        } else {
            swipeResult = nil
            refreshAfterEdit()
        }
    }

    private func setEmojiPanel(_ visible: Bool) {
        letterTouches.flushPendingTaps()
        cancelPendingLift()
        forgetTap()
        pending.clearSpacing()
        guard !visible || canUseSwipeResults else { return }
        stopBackspaceRepeat()
        SpacePresses.Bar.allCases.forEach(endSpacePress)
        suggestions = nil
        clearUndo()
        plane = .letters
        showingEmoji = visible
        if !visible { resumeTyping() }
    }

    private func insertEmoji(_ glyph: String) -> Bool {
        guard showingEmoji, canUseSwipeResults, let target, target.canInsert else { return false }
        keyClick()
        swipeResult = nil

        target.insertText(glyph)
        shift.consumedByCharacter()
        return true
    }

    private func keyClick() {
        target?.playClick()
        if preferences.keyboardHaptics { impactLight.impactOccurred(intensity: 0.45) }
    }

    private func prepareTyping() {
        Task.detached(priority: .userInitiated) {
            TypingLexicon.prepare()
            SwipeContext.prepare()
            JoinedWords.prepare()
            PhrasePredictions.prepare()
            _ = SwipeDecoder.english
        }
    }

    private var canPersonalizeTyping: Bool {
        !preferences.privateTyping && target?.allowsSpellingCorrections == true && target?.allowsSwipeTyping == true
    }

    private var personalizingTaps: Bool { preferences.personalizeTaps && canPersonalizeTyping }

    private var learningWords: Bool {
        preferences.learnFrequentWords && canPersonalizeTyping && target?.allowsWordLearning == true
    }

    private var learnsFromUndo: Bool { canPersonalizeTyping && preferences.learnFromUndo }

    /// Rejections in this session always count. Saved ones follow the setting.
    private var rejectedCorrections: CorrectionPreferences {
        learnsFromUndo ? adaptation.corrections : adaptation.corrections.sessionOnly
    }

    private func protection(for word: String) -> Set<String> {
        guard !preferences.privateTyping else { return [] }
        if learningWords && adaptation.vocabulary.contains(word) {
            return dictation.protectedWords.union([TypingLexicon.normalized(word)])
        }
        return dictation.protectedWords
    }

    private func forgetTap() {
        pending.punctuation = nil
        pending.listMarker = nil
        typedToken = nil
        typedContext = nil
        spelling.reset()
    }

    private func reconcileEdits(at live: KeyboardDocument?) {
        let current = live.map { expectedDocument(at: $0) }
        if let typedContext, current.map({ typedContext.document.sameInsertionPoint(as: $0) }) != true {
            self.typedContext = nil
        }
        pending.reconcile(at: current)
        if pending.dictation == nil { dismissDictationUndo() }
        if pending.correction == nil { dismissCorrection() }
        guard let current, target?.allowsSwipeTyping == true else {
            dismissCorrection()
            forgetTap()
            return
        }
        if typedToken?.document.sameInsertionPoint(as: current) == false { forgetTap() }
    }

    private func dismissCorrection() {
        correctionTimeout?.cancel()
        correctionTimeout = nil
        pending.correction = nil
    }

    private func offerUndo(_ undo: CorrectionUndo) {
        guard preferences.correctionUndoEnabled else { return }
        dismissCorrection()
        pending.correction = undo
        correctionTimeout = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(6)) } catch { return }
            guard !Task.isCancelled else { return }
            dismissCorrection()
        }
    }

    private func undoCorrection() {
        if !reverseCorrection(backspace: false) { dismissCorrection() }
    }

    private func reverseCorrection(backspace: Bool) -> Bool {
        guard let undo = pending.correction, !backspace || undo.backspaceRestore != nil,
              let target, target.allowsSwipeTyping,
              let current = currentDocument,
              undo.isValid(at: current, beforeCursor: target.textBeforeCursor) else { return false }
        dismissCorrection()
        cancelPendingLift()
        let original = backspace ? (undo.backspaceRestore ?? undo.restore) : undo.restore
        guard replaceSuffix(undo.remove, with: original) != nil else { return false }
        keyClick()
        forgetTap()
        pending.clearSpacing()
        if let pair = undo.automaticPair { adaptation.reject(pair, remember: learnsFromUndo) }
        if let snapshot = undo.learning {
            swipeLearning = snapshot
            swipeLearning.saveLocal()
        }
        if let snapshot = undo.calibration {
            calibration = snapshot
            calibration.saveLocal()
        }
        if var previous = undo.previous {
            previous.lockChoices()
            if previous.reviewingPrevious { previous.switchWord() }
            previous.didInsert(revision: target.documentRevision)
            swipeResult = previous
            followText(previous.document)
            offerNextWord(after: previous)
        } else {
            swipeResult = nil
            refreshAfterEdit()
        }
        return true
    }

    /// Only correct a complete word tapped here, in the same field, immediately
    /// before this boundary. A swipe, paste or Undo cannot trigger a second fix.
    /// `inserting` replaces the boundary when the caller adds its own.
    private func correctTappedWord(boundary: String, inserting: String? = nil,
                                   deferSplit: ((String) -> Void)? = nil) -> KeyboardEditReceipt? {
        defer {
            typedToken = nil
            typedContext = nil
            pending.listMarker = nil
            spelling.reset()
        }
        guard let token = typedToken, let target, target.canInsert, target.allowsSpellingCorrections,
              target.allowsSwipeTyping, let current = currentDocument, let before = target.textBeforeCursor,
              token.matches(current, beforeCursor: before),
              let word = TypingBehavior.suggestionWord(before: before, after: current.after),
              token.literal == word,
              let choice = correction(of: token, before: before, at: current, boundary: boundary, deferSplit: deferSplit)
        else { return nil }
        let edit = choice.edit
        let ending = inserting ?? boundary
        let replacement = edit.replacement + ending
        guard let receipt = replaceSuffix(edit.typed, with: replacement) else { return nil }
        correctionRetype = CorrectionRetype(edit, before: before, in: current.id)
        offerUndo(CorrectionUndo(receipt: receipt, remove: replacement,
                                 restore: edit.typed + ending, automaticPair: choice.pair,
                                 backspaceRestore: edit.typed))
        pending.space = ending == " " ? (ProcessInfo.processInfo.systemUptime, receipt) : nil
        if boundary != " " && preferences.smartPunctuation { pending.punctuation = receipt }
        if boundary == " " { plane = .letters }
        shift.consumedByCharacter()
        refreshAfterEdit()
        return receipt
    }

    /// What to change about a finished word. A word that stays teaches the keyboard instead.
    private func correction(of token: TypedToken, before: String, at current: KeyboardDocument, boundary: String,
                            deferSplit: ((String) -> Void)? = nil) -> TypedCorrection? {
        let word = token.literal
        let protected = protection(for: word)
        let ranking = preferences.automaticCorrection ? spelling.ranking(
            for: word, before: before, document: current, automaticInitial: token.automaticInitial,
            evidence: personalizingTaps ? token.evidence : [], privateTyping: preferences.privateTyping,
            protected: protected, level: preferences.correctionLevel
        ) : nil
        var choice = preferences.automaticCorrection ? TypedCorrection(
            token: token, before: before, after: current.after, boundary: boundary,
            sentence: preferences.sentenceCorrections, protected: protected,
            preferences: rejectedCorrections,
            level: preferences.correctionLevel, ranking: ranking
        ) : nil
        if let next = choice, correctionRetype?.isRejection(of: next.edit, before: before, in: current.id) == true {
            adaptation.reject(next.pair, remember: learnsFromUndo)
            choice = nil
        }
        guard let choice else {
            if let ranking, !ranking.confident, ranking.words.count == 1,
               let phrase = ranking.words.first, phrase.contains(" "),
               phrase.replacingOccurrences(of: " ", with: "") == word,
               preferences.sentenceCorrections, preferences.correctionLevel != .conservative,
               current.after.isEmpty {
                deferSplit?(phrase)
            }
            if learningWords && LearnedVocabulary.shouldObserve(word, automaticInitial: token.automaticInitial, ranking: ranking) &&
                [" ", ".", "!", "?", ",", "\n"].contains(boundary) && current.after.isEmpty &&
                !LiteralContext.protects(before: before) {
                let phrase = (token.preceding + [token.literal]).reversed().prefix {
                    !dictation.protectedWords.contains(TypingLexicon.normalized($0))
                }
                adaptation.observe(Array(phrase.reversed()))
            }
            if personalizingTaps, !token.evidence.isEmpty, TypingLexicon.frequency(word) != nil {
                adaptation.observeTaps(token.evidence)
            }
            return nil
        }
        return choice
    }

    /// The app does not show this word yet, so nothing can be replaced safely. Correct it when it does.
    private func holdLateWord(boundary: String) {
        guard let token = typedToken, let target, target.allowsSpellingCorrections, target.allowsSwipeTyping,
              let live = currentDocument, !token.document.sameInsertionPoint(as: live),
              token.document.sameInsertionPoint(as: expectedDocument(at: live)),
              lateHost.isLatest(token.document, edits: target.editCount) else { return }
        var late = pending.late ?? LateWords(at: token.document)
        late.finish(token, boundary: boundary)
        pending.late = late
    }

    /// The app now shows exactly what was typed, so the words it was late with can be corrected.
    private func correctLateWords() {
        guard let target, let waiting = pending.late else { return }
        guard lateHost.isLatest(waiting.document, edits: target.editCount) else { pending.late = nil; return }
        guard target.canInsert, target.allowsSpellingCorrections, target.allowsSwipeTyping,
              let current = currentDocument, pending.late?.isSettled(at: current) == true, let late = pending.late,
              // A swipe goes where it began, so the text may not change under the finger. The word waits for it.
              !letterTouches.isWaiting,
              let before = target.textBeforeCursor else { return }
        pending.late = nil
        var choices: [(choice: TypedCorrection, before: String)] = []
        let edit = late.edit(before: before) { token, text, boundary in
            guard preferences.privateTyping || dictation.quickText(in: text + boundary) == nil else { return nil }
            let place = KeyboardDocument(id: current.id, revision: current.revision, before: text,
                                         after: current.after, hasSelection: false)
            if TypingBehavior.suggestionWord(before: text, after: current.after) == token.literal,
               let choice = correction(of: token, before: text, at: place, boundary: boundary) {
                choices.append((choice, text))
                return String(text.dropLast(choice.edit.typed.count)) + choice.edit.replacement
            }
            guard preferences.autoCapitalize, target.autocapitalization != .none,
                  let word = TypingBehavior.lowercaseI(before: text, boundary: boundary) else { return nil }
            return String(text.dropLast(word.count)) + "I" + String(word.dropFirst())
        }
        spelling.reset()
        guard let edit, let receipt = replaceSuffix(edit.old, with: edit.new) else { return }
        // The word being typed now goes on after the corrected text.
        if let token = typedToken, token.document.sameInsertionPoint(as: current) {
            typedToken = token.moved(to: receipt.document)
        }
        typedContext = nil
        if let space = pending.space { pending.space = (space.at, receipt) }
        if pending.punctuation != nil { pending.punctuation = receipt }
        if !choices.isEmpty {
            let only = choices.count == 1 ? choices[0] : nil
            correctionRetype = only.map { CorrectionRetype($0.choice.edit, before: $0.before, in: current.id) }
            // Backspace brings the original back only while nothing but its ending was typed after it.
            let word = edit.old.dropLast()
            let justFinished = edit.old.last?.isLetter == false && !word.contains(where: \.isWhitespace)
            offerUndo(CorrectionUndo(receipt: receipt, remove: edit.new, restore: edit.old,
                                     automaticPair: only?.choice.pair,
                                     backspaceRestore: justFinished ? String(word) : nil))
        }
        refreshAfterEdit()
    }

    private func tapCharacter(_ ch: String, evidence: TapCalibration.Evidence? = nil) {
        clearUndo()
        keyClick()
        let punctuation = ".!?,;:".contains(ch)
        if punctuation && expandQuickText(boundary: ch) { return }
        if let shown = currentDocument { lateHost.saw(shown) }
        correctLateWords()
        if punctuation { holdLateWord(boundary: ch) }
        if punctuation && correctTappedWord(boundary: ch) != nil { return }
        let live = currentDocument
        let before = live.map { expectedDocument(at: $0) }
        let adjustment = punctuationEdit(for: ch, in: live)
        let removeSuggestionSpace = pending.takeSuggestedSpace(at: live) && (punctuation || ch == "'")
        let removesSpace = removeSuggestionSpace || adjustment?.deleteBackward == 1
        let start = target?.editCount ?? 0
        if removesSpace { target?.deleteBackward() }
        acceptPending()
        let word = swipeResult?.expectsSpace == true ? swipeResult?.document : pending.emoji?.document
        let followsWord = before.map { word?.sameInsertionPoint(as: $0) == true } == true
        pending.clearSpacing()
        swipeResult = nil
        let separate = followsWord && (ch.first?.isLetter == true || ch.first?.isNumber == true)
        let capitalized = punctuation ? capitalizeStandaloneI(boundary: ch) : nil
        let output = adjustment?.insert ?? (separate ? " " + ch : ch)
        let leadingSpace = output.hasPrefix(" ")
        let literal = leadingSpace ? String(output.dropFirst()) : output
        // Ordinary letters never read the snippet setting or request extra host context.
        let priorSnippet = pending.snippet
        let trackSnippet = !preferences.privateTyping && !leadingSpace && (ch == ";" || priorSnippet != nil)
        let insertionDocument = trackSnippet ? currentDocument : nil
        let prior = typedToken
        let trackWord = ((preferences.automaticCorrection || personalizingTaps || learningWords) && target?.allowsSwipeTyping == true && target?.allowsSpellingCorrections == true)
            || (!preferences.privateTyping && target?.allowsQuickText == true)
        let wordDocument = trackWord ? before.map {
            leadingSpace ? $0.afterInserting(" ", revision: $0.revision) : $0
        } : nil
        let insertionStart = target?.editCount ?? 0
        target?.insertText(output)
        if let before, let target {
            // Work out the new text here. The host may not show it for another run loop.
            var text = capitalized?.document.before ?? before.before
            if removesSpace && capitalized == nil { text.removeLast() }
            let receipt = KeyboardEditReceipt(KeyboardDocument(
                id: before.id, revision: target.documentRevision, before: text + output,
                after: before.after, hasSelection: false))
            lateHost.moved(from: capitalized?.document ?? before, to: receipt.document,
                           start: capitalized == nil ? start : insertionStart, edits: target.editCount)
            if removesSpace { pending.late = nil }
            pending.late?.typed(output, from: before, to: receipt.document)
            if punctuation, preferences.smartPunctuation { pending.punctuation = receipt }
        }
        if let wordDocument, let target {
            typedToken = TypedToken.recording(literal, before: wordDocument, revision: target.documentRevision,
                                              previous: prior, context: typedContext,
                                              evidence: personalizingTaps ? evidence : nil,
                                              automaticShift: shift.isAutomatic && shift.state == .oneShot)
        } else {
            typedToken = nil
        }
        typedContext = nil
        if let insertionDocument, !insertionDocument.hasSelection, let target, target.allowsSwipeTyping {
            let startsAtBoundary = insertionDocument.before.isEmpty || insertionDocument.before.last?.isWhitespace == true
            let isTriggerCharacter = ch.unicodeScalars.allSatisfy {
                CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-"
            }
            let receipt = KeyboardEditReceipt(insertionDocument.afterInserting(ch, revision: target.documentRevision))
            if ch == ";", startsAtBoundary, dictation.typedSnippetsEnabled {
                pending.snippet = (";", receipt)
            } else if isTriggerCharacter, let priorSnippet,
                      priorSnippet.receipt.isCurrent(at: insertionDocument),
                      priorSnippet.literal.count < 80 {
                pending.snippet = (priorSnippet.literal + ch, receipt)
            } else {
                pending.snippet = nil
            }
        } else {
            pending.snippet = nil
        }
        shift.consumedByCharacter()
        refreshAfterEdit()
    }

    /// Only adjust a separator we inserted. Never trim pasted or selected text.
    private func punctuationEdit(for key: String, in document: KeyboardDocument?) -> SmartPunctuation.Edit? {
        guard preferences.smartPunctuation, let document, !document.hasSelection, let target,
              target.allowsSwipeTyping, target.allowsSpellingCorrections,
              pending.space?.receipt.isCurrent(at: document) == true
                || pending.punctuation?.isCurrent(at: document) == true,
              let before = target.textBeforeCursor else { return nil }
        return SmartPunctuation.edit(before: before, after: document.after, inserting: key,
            capitalize: preferences.autoCapitalize && target.autocapitalization == .sentences)
    }

    private func tapReturn() {
        guard let target else { return }
        let marker = pending.listMarker
        var corrected = false
        // Return can send the message, so nothing before it may still change.
        pending.late = nil
        acceptPending()
        clearUndo()
        keyClick()
        if target.returnKeyLabel == "return" {
            corrected = correctTappedWord(boundary: "\n", inserting: "") != nil
            capitalizeStandaloneI(boundary: "\n")
        }
        forgetTap()
        pending.clearSpacing()
        pending.snippet = nil
        swipeResult = nil
        defer { refreshAfterEdit() }
        guard preferences.continueLists, target.returnKeyLabel == "return", target.allowsSwipeTyping,
              target.allowsSpellingCorrections, let doc = currentDocument, !doc.hasSelection,
              doc.after.isEmpty || doc.after.first?.isNewline == true,
              let before = target.textBeforeCursor else { insertReturn(afterCorrection: corrected); return }
        let line = String(before.reversed().prefix { !$0.isNewline }.reversed())
        if marker?.isCurrent(at: doc) == true, SmartFormatting.emptyListMarker(line) {
            if replaceSuffix(line, with: "") == nil { insertReturn(afterCorrection: corrected) }
            return
        }
        guard let next = SmartFormatting.nextListPrefix(for: line) else {
            insertReturn(afterCorrection: corrected)
            return
        }
        let insertion = "\n" + next
        insertReturn(insertion)
        let receipt = KeyboardEditReceipt(doc.afterInserting(insertion, revision: target.documentRevision))
        pending.listMarker = receipt
        offerUndo(CorrectionUndo(receipt: receipt, remove: next, restore: "", backspaceRestore: ""))
        plane = .letters
    }

    /// Apps submit, move on or dismiss only when Return arrives by itself. The field can be empty, unchanged or
    /// another one after it, so nothing typed before it says what to expect.
    private func insertReturn(_ text: String = "\n", afterCorrection corrected: Bool = false) {
        guard let target else { return }
        target.insertText(text)
        lateHost = LateHost()
        if corrected {
            pending.correction = pending.correction?.followed(by: "\n", revision: target.documentRevision)
        }
    }

    /// Types text and keeps following the field. Returns the field as it will read once the app catches up.
    private func insertFollowed(_ text: String) -> KeyboardDocument? {
        guard let target else { return nil }
        let before = currentDocument.map { expectedDocument(at: $0) }, start = target.editCount
        target.insertText(text)
        guard let before else { return nil }
        let after = before.afterInserting(text, revision: target.documentRevision)
        lateHost.moved(from: before, to: after, start: start, edits: target.editCount)
        pending.late?.typed(text, from: before, to: after)
        return after
    }

    private func tapShift() {
        keyClick()
        shift.tap(at: currentDocument)
    }

    @discardableResult
    private func capitalizeStandaloneI(boundary: String) -> KeyboardEditReceipt? {
        guard preferences.autoCapitalize, let target, !target.hasSelection, target.autocapitalization != .none,
              let word = TypingBehavior.lowercaseI(before: target.textBeforeCursor, boundary: boundary) else { return nil }
        return replaceSuffix(word, with: "I" + word.dropFirst())
    }

    /// A swipe ends the tapped word before it, the same way a space does.
    private func finishTappedWord(before document: KeyboardDocument) -> KeyboardDocument {
        guard swipeResult?.expectsSpace != true, document.before.last?.isWhitespace == false else { return document }
        // The host may not show the change yet, so use the text the edit left.
        if let receipt = correctTappedWord(boundary: " ", inserting: "") { return receipt.document }
        return capitalizeStandaloneI(boundary: " ")?.document ?? document
    }

    private func tapSpace() {
        guard let target else { return }
        pending.punctuation = nil
        clearUndo()
        keyClick()
        let now = ProcessInfo.processInfo.systemUptime
        if pending.absorbSpace(at: currentDocument) {
            // The suggestion already typed this space. Another press can still end the sentence.
            pending.space = currentDocument.map { (now, KeyboardEditReceipt($0)) }
            return
        }
        if expandQuickText(boundary: " ") { return }
        if expandTypedSnippet() { return }
        if let shown = currentDocument { lateHost.saw(shown) }
        correctLateWords()
        holdLateWord(boundary: " ")
        let literal = ((preferences.automaticCorrection && preferences.sentenceCorrections) || learningWords) && target.allowsSpellingCorrections
            && target.allowsSwipeTyping ? typedToken : nil
        var proposedSplit: String?
        if correctTappedWord(boundary: " ", deferSplit: { proposedSplit = $0 }) != nil { return }
        acceptPending()
        swipeResult = nil
        pending.emoji = nil
        capitalizeStandaloneI(boundary: " ")
        let document = currentDocument
        if preferences.doubleSpacePeriod, target.autocapitalization == .sentences,
           let space = pending.space, let document, space.receipt.isCurrent(at: document),
           TypingBehavior.completesSentence(before: document.before, secondsSincePreviousSpace: now - space.at),
           replaceSuffix(" ", with: ". ") != nil {
            pending.space = nil
        } else {
            let before = document.map { expectedDocument(at: $0) }
            let inserted = insertFollowed(" ")
            if let literal, let before {
                typedContext = TypedContext(token: literal, at: before, before: before.before,
                                            revision: target.documentRevision, proposedSplit: proposedSplit)
            }
            pending.space = inserted.map { (now, KeyboardEditReceipt($0)) }
        }
        if plane != .letters { plane = .letters }
        refreshAfterEdit()
    }

    private func expandQuickText(boundary: String) -> Bool {
        guard !preferences.privateTyping, let target, target.allowsQuickText, !target.hasSelection,
              let token = typedToken, let document = currentDocument,
              let before = target.textBeforeCursor, token.matches(document, beforeCursor: before),
              let match = dictation.quickText(in: before + boundary) else { return false }
        let combined = (before + boundary) as NSString
        guard NSMaxRange(match.range) == combined.length else { return false }
        let original = combined.substring(with: match.range)
        guard original == token.literal + boundary else { return false }
        guard let receipt = replaceSuffix(token.literal, with: match.replacement) else { return false }
        forgetTap()
        pending.snippet = nil
        pending.clearSpacing()
        swipeResult = nil
        pending.replacement = .init(original: original, replacement: match.replacement, receipt: receipt)
        refreshAfterEdit()
        return true
    }

    private func expandTypedSnippet() -> Bool {
        defer { pending.snippet = nil }
        guard !preferences.privateTyping, let target, target.allowsSwipeTyping, !target.hasSelection,
              let document = currentDocument, let before = target.textBeforeCursor,
              let snippet = pending.snippet, snippet.receipt.isCurrent(at: document),
              before.hasSuffix(snippet.literal),
              let match = dictation.typedSnippet(in: before + " ") else { return false }
        let combined = (before + " ") as NSString
        guard NSMaxRange(match.range) == combined.length else { return false }
        let original = combined.substring(with: match.range)
        let typed = String(original.dropLast())
        guard typed == snippet.literal, !typed.isEmpty,
              let receipt = replaceSuffix(typed, with: match.replacement) else { return false }
        forgetTap()
        pending.clearSpacing()
        swipeResult = nil
        pending.replacement = .init(original: original, replacement: match.replacement, receipt: receipt)
        refreshAfterEdit()
        return true
    }

    private func slideSpace(_ bar: SpacePresses.Bar, _ value: DragGesture.Value) {
        if !spacePresses.isPressed(bar) {
            letterTouches.flushPendingTaps()
            if spacePresses.begin(bar, at: value.time) { tapSpace() }
        }
        let wasMoving = isTrackpadActive
        let characters = spacePresses.slide(bar, to: value.translation.width, at: value.time)
        if isTrackpadActive && !wasMoving {
            swipeResult = nil
            suggestions = nil
            clearUndo()
            forgetTap()
            pending.clearSpacing()
            if preferences.keyboardHaptics { selectionFeedback.prepare() }
        }
        guard characters != 0 else { return }
        target?.moveCursor(by: characters)
        if preferences.keyboardHaptics { selectionFeedback.selectionChanged() }
    }

    /// The next letter landed before the thumb left the space bar. Type the space first.
    /// Returns the text with that space when the host does not show it yet.
    @discardableResult
    private func typeHeldSpace() -> KeyboardDocument? {
        guard spacePresses.takeHeld() else { return nil }
        tapSpace()
        guard let space = pending.space?.receipt, let live = currentDocument, !space.isCurrent(at: live) else { return nil }
        return space.document
    }

    private func endSpacePress(_ bar: SpacePresses.Bar) {
        guard spacePresses.isPressed(bar) else { return }
        // Host refreshes wait while the cursor moves. Read the new position once it stops.
        if spacePresses.end(bar) { refreshAfterEdit() }
    }

    private func startBackspaceRepeat() {
        guard backspaceRepeat == nil else { return }
        letterTouches.flushPendingTaps()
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

    /// Other keys only cancel the task. Clearing it while Delete is still down would let the
    /// next small finger movement start deleting again.
    private func stopBackspaceRepeat() {
        backspaceRepeat?.cancel()
        backspaceRepeat = nil
    }

    private func performSingleBackspace() {
        if reverseCorrection(backspace: true) { return }
        let token = typedToken
        let live = currentDocument, text = target?.textBeforeCursor ?? ""
        let prior = live.map { expectedDocument(at: $0) }
        pending.snippet = nil
        forgetTap()
        pending.clearSpacing()
        let previousSwipe = swipeResult
        swipeResult = nil
        clearUndo()
        keyClick()
        if preferences.deleteSwipeWord, let previousSwipe, !previousSwipe.insertion.isEmpty,
           let currentDocument, previousSwipe.document.sameInsertionPoint(as: currentDocument),
           replaceSuffix(previousSwipe.insertion, with: "") != nil {
            // The whole swiped word is gone.
        } else {
            let start = target?.editCount ?? 0
            target?.deleteBackward()
            if let prior, let live, let target, !text.isEmpty, prior.sameInsertionPoint(as: live) {
                let shorter = KeyboardDocument(id: prior.id, revision: target.documentRevision,
                                               before: String(text.dropLast()), after: prior.after, hasSelection: false)
                lateHost.moved(from: prior, to: shorter, start: start, edits: target.editCount)
                pending.late?.deletedLast(from: prior, to: shorter)
            } else if let prior, let live, !prior.samePlace(as: live) {
                lateHost.deletedUnseen()
            }
            if let token, let prior, let current = currentDocument {
                typedToken = token.removingLast(at: prior, result: expectedDocument(at: current))
            }
        }
        correctionRetype?.didDelete(before: target?.textBeforeCursor)
        guard !showingEmoji else { return }
        refreshAfterEdit()
    }

    private func deleteWordBackward() {
        forgetTap()

        pending.snippet = nil
        guard let target else { return }
        let reversed = (target.textBeforeCursor ?? "").reversed()
        let spaces = reversed.prefix(while: \.isWhitespace).count
        let word = reversed.dropFirst(spaces).prefix { !$0.isWhitespace }.count
        for _ in 0..<max(1, spaces + word) {
            target.deleteBackward()
        }
        correctionRetype?.didDelete(before: target.textBeforeCursor)
        refreshAfterEdit()
    }

    /// Automatic capitals for the text at the cursor. `full` is the host's whole context,
    /// when it is at hand, for rules that look further back than the snapshot.
    private func followText(_ document: KeyboardDocument?, full: String? = nil) {
        guard plane == .letters else { return }
        let before = document.map {
            let expected = expectedDocument(at: $0)
            return expected.sameInsertionPoint(as: $0) ? full ?? $0.before : expected.before
        }
        shift.follow(capitalize: preferences.autoCapitalize && TypingBehavior.shouldCapitalizeNext(
            before: before, mode: target?.autocapitalization ?? .sentences
        ), at: document)
    }

    private struct WordSuggestions {
        let document: KeyboardDocument
        let originalWord: String
        let words: [String]
    }

    private var predictionCorrections: [SwipeLearning.Record] {
        preferences.learnSwipeCorrections && !preferences.privateTyping ? swipeLearning.corrections : []
    }

    private func nextPredictions(_ before: String, forDecoder: Bool = false) -> [String] {
        KeyboardPredictions.nextWords(
            before: before, capitalized: !forDecoder && shift.state != .off,
            locked: !forDecoder && shift.state == .locked, corrections: predictionCorrections,
            phrases: !forDecoder && preferences.phraseSuggestions, enabled: preferences.predictWords,
            learned: !forDecoder && learningWords && preferences.predictWords
                ? adaptation.vocabulary.suggestions(before: before, prefix: "", phrases: preferences.phraseSuggestions) : []
        )
    }

    /// Share one proxy read across shift, word boundaries and the suggestion
    /// snapshot. Keep the full context local to this call.
    private func refreshAfterEdit() {
        guard let target, target.canInsert else {
            hasText = false
            suggestions = nil
            refreshed = nil
            return
        }
        let before = target.textBeforeCursor
        let selected = target.hasSelection
        let allowed = target.allowsSwipeTyping
        let after = target.textAfterCursor
        let document = target.documentID.map {
            KeyboardDocument(id: $0, revision: target.documentRevision, before: before, after: after, hasSelection: selected)
        }
        hasText = allowed && (selected || document.map(standsAfterText) == true)
        followText(document, full: before ?? "")
        refreshed = document.map { ($0, allowed, target.autocapitalization) }
        guard preferences.predictWords || preferences.suggestEmoji, allowed, !selected, let document else {
            suggestions = nil
            return
        }
        guard let word = KeyboardPredictions.prefix(before: before, after: document.after) else {
            let atBoundary = document.before.isEmpty || document.before.last?.isWhitespace == true
            guard atBoundary, document.after.isEmpty || document.after.first?.isWhitespace == true else {
                suggestions = nil
                return
            }
            let words = nextPredictions(String((before ?? document.before).suffix(96)))
            suggestions = WordSuggestions(document: document, originalWord: "", words: words)
            return
        }
        guard preferences.predictWords else {
            suggestions = WordSuggestions(document: document, originalWord: word, words: [])
            return
        }
        let protected = protection(for: word)
        let predictionContext = String((before ?? document.before).suffix(96))
        var automatic: TapCorrection.Decision?
        var words = KeyboardPredictions.suggestionWords(
            for: word,
            before: predictionContext,
            capitalized: word.first?.isUppercase == true,
            index: preferences.privateTyping ? nil : dictation.vocabularyIndex,
            corrections: predictionCorrections,
            protected: protected,
            correctionsForPrefix: {
                guard target.allowsSpellingCorrections, let before else { return [] }
                let token = typedToken.flatMap {
                    $0.literal == word && $0.matches(document, beforeCursor: before) ? $0 : nil
                }
                let ranking = spelling.ranking(for: word, before: before, document: document,
                                        automaticInitial: token?.automaticInitial == true,
                                        evidence: personalizingTaps ? (token?.evidence ?? []) : [],
                                        privateTyping: preferences.privateTyping, protected: protected, level: preferences.correctionLevel)
                if token != nil, preferences.automaticCorrection, let ranking, ranking.confident, let first = ranking.words.first,
                   !rejectedCorrections.suppresses(typed: word, replacement: first) {
                    automatic = .init(typed: word, replacement: first)
                }
                return ranking?.words ?? []
            },
            guesses: { target.allowsSpellingCorrections ? spelling.spellingGuesses(word) : [] },
            completions: { spelling.systemCompletions(word) },
            learned: learningWords ? adaptation.vocabulary.suggestions(before: predictionContext, prefix: word,
                                                         phrases: preferences.phraseSuggestions) : [],
            phrases: preferences.phraseSuggestions
        ).map(TypingBehavior.capitalizingI)
        if let automatic {
            words = KeyboardPredictions.keepingLiteral(word, correction: automatic.replacement, in: words)
        }
        suggestions = WordSuggestions(document: document, originalWord: word, words: words)
    }

    private func acceptSuggestion(_ word: String) {
        letterTouches.flushPendingTaps()
        guard preferences.predictWords, let target, let suggestions, let current = currentDocument,
              target.allowsSwipeTyping, suggestions.document.sameInsertionPoint(as: current),
              suggestions.words.contains(word),
              suggestions.originalWord.isEmpty ||
                  KeyboardPredictions.prefix(before: target.textBeforeCursor, after: current.after) == suggestions.originalWord
        else {
            self.suggestions = nil
            return
        }
        // Made for older text than the person typed. The bar follows as soon as the host does.
        guard !lateHost.isBehind(at: current, edits: target.editCount) else { return }
        clearUndo()
        acceptPending()
        let afterSwipe = swipeResult?.expectsSpace == true && swipeResult?.document.sameInsertionPoint(as: current) == true
        let insertion = TypingBehavior.suggestionInsertion(word, after: current.after)
        let text = afterSwipe ? " " + insertion : insertion
        guard let receipt = replaceSuffix(suggestions.originalWord, with: text) else { return }
        forgetTap()
        pending.clearSpacing()
        pending.suggestedSpace = text.last == " " ? receipt : nil
        if !suggestions.originalWord.isEmpty || word.contains(" ") {
            if word == suggestions.originalWord, let correction = suggestions.words.dropFirst().first {
                adaptation.reject(.init(typed: word, replacement: correction), remember: learnsFromUndo)
            } else {
                adaptation.accept(suggestions.originalWord, as: word, remember: learnsFromUndo)
                offerUndo(CorrectionUndo(receipt: receipt, remove: text,
                                         restore: suggestions.originalWord))
            }
        }
        swipeResult = nil
        shift.consumedByCharacter()
        refreshAfterEdit()
    }

    // MARK: - Emoji suggestions

    private var emojiDocument: KeyboardDocument? {
        guard preferences.suggestEmoji, !showingEmoji, dictation.phase == .warmIdle,
              dictation.lastInsertedUndoInfo == nil else { return nil }
        if let result = swipeResult { return result.insertion.isEmpty ? nil : result.document }
        return suggestions?.document
    }

    private var needsEmojiIndex: Bool {
        guard emojiIndex == nil, let before = emojiDocument?.before else { return false }
        // Do not load the emoji catalog for the empty predictive bar.
        let tail = before.last == " " ? before.dropLast() : before[...]
        return tail.last?.isLetter == true && tail.dropLast().last?.isLetter == true
    }

    private var suggestedEmoji: [EmojiEntry] {
        guard let document = emojiDocument, let emojiIndex else { return [] }
        return emojiIndex.matches(in: document)
    }

    private func emojiChip(_ entry: EmojiEntry, document: KeyboardDocument) -> some View {
        let glyph = entry.glyph(tone: preferences.emojiTone)
        return Button { acceptEmoji(glyph, from: document) } label: {
            Text(glyph).font(.system(size: 22)).lineLimit(1)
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
              emojiDocument?.sameInsertionPoint(as: document) == true,
              let edit = emojiIndex?.replacement(glyph, from: document, at: current,
                                                 beforeCursor: target.textBeforeCursor),
              let receipt = replaceSuffix(edit.trigger, with: edit.text) else { return }
        clearUndo()
        keyClick()
        forgetTap()
        pending.clearSpacing()
        pending.emoji = edit.text.last == " " ? nil : receipt
        if !preferences.privateTyping { EmojiRecents.record(glyph) }
        shift.consumedByCharacter()
        followText(receipt.document)
    }

    // MARK: - Swipe Typing

    private var canUseSwipeResults: Bool {
        switch dictation.phase {
        case .warmIdle, .failed: return true
        case .recording, .processing, .ready: return false
        }
    }

    private var currentDocument: KeyboardDocument? { target?.document }

    private func expectedDocument(at live: KeyboardDocument) -> KeyboardDocument {
        lateHost.expected(at: live, edits: target?.editCount ?? 0)
    }

    private var swipeStartDocument: KeyboardDocument? {
        guard let current = currentDocument, !current.hasSelection else { return nil }
        // The proxy can still show the text from before our last insertion
        // when the next swipe starts. Require its exact projected result at lift.
        if let previous = swipeResult, previous.waitingForInsertion(previous.document, at: current) {
            return previous.document
        }
        return current
    }

    private func cancelPendingLift() {
        pendingLift?.cancel()
        pendingLift = nil
    }

    /// The visible grid with what has been learned for it when the swipe started.
    /// Tap adjustment is independent of swipe calibration.
    private struct SwipeGeometry {
        let grid: KeyboardGrid
        let layout: SwipeCalibration.Layout
        let profile: SwipeCalibration?

        init(_ grid: KeyboardGrid, landscape: Bool, profile: SwipeCalibration?) {
            self.grid = grid
            self.profile = profile
            layout = grid.arrangement == .split ? .split : (landscape ? .landscape : .portrait)
        }

        func adjusted(_ keys: SwipeKeys) -> SwipeKeys { profile.map { keys.adjusted(by: $0, layout: layout) } ?? keys }
    }

    private var calibrating: Bool { preferences.adaptiveSwipe && !preferences.privateTyping }

    /// Retire only the token leaving the correction window. Deleting a swipe,
    /// losing the cursor, switching fields or cancelling a gesture learns nothing.
    private func acceptPending(keepingLatest: Bool = false) {
        guard calibrating, preferences.learnAccepted, let last = swipeResult, !last.insertion.isEmpty,
              let current = currentDocument, last.document.sameInsertionPoint(as: current),
              let target, target.allowsSwipeTyping, target.textBeforeCursor?.hasSuffix(last.insertion) == true
        else { return }
        var profile = calibration
        let previous = last.previousEvidence?.apply(to: &profile) == true
        let latest = !keepingLatest && last.latestEvidence?.apply(to: &profile) == true
        if previous || latest {
            calibration = profile
            profile.saveLocal()
        }
    }

    private func finishSwipe(_ points: [CGPoint], grid: SwipeGeometry, document: KeyboardDocument) {
        guard canUseSwipeResults, preferences.swipeTypingEnabled, target?.allowsSwipeTyping == true,
              let current = currentDocument else { return }
        dictation.clearFailure()
        guard document.sameInsertionPoint(as: current) else {
            // Wait only for our own immediately preceding insertion. Never queue
            // across gestures, a moved cursor, a new field or a different edit.
            guard swipeResult?.waitingForInsertion(document, at: current) == true else { return }
            cancelPendingLift()
            let deadline = ContinuousClock.now.advanced(by: .milliseconds(120))
            pendingLift = Task { @MainActor in
                defer { if !Task.isCancelled { pendingLift = nil } }
                for _ in 0..<6 {
                    do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                    guard !Task.isCancelled, !showingSettings, !showingEmoji, !isTrackpadActive,
                          canUseSwipeResults, preferences.swipeTypingEnabled, plane == .letters,
                          let live = currentDocument, let result = swipeResult else { return }
                    if ContinuousClock.now > deadline { break }
                    // The host can catch up one render before the view observes its callback.
                    var acknowledged = result
                    if document.sameInsertionPoint(as: live), acknowledged.acknowledge(at: live) {
                        swipeResult = acknowledged
                        finishSwipe(points, grid: grid, document: live)
                        return
                    }
                    guard result.waitingForInsertion(document, at: live) else { return }
                }
                // A slow field is not a failed gesture. Keep real candidates
                // available for a tap, without inserting at an unverified cursor.
                guard let live = currentDocument, target?.allowsSwipeTyping == true,
                      swipeResult?.waitingForInsertion(document, at: live) == true else { return }
                decodeSwipe(points, grid: grid, at: document, awaitingHost: true)
            }
            return
        }
        correctLateWords()
        // The word goes after everything typed, also what the host does not show yet.
        decodeSwipe(points, grid: grid, at: expectedDocument(at: currentDocument ?? current), awaitingHost: false)
    }

    private func decodeSwipe(_ points: [CGPoint], grid: SwipeGeometry, at current: KeyboardDocument,
                             awaitingHost: Bool) {
        let followsSwipe = swipeResult?.expectsSpace == true && swipeResult?.document.sameInsertionPoint(as: current) == true
        let context = nextPredictions(current.before + (followsSwipe ? " " : ""), forDecoder: true)
        let path = grid.grid.swipePath(points)
        let ways = grid.grid.swipeKeys(for: points)
        let (way, rawCandidates) = SwipeDecoder.english.bestMatch(
            for: path, among: ways.map(grid.adjusted), personal: preferences.privateTyping ? nil : dictation.personalDecoder,
            context: context
        )
        let ranked = preferences.predictWords ? SwipeContext.ranked(rawCandidates, before: current.before, after: current.after,
                                                       protected: preferences.privateTyping ? [] : dictation.protectedWords) : rawCandidates
        let candidates = swipeLearning.rerank(ranked, enabled: preferences.learnSwipeCorrections && !preferences.privateTyping)
        guard !candidates.isEmpty else {
            // Clear stale alternatives, but retain the last inserted word for
            // spacing and correction if the user retries the unrecognized path.
            if var previous = swipeResult, previous.document.sameInsertionPoint(as: current), !previous.insertion.isEmpty {
                previous.missed = true
                swipeResult = previous
            } else {
                swipeResult = SwipeResult(document: current, choices: [], missed: true)
            }
            return
        }
        let mode = preferences.autoCapitalize ? target?.autocapitalization : nil
        let words = candidates.map { item in
            if shift.state == .locked || mode == .allCharacters { return item.word.uppercased() }
            if shift.state == .oneShot || mode == .words {
                return item.word.prefix(1).uppercased() + item.word.dropFirst()
            }
            return preferences.autoCapitalize && mode != TypingBehavior.Autocapitalization.none
                ? TypingBehavior.capitalizingI(item.word) : item.word
        }
        let current = awaitingHost || !preferences.autoInsertSwipe ? current : finishTappedWord(before: current)
        suggestions = nil
        refreshed = nil
        var result = SwipeResult(document: current, choices: words, preceding: swipeResult,
                                 beforeCursor: current.before)
        if awaitingHost {
            result.holdForHost()
        } else if preferences.autoInsertSwipe, let first = words.first,
           let edit = result.select(first, at: current, beforeCursor: current.before) {
            guard let target, target.allowsSwipeTyping else { return }
            acceptPending(keepingLatest: result.previousWord != nil)
            if calibrating {
                result.latestEvidence = SwipeEvidence(path: path, centers: ways[way], layout: grid.layout,
                                                      candidates: rawCandidates, inserted: first, passive: preferences.learnAccepted)
            }
            let contextual = preferences.predictWords && preferences.correctPreviousSwipe && target.allowsSpellingCorrections
            if contextual, candidates.first?.word == ranked.first?.word, shift.state != .locked {
                result.allowContextReview(candidates)
            }
            if contextual, currentDocument?.sameInsertionPoint(as: current) == true, candidates.first?.usedRecovery == false,
               let change = result.contextualEdit(at: current, beforeCursor: target.textBeforeCursor,
                                                  protected: preferences.privateTyping ? [] : dictation.protectedWords) {
                guard applySwipe(change.edit, to: &result) else { return }
                var undo = change.undo
                undo.receipt = KeyboardEditReceipt(result.document)
                offerUndo(undo)
            } else if !applySwipe(edit, to: &result) {
                return
            }
        } else if calibrating {
            result.latestEvidence = SwipeEvidence(path: path, centers: ways[way], layout: grid.layout,
                                                  candidates: rawCandidates, inserted: nil, passive: false)
        }
        swipeResult = result
    }

    private func chooseSwipeWord(_ word: String) {
        guard canUseSwipeResults, preferences.swipeTypingEnabled, let target, target.allowsSwipeTyping,
              var result = swipeResult, let current = currentDocument else {
            swipeResult = nil
            return
        }
        // A premature tap cannot discard the alternatives or mutate stale text.
        if result.awaitingHost && !result.acknowledge(at: current) { return }
        let beforeChoice = result
        guard let edit = result.select(word, at: current, beforeCursor: target.textBeforeCursor) else {
            swipeResult = nil
            return
        }
        guard applySwipe(edit, to: &result) else {
            swipeResult = nil
            return
        }
        swipeResult = result
        guard let prior = edit.replacing else {
            if calibrating && preferences.learnAccepted, let evidence = beforeChoice.selectedEvidence,
               evidence.apply(to: &calibration, correction: word, weight: 1) { calibration.saveLocal() }
            return
        }
        var undo = CorrectionUndo(receipt: KeyboardEditReceipt(result.document),
                                  remove: edit.insert, restore: edit.remove, previous: beforeChoice)
        if preferences.learnSwipeCorrections && !preferences.privateTyping {
            undo.learning = swipeLearning
            swipeLearning.rememberCorrection(word, replacing: prior,
                                             isEnglishWord: SwipeDecoder.english.containsWord)
            swipeLearning.saveLocal()
        }
        if calibrating, let evidence = beforeChoice.selectedEvidence {
            let original = calibration
            if evidence.apply(to: &calibration, correction: word) {
                undo.calibration = original
                calibration.saveLocal()
            }
        }
        offerUndo(undo)
    }

    private func applySwipe(_ edit: SwipeResult.Edit, to result: inout SwipeResult) -> Bool {
        guard let target, replaceSuffix(edit.remove, with: edit.insert) != nil else { return false }
        clearUndo()
        forgetTap()
        pending.clearSpacing()
        keyClick()
        result.didInsert(revision: target.documentRevision)
        shift.consumedByCharacter()
        followText(result.document)
        hasText = target.allowsSwipeTyping && standsAfterText(result.document)
        offerNextWord(after: result)
        return true
    }

    /// There is text at the cursor that the wand can change: the draft, or in the middle of a text what was just dictated.
    private func standsAfterText(_ document: KeyboardDocument) -> Bool {
        lastDictation?.document.sameInsertionPoint(as: document) == true
            || (document.after.isEmpty && document.before.contains { !$0.isWhitespace })
    }

    private func offerNextWord(after result: SwipeResult) {
        suggestions = nil
        if preferences.predictWords, result.expectsSpace, result.document.after.isEmpty {
            let choices = nextPredictions(result.document.before + " ")
            suggestions = WordSuggestions(document: result.document, originalWord: "", words: choices)
        }
    }

    // MARK: - Result Insertion & Undo

    private func tryDeliverReadyResult() {
        guard case .ready(let ready) = dictation.phase, ready.mayAutoInsert else { return }
        guard dictation.canAutoInsertNow(), target?.canInsert == true else {
            // The field changed or cannot take text: keep the result on screen for an explicit Insert.
            dictation.keepResultForManualInsert()
            return
        }
        insertSmart(ready.text, rawText: ready.rawText, styleNotice: ready.styleNotice)
    }

    private var isSingleLineField: Bool {
        (target as? UIInputViewController)?.textDocumentProxy.isSingleLineField == true
    }

    private func insertSmart(_ text: String, rawText: String, styleNotice: String?) {
        guard let target, let document = currentDocument else {
            dictation.insertionFailed()
            return
        }
        let before = target.textBeforeCursor
        let after = target.textAfterCursor
        let formatted = TypingBehavior.smartInsertionText(text, before: before, after: after, isSingleLine: isSingleLineField)
        // Use Raw deletes the inserted characters, so its replacement carries the same spacing.
        let formattedRaw = TypingBehavior.smartInsertionText(rawText, before: before, after: after, isSingleLine: isSingleLineField)
        target.insertText(formatted)
        let inserted = document.afterInserting(formatted, revision: target.documentRevision)
        // An Undo for earlier words would hide the one for this dictation.
        editor.dismissUndo()
        pending.dictation = KeyboardEditReceipt(inserted)
        lastDictation = (formatted, inserted)
        dictation.markInserted(text: formatted, rawText: formattedRaw, styleNotice: styleNotice)
        if let styleNotice { UIAccessibility.post(notification: .announcement, argument: styleNotice) }
        refreshAfterEdit()

        undoHideWork?.cancel()
        undoHideWork = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            dismissDictationUndo()
        }
    }

    private func dismissDictationUndo() {
        guard pending.dictation != nil || dictation.lastInsertedUndoInfo != nil else { return }
        undoHideWork?.cancel()
        undoHideWork = nil
        pending.dictation = nil
        dictation.clearUndoBanner()
    }

    private func clearUndo() {
        dictation.appLaunch.reset()
        dictation.clearFailure()
        editor.close()
        editor.dismissUndo()
        lastDictation = nil
        pending.replacement = nil
        dismissCorrection()
        dismissDictationUndo()
    }

    private func replaceLastInserted(with replacement: String) {
        defer { clearUndo() }
        guard let undo = dictation.lastInsertedUndoInfo, let current = currentDocument,
              pending.dictation?.isCurrent(at: current) == true,
              replaceSuffix(undo.insertedText, with: replacement) != nil else { return }
        refreshAfterEdit()
    }
}
#endif
