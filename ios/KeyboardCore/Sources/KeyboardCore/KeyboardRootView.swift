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
    var documentID: UUID? { get }
    var documentRevision: Int { get }
    var hasSelection: Bool { get }
    var selectedText: String? { get }
    var allowsSwipeTyping: Bool { get }
    var allowsQuickText: Bool { get }
    var allowsWordLearning: Bool { get }
    var allowsSpellingCorrections: Bool { get }
    var autocapitalization: TypingBehavior.Autocapitalization { get }
    var returnKeyLabel: String { get }
    func playClick()
    var canInsert: Bool { get }
}

extension KeyboardTextTarget {
    public var selectedText: String? { nil }
    public var allowsQuickText: Bool { allowsSwipeTyping }
    public var allowsWordLearning: Bool { allowsQuickText && allowsSpellingCorrections }
}

/// Swiping is direct text entry. Host autocorrection preferences only govern
/// spelling guesses, not whether the user can draw a word.
public enum KeyboardField {
    /// During host teardown UIKit sometimes returns nil for the nonnull
    /// NSUUID property. Swift's direct UUID getter traps before it can be
    /// wrapped in Optional. Read the same public getter as a nullable object.
    @MainActor public static func liveDocumentID(_ proxy: any NSObjectProtocol) -> UUID? {
        let getter = #selector(getter: UITextDocumentProxy.documentIdentifier)
        guard proxy.responds(to: getter),
              let identifier = proxy.perform(getter)?.takeUnretainedValue() as? NSUUID else { return nil }
        return identifier as UUID
    }

    @MainActor public static func allowsSwipe(_ traits: any UITextInputTraits) -> Bool {
        guard traits.isSecureTextEntry != true else { return false }
        switch traits.keyboardType ?? .default {
        case .default, .asciiCapable, .twitter, .webSearch: return true
        default: return false
        }
    }
}

enum KeyboardPalette {
    static func tray(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.115) : Color(red: 0.883, green: 0.89, blue: 0.91)
    }

    static func key(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.285) : .white
    }
}

public struct KeyboardRootView: View {
    public static func preferredHeight(for width: CGFloat) -> CGFloat {
        KeyboardGrid.preferredHeight(width: width)
    }

    @Environment(\.colorScheme) private var scheme
    @State private var dictation: KeyboardDictation
    @State private var showingEmoji = false
    @State private var showingSettings = false
    @State private var rewriteSource: String?
    @State private var rewriteDocument: KeyboardDocument?
    @State private var rewriteWasSelection = false
    @State private var rewriteResult: String?
    @State private var rewriteMessage = ""
    @State private var rewriteTask: Task<Void, Never>?
    @State private var lastDictation: (text: String, document: KeyboardDocument)?
    @State private var typedToken: TypedToken?
    @State private var typedContext: TypedContext?
    @State private var correctionPreferences = CorrectionPreferences.loadLocal()
    @State private var tapCalibration = TapCalibration.loadLocal()
    @State private var resettingTyping = false
    @AppStorage("learnFromUndo") private var learnFromUndo = true
    @AppStorage("personalizeTaps") private var personalizeTaps = true
    @AppStorage("sentenceCorrections") private var sentenceCorrections = true
    @State private var typedSnippet: (literal: String, document: KeyboardDocument)?
    @State private var rewriteUndo: (original: String, replacement: String, document: KeyboardDocument)?
    @State private var settingsPage: SettingsPage?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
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
    @AppStorage("predictWords") private var predictWords = true
    @AppStorage("autoInsertSwipe") private var autoInsertSwipe = true
    @AppStorage("deleteSwipeWord") private var deleteSwipeWord = true
    @AppStorage("privateTyping") private var privateTyping = false
    @AppStorage("adaptiveSwipe") private var adaptiveSwipe = true
    @AppStorage("learnAccepted") private var learnAccepted = true
    @AppStorage("correctPreviousSwipe") private var correctPreviousSwipe = true
    @AppStorage("automaticCorrection") private var automaticCorrection = true
    @AppStorage("correctionUndoEnabled") private var correctionUndoEnabled = true
    @AppStorage("keyboardHaptics") private var keyboardHaptics = false
    @AppStorage("phraseSuggestions") private var phraseSuggestions = true
    @AppStorage("correctionLevel") private var correctionLevel: CorrectionLevel = .balanced
    @AppStorage("smartPunctuation") private var smartPunctuation = true
    @AppStorage("continueLists") private var continueLists = true
    @AppStorage("learnFrequentWords") private var learnFrequentWords = false
    @State private var learned = LearnedVocabulary.loadLocal()
    @State private var showingLearned = false
    @State private var clearingLearned = false
    @State private var typedPunctuation: KeyboardDocument?
    @State private var listMarker: KeyboardDocument?
    @AppStorage("keyboardAlignment") private var keyboardAlignment = 0
    @Environment(\.verticalSizeClass) private var sizeClass
    @State private var dictionaryChangeFailed = false
    @State private var calibration = SwipeCalibration.loadLocal()
    @State private var resettingCalibration = false
    @State private var correctionUndo: CorrectionUndo?
    @State private var correctionTimeout: Task<Void, Never>?
    @State private var automaticSpace: KeyboardEditReceipt?
    @State private var spelling = TypingSpelling()
    @AppStorage("autoCapitalize") private var autoCapitalize = true
    @AppStorage("doubleSpacePeriod") private var doubleSpacePeriod = true
    @State private var swipeResult: SwipeResult?
    @State private var pendingLift: Task<Void, Never>?
    @AppStorage("learnSwipeCorrections") private var learnSwipeCorrections = false
    @State private var swipeLearning = SwipeLearning.loadLocal()
    @State private var reviewingLearning = false
    @State private var confirmClearing = false
    @State private var levels: [Float] = Array(repeating: 0.1, count: 16)

    private weak var target: (any KeyboardTextTarget)?
    private let impactLight = UIImpactFeedbackGenerator(style: .light)
    private let selectionFeedback = UISelectionFeedbackGenerator()

    public init(dictation: KeyboardDictation, target: any KeyboardTextTarget) {
        _dictation = State(initialValue: dictation)
        self.target = target
    }

    public var body: some View {
        Group {
            if rewriteSource != nil {
                rewritePanel
            } else {
            switch dictation.phase {
            case .recording:
                KeyboardDictationPanel(
                    content: .recording(ready: dictation.isMicrophoneReady,
                                        seconds: dictation.recordedSeconds, levels: levels,
                                        caption: dictation.partialTranscript,
                                        afterStop: dictation.showsWordsAfterRecording),
                    cancel: {
                        if keyboardHaptics { impactLight.impactOccurred() }
                        dictation.cancelDictation()
                    },
                    confirm: {
                        if keyboardHaptics { impactLight.impactOccurred() }
                        dictation.stopDictation()
                    },
                    nextKeyboard: panelKeyboardSwitch
                )
                .accentColor(dictationTeal)
                .padding(.horizontal, 6)
            case .ready(let result) where !result.mayAutoInsert:
                KeyboardDictationPanel(
                    content: .review(text: result.text),
                    cancel: { dictation.dismissResult() },
                    confirm: { insertSmart(result.text, rawText: result.rawText) },
                    nextKeyboard: panelKeyboardSwitch
                )
                .accentColor(dictationTeal)
                .padding(.horizontal, 6)
            case .warmIdle where showingSettings, .failed where showingSettings:
                settingsPanel
            case .warmIdle where showingEmoji, .failed where showingEmoji:
                EmojiPanel(
                    dictation: dictation, privateTyping: privateTyping, needsGlobe: target?.needsGlobeKey == true,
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
                        .padding(.horizontal, 6)
                    keyboardRows
                        .opacity(isTrackpadActive ? 0.35 : 1.0)
                }
            }
            }
        }
        .padding(.top, 3)
        .padding(.bottom, showingEmoji ? 4 : 0)
        .background(KeyboardPalette.tray(scheme))
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 27, topTrailingRadius: 27, style: .continuous))
        .onAppear {
            if automaticCorrection || predictWords || swipeTypingEnabled {
                prepareTyping()
            }
            refreshAfterEdit()
            tryDeliverReadyResult()
        }
        .onChange(of: dictation.hostRevision) { _, _ in
            if rewriteSource != nil, !rewriteStillValid {
                rewriteTask?.cancel()
                rewriteTask = nil
                rewriteResult = nil
                rewriteMessage = "The text changed. Close and select it again."
            }
            let needsDocument = correctionUndo != nil || typedToken != nil || typedContext != nil || typedSnippet != nil
                || typedPunctuation != nil || listMarker != nil
                || automaticSpace != nil || swipeResult != nil
            let snapshot = needsDocument ? currentDocument : nil
            if let typedSnippet, snapshot.map({ typedSnippet.document.sameInsertionPoint(as: $0) }) != true {
                self.typedSnippet = nil
            }
            if let typedPunctuation, snapshot.map({ typedPunctuation.sameInsertionPoint(as: $0) }) != true {
                self.typedPunctuation = nil
            }
            if let listMarker, snapshot.map({ listMarker.sameInsertionPoint(as: $0) }) != true {
                self.listMarker = nil
            }
            reconcileEdits(at: snapshot)
            guard canUseSwipeResults, !showingEmoji, !showingSettings, !isTrackpadActive else { return }
            if var result = swipeResult, let currentDocument = snapshot {
                // SwiftUI may deliver a host refresh from the prior gesture
                // while the proxy still exposes its pre-insertion text.
                if result.document.matches(currentDocument)
                    || result.waitingForInsertion(result.document, at: currentDocument) { return }
                if result.acknowledgeInsertion(at: currentDocument, textRevision: dictation.hostTextRevision) {
                    swipeResult = result
                    return
                }
            }
            cancelPendingLift()
            swipeResult = nil
            refreshAfterEdit()
        }
        .task(id: needsEmojiIndex) {
            guard needsEmojiIndex else { return }
            let loaded = await Task.detached(priority: .userInitiated) { EmojiSuggestions.shared }.value
            if !Task.isCancelled { emojiIndex = loaded }
        }
        .onDisappear {
            learned.discardPending()
            forgetTap()
            automaticSpace = nil
            cancelPendingLift()
            stopBackspaceRepeat()
            showingSettings = false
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
        .onChange(of: dictation.phase) { _, phase in
            cancelPendingLift()
            if phase.isBusy {
                forgetTap()
                automaticSpace = nil
                dismissCorrection()
                showingSettings = false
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
                    insertSmart(result.text, rawText: result.rawText)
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
                learnFrequentWords = enabled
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
                    acceptEmoji(first.glyph(tone: emojiTone), from: document)
                }
            case .typeNext: tapCharacter("a")
            case .manualSwipe: autoInsertSwipe = false
            case .autoSwipe: autoInsertSwipe = true
            case .acceptFirstSwipe:
                if let first = swipeResult?.choices.first { chooseSwipeWord(first) }
            case .previousSwipe: swipeResult?.switchWord()
            case .learnOn: learnSwipeCorrections = true
            case .learnOff: learnSwipeCorrections = false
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
            case .undoReplacement: undoRewrite()
            case .clearTest:
                clearUndo()
                forgetTap()
                automaticSpace = nil
                swipeResult = nil
                spaceAfterEmoji = nil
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

    @ViewBuilder
    private var topFlowBar: some View {
        let matches = suggestedEmoji
        if rewriteUndo != nil, canUseSwipeResults {
            HStack {
                keyboardSettings
                Text("Text replaced").font(.caption)
                Spacer()
                Button("Undo", action: undoRewrite).frame(minHeight: 44)
                Button { rewriteUndo = nil } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }.accessibilityLabel("Dismiss replacement")
            }
        } else if correctionUndo != nil, swipeResult?.showsChoices != true, canUseSwipeResults {
            HStack(spacing: 0) {
                keyboardSettings
                correctionButton
                suggestionChips(limit: 2)
                Spacer(minLength: 0)
                if dictation.blocker == nil { dictationButton }
            }
        } else if swipeResult?.missed == true, canUseSwipeResults {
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
                if dictation.blocker == nil { dictationButton }
            }
            .padding(.horizontal, 4)
        } else if let result = swipeResult, result.showsChoices, canUseSwipeResults {
            HStack(spacing: 0) {
                keyboardSettings
                if let earlier = result.previousWord, !result.insertion.isEmpty {
                    Button {
                        guard result.document == swipeResult?.document else { return }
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
                        guard result.document == swipeResult?.document,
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
                if correctionUndo != nil {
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
                if dictation.blocker == nil {
                    dictationButton
                }
            }
            .padding(.horizontal, 4)
        } else if let document = emojiDocument, !matches.isEmpty {
            HStack(spacing: 0) {
                keyboardSettings
                suggestionChips(limit: 2)
                if suggestions?.words.isEmpty != false { Spacer(minLength: 0) }
                ForEach(matches.prefix(suggestions?.words.isEmpty == false ? 1 : 3)) { entry in
                    if suggestions?.words.isEmpty == false || entry.id != matches.first?.id { suggestionDivider }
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
                    Link("Open App", destination: URL(string: "pff13dffad81c8://setup")!)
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
            HStack(spacing: 0) {
                keyboardSettings
                if suggestions?.words.isEmpty == false {
                    suggestionChips(limit: 3)
                } else {
                    Spacer(minLength: 0)
                }
                dictationButton
            }
            .padding(.horizontal, 4)
        }
    }

    private var dictationButton: some View {
        Button {
            swipeResult = nil
            if keyboardHaptics { impactLight.impactOccurred() }
            dictation.startDictation(context: FieldContext(
                surroundingText: ReferenceContextPolicy.keyboardWindow(
                    before: target?.textBeforeCursor,
                    after: target?.textAfterCursor
                )
            ))
        } label: {
            HStack(spacing: 2.5) {
                Capsule().frame(width: 2.5, height: 7)
                Capsule().frame(width: 2.5, height: 13)
                Capsule().frame(width: 2.5, height: 19)
                Capsule().frame(width: 2.5, height: 13)
                Capsule().frame(width: 2.5, height: 7)
            }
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

    private var keyboardSettings: some View {
        Button {
            setSettingsPanel(true)
        } label: {
            Image(systemName: privateTyping ? "lock.shield" : "gearshape")
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(Color.primary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(privateTyping ? "Keyboard settings, private typing on" : "Keyboard settings")
    }

    private var dictionaryWord: String? {
        guard !privateTyping, dictation.canEditDictionary,
              let target, target.allowsSwipeTyping, !target.hasSelection,
              let word = TypingBehavior.suggestionWord(before: target.textBeforeCursor,
                                                       after: target.textAfterCursor),
              KeyboardDictionary.canAdd(word),
              !dictation.dictionaryEntries.contains(where: { $0.word.caseInsensitiveCompare(word) == .orderedSame }) else { return nil }
        return word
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

    private var rewriteCandidate: String? {
        guard !privateTyping, target?.allowsSwipeTyping == true, let current = currentDocument else { return nil }
        if let selection = target?.selectedText, !selection.isEmpty {
            return selection.count <= 12_000 ? selection : nil
        }
        guard let lastDictation, !current.hasSelection,
              lastDictation.document.sameInsertionPoint(as: current),
              lastDictation.text.count <= 12_000,
              target?.textBeforeCursor?.hasSuffix(lastDictation.text) == true else { return nil }
        return lastDictation.text
    }

    private func openRewrite() {
        guard dictation.canRewrite, let source = rewriteCandidate, let document = currentDocument else { return }
        rewriteWasSelection = document.hasSelection
        rewriteDocument = document
        rewriteSource = source
        rewriteResult = nil
        rewriteMessage = ""
        setSettingsPanel(false)
    }

    private var rewriteStillValid: Bool {
        guard !privateTyping, target?.allowsSwipeTyping == true, dictation.canRewrite,
              let document = rewriteDocument, let current = currentDocument, let source = rewriteSource else { return false }
        if rewriteWasSelection {
            return document.matchesSelection(current, expected: source, selected: target?.selectedText)
        }
        return document.matchesReplacement(current, expected: source, beforeCursor: target?.textBeforeCursor) && !current.hasSelection
    }

    private func closeRewrite() {
        rewriteTask?.cancel()
        rewriteTask = nil
        rewriteSource = nil
        rewriteDocument = nil
        rewriteResult = nil
        rewriteMessage = ""
    }

    private func requestRewrite(_ preset: WritingTransformPreset) {
        guard rewriteStillValid, let source = rewriteSource else {
            rewriteMessage = "The text changed. Select it again."
            return
        }
        rewriteMessage = "Preparing comparison…"
        rewriteResult = nil
        rewriteTask?.cancel()
        rewriteTask = Task { @MainActor in
            guard !Task.isCancelled, rewriteStillValid, rewriteSource == source else {
                rewriteTask = nil
                rewriteMessage = "The text changed. Select it again."
                return
            }
            do {
                let result = try await dictation.rewrite(source, preset: preset)
                guard !Task.isCancelled else { return }
                guard rewriteStillValid, rewriteSource == source else {
                    rewriteTask = nil
                    rewriteMessage = "The text changed. Select it again."
                    return
                }
                rewriteResult = result
                rewriteMessage = result.isEmpty ? "No replacement returned." : ""
            } catch {
                guard !Task.isCancelled else { return }
                rewriteMessage = "Could not prepare the comparison. Try again."
            }
            rewriteTask = nil
        }
    }

    private func applyRewrite() {
        guard rewriteStillValid, let target, let document = currentDocument,
              let source = rewriteSource, let result = rewriteResult, !result.isEmpty else {
            rewriteMessage = "The text changed. Select it again."
            return
        }
        if !rewriteWasSelection {
            for _ in source { target.deleteBackward() }
        }
        target.insertText(result)
        rewriteUndo = (source, result, document.afterInserting(result, revision: target.documentRevision))
        lastDictation = nil
        closeRewrite()
        refreshAfterEdit()
    }

    private func undoRewrite() {
        defer { rewriteUndo = nil }
        guard !privateTyping, let undo = rewriteUndo, let target, target.allowsSwipeTyping,
              let current = currentDocument, undo.document.matchesReplacement(current, expected: undo.replacement, beforeCursor: target.textBeforeCursor) else { return }
        for _ in undo.replacement { target.deleteBackward() }
        target.insertText(undo.original)
        refreshAfterEdit()
    }

    private var rewritePanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Transform text").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Close", action: closeRewrite).frame(minHeight: 44)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Original").font(.caption.weight(.semibold))
                    Text(rewriteSource ?? "").textSelection(.enabled)
                    if let result = rewriteResult, !result.isEmpty {
                        Divider()
                        Text("Proposed").font(.caption.weight(.semibold))
                        Text(result).textSelection(.enabled)
                    }
                    if !rewriteMessage.isEmpty { Text(rewriteMessage).font(.caption) }
                    if rewriteResult == nil {
                        ForEach(WritingTransformPreset.allCases, id: \.self) { preset in
                            Button(preset.displayName) { requestRewrite(preset) }
                                .frame(minHeight: 44)
                                .disabled(rewriteTask != nil)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if rewriteResult != nil {
                Button("Insert replacement", action: applyRewrite)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .disabled(rewriteResult?.isEmpty != false)
            }
        }
        .padding(.horizontal, 12)
        .tint(settingsAccent)
    }

    // MARK: - Keyboard Settings

    private enum SettingsPage: String, CaseIterable {
        case typing = "Typing"
        case swipe = "Swipe to Type"
        case privacy = "Privacy & Learning"
        case layout = "Layout & Feedback"

        var compactTitle: LocalizedStringKey {
            switch self {
            case .typing: "Typing"
            case .swipe: "Swipe"
            case .privacy: "Privacy"
            case .layout: "Layout"
            }
        }

        var icon: String {
            switch self {
            case .typing: "textformat"
            case .swipe: "hand.draw"
            case .privacy: "lock.shield"
            case .layout: "keyboard"
            }
        }
    }

    private var dictationTeal: Color {
        Color(red: 0, green: 109.0 / 255, blue: 112.0 / 255)
    }

    private var settingsAccent: Color {
        scheme == .dark ? Color(red: 98.0 / 255, green: 216.0 / 255, blue: 208.0 / 255) : dictationTeal
    }

    private var settingsPanel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if target?.needsGlobeKey == true {
                    KeyboardGlobe(controller: target as? UIInputViewController,
                                  fallback: { target?.advanceToNextInputMode() })
                        .frame(width: 44, height: 44)
                }
                if settingsPage != nil {
                    Button {
                        clearSettingsReview()
                        settingsPage = nil
                    } label: {
                        Image(systemName: "chevron.backward")
                            .font(.body.weight(.semibold))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(settingsAccent)
                    .accessibilityLabel("Back to keyboard settings")
                } else if !dynamicTypeSize.isAccessibilitySize {
                    ViewThatFits(in: .horizontal) {
                        Text("Keyboard settings").fixedSize()
                        Text("Settings").fixedSize()
                    }
                    .font(.headline)
                    .accessibilityLabel("Keyboard settings")
                    .accessibilityAddTraits(.isHeader)
                    .padding(.leading, 4)
                }
                Spacer(minLength: 4)
                if settingsPage == nil {
                    Link(destination: URL(string: "pff13dffad81c8://settings")!) {
                        Image(systemName: "arrow.up.right.square")
                            .font(.system(size: 19, weight: .medium))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(settingsAccent)
                    .accessibilityLabel("Open App Settings")
                }
                Button {
                    setSettingsPanel(false)
                } label: {
                    Text("Done")
                        .font(.body.weight(.semibold))
                        .padding(.horizontal, 8)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(settingsAccent)
                .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 10)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let page = settingsPage {
                        Text(page.rawValue)
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.horizontal, 4)
                    } else if dynamicTypeSize.isAccessibilitySize {
                        Text("Keyboard settings")
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.horizontal, 4)
                    }
                    settingsContents
                }
                .font(.subheadline)
                .frame(maxWidth: 520)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
            }
            .id(settingsPage)
        }
        .tint(settingsAccent)
    }

    @ViewBuilder
    private var settingsContents: some View {
        switch settingsPage {
        case nil:
            settingsCard {
                let tone = ToneProfile.builtInDefaults.first { $0.id == dictation.activeToneID }
                settingsPickerRow("Writing tone", value: tone?.name ?? "Custom") {
                    Picker("Writing tone", selection: Binding(
                        get: { dictation.activeToneID },
                        set: { dictation.setTone($0) }
                    )) {
                        ForEach(ToneProfile.builtInDefaults) { tone in
                            Text(tone.name).tag(tone.id)
                        }
                    }
                }
            }
            settingsCard {
                Button {
                    openRewrite()
                } label: {
                    Label("Transform text", systemImage: "text.badge.star")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .disabled(rewriteCandidate == nil || !dictation.canRewrite)
            }
            settingsCategories
        case .typing:
            settingsCard {
                settingsToggle("Predictive text", isOn: $predictWords)
                if predictWords {
                    Divider()
                    settingsToggle("Phrase suggestions", isOn: $phraseSuggestions)
                }
                Divider()
                settingsToggle("Emoji suggestions", isOn: $suggestEmoji)
            }
            settingsCard {
                settingsToggle("Automatic typo correction", isOn: $automaticCorrection)
                if automaticCorrection {
                    Divider()
                    settingsPickerRow("Correction level", value: correctionLevel.rawValue.capitalized) {
                        Picker("Correction level", selection: $correctionLevel) {
                            ForEach(CorrectionLevel.allCases, id: \.self) { level in
                                Text(level.rawValue.capitalized).tag(level)
                            }
                        }
                    }
                    Divider()
                    settingsToggle("Correct words in context", isOn: $sentenceCorrections)
                        .accessibilityHint("Corrects words like your and you’re when the next words make the meaning clear.")
                }
                Divider()
                settingsToggle("Correction Undo", isOn: $correctionUndoEnabled)
                Text("Backspace restores the word you typed. The Undo arrow keeps the space or punctuation too.")
                    .font(.footnote).foregroundStyle(.secondary).padding(.bottom, 10)
                Divider()
                settingsToggle("Auto-capitalization", isOn: $autoCapitalize)
                Divider()
                settingsToggle("Smart punctuation", isOn: $smartPunctuation)
                Divider()
                settingsToggle("Continue lists on Return", isOn: $continueLists)
                Divider()
                settingsToggle("Double-space period", isOn: $doubleSpacePeriod)
            }
            settingsCard {
                let _ = dictation.writingSettingsRevision
                settingsPickerRow("Dictation cleanup", value: dictation.writingProfile.strength.displayName) {
                    Picker("Dictation cleanup", selection: Binding(
                        get: { dictation.writingProfile.strength },
                        set: { value in
                            var profile = dictation.writingProfile
                            profile.strength = value
                            dictation.setWritingProfile(profile)
                        }
                    )) {
                        ForEach(CleanupStrength.allCases, id: \.self) { strength in
                            Text(strength.displayName).tag(strength)
                        }
                    }
                }
                Divider()
                settingsToggle("Smart dictation formatting", isOn: Binding(
                    get: { dictation.writingProfile.smartFormatting },
                    set: { value in
                        var profile = dictation.writingProfile
                        profile.smartFormatting = value
                        dictation.setWritingProfile(profile)
                    }
                ))
                .disabled(dictation.writingProfile.strength == .verbatim)
                Text("Say “bullet point” or “new paragraph” to organize your dictation. Verbatim keeps the original text.")
                    .font(.footnote).foregroundStyle(.secondary).padding(.bottom, 10)
                Divider()
                settingsToggle("Structure prompts", isOn: Binding(
                    get: { dictation.writingProfile.structurePrompts },
                    set: { value in
                        var profile = dictation.writingProfile
                        profile.structurePrompts = value
                        dictation.setWritingProfile(profile)
                    }
                ))
                Divider()
                settingsToggle("Typed snippets", isOn: Binding(
                    get: { dictation.typedSnippetsEnabled },
                    set: { dictation.setTypedSnippetsEnabled($0) }
                )).accessibilityHint("Expands semicolon triggers after a space.")
            }
            .disabled(!dictation.hasWritingSettings)
        case .swipe:
            settingsCard {
                settingsToggle("Swipe to Type", isOn: $swipeTypingEnabled)
                if swipeTypingEnabled {
                    Divider()
                    settingsToggle("Auto-insert swipes", isOn: $autoInsertSwipe)
                        .accessibilityHint("Inserts the best match on lift. Turn off to choose each word.")
                    if autoInsertSwipe && predictWords {
                        Divider()
                        settingsToggle("Correct previous swipe", isOn: $correctPreviousSwipe)
                            .accessibilityHint("Uses the next swipe to resolve a close match. Keeps manual choices.")
                    }
                    Divider()
                    settingsToggle("Delete swipe by word", isOn: $deleteSwipeWord)
                }
            }
        case .privacy:
            personalizationPanel
        case .layout:
            settingsCard {
                let alignment = keyboardAlignment < 0 ? "Left" : (keyboardAlignment > 0 ? "Right" : "Full width")
                settingsPickerRow("One-handed layout", value: alignment) {
                    Picker("One-handed layout", selection: $keyboardAlignment) {
                        Text("Left").tag(-1)
                        Text("Full width").tag(0)
                        Text("Right").tag(1)
                    }
                }
                Divider()
                settingsToggle("Keyboard haptics", isOn: $keyboardHaptics)
            }
        }
    }

    @ViewBuilder
    private var settingsCategories: some View {
        if dynamicTypeSize >= .xxLarge {
            settingsCard {
                ForEach(SettingsPage.allCases, id: \.self) { page in
                    if page != .typing { Divider() }
                    settingsCategoryButton(page, compact: false)
                }
            }
        } else {
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    settingsCategoryTile(.typing)
                    settingsCategoryTile(.swipe)
                }
                GridRow {
                    settingsCategoryTile(.privacy)
                    settingsCategoryTile(.layout)
                }
            }
        }
    }

    private func settingsCategoryTile(_ page: SettingsPage) -> some View {
        settingsCategoryButton(page, compact: true)
            .background(KeyboardPalette.key(scheme), in: RoundedRectangle(cornerRadius: 13))
    }

    private func settingsCategoryButton(_ page: SettingsPage, compact: Bool) -> some View {
        Button {
            settingsPage = page
        } label: {
            HStack(spacing: 8) {
                Image(systemName: page.icon)
                    .foregroundStyle(compact ? settingsAccent : Color.primary)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                if compact {
                    Text(page.compactTitle).fontWeight(.medium)
                } else {
                    Text(page.rawValue).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 2)
                Image(systemName: "chevron.forward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, compact ? 10 : 0)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(page.rawValue))
    }

    private func settingsCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(KeyboardPalette.key(scheme), in: RoundedRectangle(cornerRadius: 13))
    }

    private func settingsToggle(_ title: LocalizedStringKey, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(title).fixedSize(horizontal: false, vertical: true)
        }
        .tint(dictationTeal)
        .padding(.vertical, 4)
        .frame(minHeight: 44)
    }

    private func settingsPickerRow<Content: View>(
        _ title: LocalizedStringKey, value: String, @ViewBuilder picker: () -> Content
    ) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        return Menu(content: picker) {
            layout {
                Text(title)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) {
                    Text(value)
                        .multilineTextAlignment(.leading)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(settingsAccent)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 4)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(value))
    }

    private func settingsAction(_ title: LocalizedStringKey, role: ButtonRole? = nil,
                                action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) {
            Text(title)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
    }

    private var personalizationPanel: some View {
        Group {
            settingsCard {
                settingsToggle("Private typing", isOn: $privateTyping)
                    .onChange(of: privateTyping) { _, _ in
                        learned.discardPending()
                        clearSettingsReview()
                        swipeResult?.dropEvidence()
                        swipeResult?.dismissChoices()
                        suggestions = nil
                        forgetTap()
                        dictation.refreshSwipeWords(enabled: swipeTypingEnabled)
                        dictation.refreshDictionary()
                    }
                if privateTyping {
                    Text("Learning, saved words and emoji recents are paused. Dictation still uses your chosen provider.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 10)
                }
            }
            if !privateTyping {
                frequentWordSettings
                typingLearningSettings
                settingsCard {
                    settingsToggle("Adaptive swipe calibration", isOn: $adaptiveSwipe)
                        .onChange(of: adaptiveSwipe) { _, _ in swipeResult?.dropEvidence() }
                    if adaptiveSwipe {
                        Divider()
                        settingsToggle("Learn from accepted swipes", isOn: $learnAccepted)
                            .onChange(of: learnAccepted) { _, _ in swipeResult?.dropEvidence() }
                    }
                    Divider()
                    if resettingCalibration {
                        settingsAction("Reset both orientations", role: .destructive) {
                            swipeResult?.dropEvidence()
                            calibration.clear()
                            resettingCalibration = false
                        }
                        Divider()
                        settingsAction("Cancel") { resettingCalibration = false }
                    } else {
                        settingsAction("Reset calibration") { resettingCalibration = true }
                    }
                }
                settingsCard { learningSettings }
                settingsCard { dictionarySettings }
            }
        }
    }

    private var frequentWordSettings: some View {
        settingsCard {
            settingsToggle("Learn frequent words and phrases", isOn: $learnFrequentWords)
                .onChange(of: learnFrequentWords) { _, _ in
                    learned.discardPending()
                    forgetTap()
                    showingLearned = false
                    clearingLearned = false
                }
            Text("Save words and short phrases typed at least three times on this iPhone. Turn off to pause learning and suggestions from this list.")
                .font(.footnote).foregroundStyle(.secondary).padding(.bottom, 10)
            let entries = learned.entries
            if !entries.isEmpty {
                Divider()
                settingsAction(showingLearned ? "Hide learned words" : "Review learned words (\(entries.count))") {
                    showingLearned.toggle()
                    clearingLearned = false
                }
                if showingLearned {
                    LazyVStack(spacing: 0) {
                        ForEach(entries, id: \.self) { entry in
                            Divider()
                            HStack {
                                Text(entry).fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 4)
                                Button(role: .destructive) {
                                    learned.forget(entry)
                                    learned.saveLocal()
                                    clearingLearned = false
                                } label: {
                                    Image(systemName: "trash").frame(width: 44, height: 44)
                                }
                                .accessibilityLabel("Forget \(entry)")
                            }
                        }
                    }
                    Divider()
                    if clearingLearned {
                        settingsAction("Clear all learned words and phrases", role: .destructive) {
                            learned.clear()
                            learned.saveLocal()
                            showingLearned = false
                            clearingLearned = false
                        }
                        Divider()
                        settingsAction("Cancel") { clearingLearned = false }
                    } else {
                        settingsAction("Clear learned words…") { clearingLearned = true }
                    }
                }
            }
        }
    }

    private var typingLearningSettings: some View {
        settingsCard {
            settingsToggle("Personalize taps", isOn: $personalizeTaps)
            Text("Adjusts the edges of letter keys as you type. Your keyboard layout stays the same.")
                .font(.footnote).foregroundStyle(.secondary).padding(.bottom, 10)
            Divider()
            settingsToggle("Learn from Undo", isOn: $learnFromUndo)
            Text("Undo the same correction twice to keep your spelling. Tap the suggestion to accept it again.")
                .font(.footnote).foregroundStyle(.secondary).padding(.bottom, 10)
            Divider()
            if resettingTyping {
                settingsAction("Clear tap and Undo learning", role: .destructive) {
                    forgetTap()
                    tapCalibration.clear()
                    tapCalibration.saveLocal()
                    correctionPreferences.clear()
                    correctionPreferences.saveLocal()
                    resettingTyping = false
                }
                Divider()
                settingsAction("Cancel") { resettingTyping = false }
            } else {
                settingsAction("Reset typing adjustments") { resettingTyping = true }
                    .disabled(tapCalibration.isEmpty && correctionPreferences.isEmpty)
            }
        }
    }

    private var learningSettings: some View {
        Group {
            settingsToggle("Learn swipe corrections", isOn: $learnSwipeCorrections)
            Text("Saves up to 64 word pairs you correct on this iPhone. Turn off to pause learning and stop using saved pairs.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.bottom, 10)
            if !swipeLearning.corrections.isEmpty {
                Divider()
                DisclosureGroup(isExpanded: $reviewingLearning) {
                    ForEach(swipeLearning.corrections.reversed()) { record in
                        Divider()
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(record.mistaken).foregroundStyle(.secondary)
                                Text(record.intended).fontWeight(.medium)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(record.mistaken) to \(record.intended)")
                            Spacer(minLength: 4)
                            Button(role: .destructive) {
                                swipeLearning.forget(record.intended, replacing: record.mistaken)
                                swipeLearning.saveLocal()
                                confirmClearing = false
                                if swipeLearning.corrections.isEmpty { reviewingLearning = false }
                            } label: {
                                Image(systemName: "trash")
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel("Forget \(record.mistaken) to \(record.intended)")
                        }
                    }
                    Divider()
                    if confirmClearing {
                        settingsAction("Confirm clear", role: .destructive) {
                            swipeLearning.clear()
                            reviewingLearning = false
                            confirmClearing = false
                        }
                        Divider()
                        settingsAction("Cancel") { confirmClearing = false }
                    } else {
                        settingsAction("Clear all corrections", role: .destructive) { confirmClearing = true }
                    }
                } label: {
                    Text("Review corrections (\(swipeLearning.corrections.count))")
                        .frame(minHeight: 44)
                }
                .onChange(of: reviewingLearning) { _, _ in confirmClearing = false }
            }
        }
    }

    private var dictionarySettings: some View {
        DisclosureGroup {
            if !dictation.canEditDictionary {
                Text("Personal dictionary is temporarily unavailable.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 10)
            } else if let word = dictionaryWord {
                settingsAction("Add “\(word)”") {
                    guard dictionaryWord == word else { return }
                    changeDictionary {
                        try dictation.addDictionaryWord(word, swipeEnabled: swipeTypingEnabled)
                    }
                }
            } else {
                Text("Type a new word, then open settings before you add a space.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 10)
            }
            if dictation.dictionaryMigrationPending {
                Text("Some words are still saved on this iPhone. The keyboard will try moving them to your personal library again.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 10)
            }
            if dictionaryChangeFailed {
                Text("Couldn’t update the dictionary. Try again.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 10)
            }
            ForEach(dictation.dictionaryEntries) { entry in
                Divider()
                HStack {
                    Text(entry.word)
                    Spacer(minLength: 4)
                    if entry.canRemove {
                        Button(role: .destructive) {
                            changeDictionary {
                                try dictation.removeDictionaryEntry(entry, swipeEnabled: swipeTypingEnabled)
                            }
                        } label: {
                            Image(systemName: "trash")
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("Remove \(entry.word)")
                    }
                }
                .frame(minHeight: 44)
            }
        } label: {
            Text("Personal dictionary (\(dictation.dictionaryEntries.count))")
                .frame(minHeight: 44)
        }
    }

    private func changeDictionary(_ change: () throws -> Void) {
        do {
            try change()
            dictionaryChangeFailed = false
        } catch {
            dictionaryChangeFailed = true
        }
    }

    private func clearSettingsReview() {
        reviewingLearning = false
        confirmClearing = false
        resettingCalibration = false
        resettingTyping = false
        showingLearned = false
        clearingLearned = false
        dictionaryChangeFailed = false
    }

    // MARK: - Keyboard Rows

    private var keyboardRows: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let inset = keyboardAlignment == 0 || width < 342 ? 0 : min(width - 300, max(42, width * 0.16))
            HStack(spacing: 0) {
                if inset > 0 && keyboardAlignment > 0 { sideControl.frame(width: inset) }
                keyGrid.frame(width: width - inset)
                if inset > 0 && keyboardAlignment < 0 { sideControl.frame(width: inset) }
            }
        }
    }

    private var sideControl: some View {
        KeyboardSideControl(mode: keyboardAlignment < 0 ? .left : .right) { mode in
            cancelPendingLift()
            keyboardAlignment = mode == .left ? -1 : (mode == .right ? 1 : 0)
        }
    }

    private var keyGrid: some View {
        let layout = KeyboardLayout.layout(
            for: plane,
            hasGlobeKey: target?.needsGlobeKey ?? true,
            returnLabel: target?.returnKeyLabel ?? "return"
        )
        return GeometryReader { geo in
            let grid = KeyboardGrid(layout: layout, size: geo.size)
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
                if plane == .letters && (swipeTypingEnabled || personalizingTaps) {
                    let geometry = SwipeGeometry(grid, landscape: sizeClass == .compact || geo.size.width > 600,
                                                 profile: calibrating ? calibration : nil)
                    SwipeTouchSurface(grid: grid, canTrack: {
                        canUseSwipeResults && target?.canInsert == true && target?.documentID != nil
                            && target?.allowsSwipeTyping == true && target?.hasSelection == false
                    }, onStart: {
                        cancelPendingLift()
                        return swipeStartDocument
                    }, swiping: swipeTypingEnabled, calibration: personalizingTaps ? tapCalibration : nil,
                    typingLayout: sizeClass == .compact || geo.size.width > 600 ? .landscape : .portrait,
                    onTap: { letter, evidence in
                        tapCharacter(shift == .off ? letter : letter.uppercased(), evidence: evidence)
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

    /// The visible key is inset inside a continuous tap area. The two centers can
    /// differ near the screen edges and beside Shift and Delete.
    private func face<Label: View>(_ cell: KeyboardGrid.Cell, pressed: Bool = false,
                                   action: Bool = false, @ViewBuilder label: () -> Label) -> some View {
        let fill = action ? Color.accentColor : KeyboardPalette.key(scheme)
        let radius = min(10, cell.face.height * 0.215)
        return label()
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .frame(width: cell.face.width, height: cell.face.height)
            .foregroundStyle(action ? Color.white : Color.primary)
            .background(fill.opacity(pressed ? 0.5 : 1), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .position(x: cell.face.midX - cell.hit.minX, y: cell.face.midY - cell.hit.minY)
            .frame(width: cell.hit.width, height: cell.hit.height)
            .contentShape(Rectangle())
    }

    @ViewBuilder
    private func keyView(_ cell: KeyboardGrid.Cell) -> some View {
        switch cell.key {
        case .character(let ch):
            let display = (plane == .letters && shift != .off) ? ch.uppercased() : ch
            Button {
                tapCharacter(display)
            } label: {
                face(cell) {
                    Text(display)
                        .font(.system(size: plane == .letters && shift == .off ? 24 : 22,
                                      weight: plane == .letters && shift == .off ? .medium : .semibold))
                }
            }
            .buttonStyle(KeyStyle())

        case .shift:
            Button {
                tapShift()
            } label: {
                face(cell) {
                    Image(systemName: shift == .locked ? "capslock.fill" : (shift == .oneShot ? "shift.fill" : "shift"))
                        .font(.system(size: 19, weight: .semibold))
                }
            }
            .buttonStyle(KeyStyle())
            .accessibilityLabel("Shift")
            .accessibilityValue(shift == .locked ? "Caps Lock" : (shift == .oneShot ? "On" : "Off"))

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
            face(cell, pressed: isSpacebarHeld) {
                Text(isTrackpadActive ? "◀  cursor  ▶" : "")
                    .font(.system(size: 14, weight: .medium))
            }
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
                                    forgetTap()
                                    automaticSpace = nil
                                    lastTrackpadStep = 0
                                    if keyboardHaptics { selectionFeedback.prepare() }
                                }
                                let step = Int(value.translation.width / 9.0)
                                let delta = step - lastTrackpadStep
                                if delta != 0 {
                                    lastTrackpadStep = step
                                    target?.moveCursor(by: delta)
                                    if keyboardHaptics { selectionFeedback.selectionChanged() }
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
                tapReturn()
            } label: {
                face(cell, action: isAction) {
                    if isAction {
                        Text(label.capitalized).font(.system(size: 16, weight: .semibold))
                    } else {
                        Image(systemName: "return").font(.system(size: 20, weight: .semibold))
                    }
                }
            }
            .buttonStyle(KeyStyle())
            .accessibilityLabel(Text(label.capitalized))
        }
    }

    // MARK: - Typing Actions

    private func switchPlane(to nextPlane: KeyboardPlane) {
        cancelPendingLift()
        swipeResult?.dismissChoices()
        plane = nextPlane
        if nextPlane == .letters, swipeResult == nil { refreshAfterEdit() }
    }

    private func setSettingsPanel(_ visible: Bool) {
        forgetTap()
        typedSnippet = nil
        cancelPendingLift()
        settingsPage = nil
        clearSettingsReview()
        dismissCorrection()
        dictation.refreshSwipeWords(enabled: swipeTypingEnabled)
        if visible { dictation.refreshDictionary() }
        stopBackspaceRepeat()
        lastSpace = nil
        showingSettings = visible
        if !visible { resumeTyping() }
    }

    // Visiting a panel is not an edit. Retain spacing and corrections only
    // while the previously inserted word is still at the same cursor.
    private func resumeTyping() {
        if let result = swipeResult, let currentDocument, result.document.matches(currentDocument),
           target?.allowsSwipeTyping == true {
            recomputeAutomaticShift(before: currentDocument.before)
            offerNextWord(after: result)
        } else {
            swipeResult = nil
            refreshAfterEdit()
        }
    }

    private func setEmojiPanel(_ visible: Bool) {
        cancelPendingLift()
        forgetTap()
        automaticSpace = nil
        guard !visible || canUseSwipeResults else { return }
        stopBackspaceRepeat()
        endTrackpad()
        lastSpace = nil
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
        spaceAfterEmoji = nil
        target.insertText(glyph)
        shift.consumedByCharacter()
        return true
    }

    private func keyClick() {
        target?.playClick()
        if keyboardHaptics { impactLight.impactOccurred(intensity: 0.45) }
    }

    private func prepareTyping() {
        Task.detached(priority: .userInitiated) {
            TypingLexicon.prepare()
            SwipeContext.prepare()
            JoinedWords.prepare()
            _ = SwipeDecoder.english
        }
    }

    private var canPersonalizeTyping: Bool {
        !privateTyping && target?.allowsSpellingCorrections == true && target?.allowsSwipeTyping == true
    }

    private var personalizingTaps: Bool { personalizeTaps && canPersonalizeTyping }

    private var learningWords: Bool {
        learnFrequentWords && canPersonalizeTyping && target?.allowsWordLearning == true
    }

    private func protection(for word: String) -> Set<String> {
        guard !privateTyping else { return [] }
        if learningWords && learned.contains(word) {
            return dictation.protectedWords.union([TypingLexicon.normalized(word)])
        }
        return dictation.protectedWords
    }

    private func forgetTap() {
        typedPunctuation = nil
        listMarker = nil
        typedToken = nil
        typedContext = nil
        spelling.reset()
    }

    private func reconcileEdits(at current: KeyboardDocument?) {
        if let typedContext, current.map({ typedContext.document.sameInsertionPoint(as: $0) }) != true {
            self.typedContext = nil
        }
        guard correctionUndo != nil || typedToken != nil || automaticSpace != nil else { return }
        guard let current, target?.allowsSwipeTyping == true else {
            dismissCorrection()
            forgetTap()
            automaticSpace = nil
            return
        }
        let text = dictation.hostTextRevision
        if correctionUndo?.receipt.reconcile(current, textRevision: text) == false { dismissCorrection() }
        if typedToken?.isCurrentOrPending(current) == false { forgetTap() }
        if automaticSpace?.reconcile(current, textRevision: text) == false { automaticSpace = nil }
    }

    private func dismissCorrection() {
        correctionTimeout?.cancel()
        correctionTimeout = nil
        correctionUndo = nil
    }

    private func offerUndo(_ undo: CorrectionUndo) {
        guard correctionUndoEnabled else { return }
        dismissCorrection()
        correctionUndo = undo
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
        guard let undo = correctionUndo, !backspace || undo.backspaceRestore != nil,
              let target, target.allowsSwipeTyping,
              let current = currentDocument,
              undo.isValid(at: current, beforeCursor: target.textBeforeCursor) else { return false }
        dismissCorrection()
        cancelPendingLift()
        keyClick()
        forgetTap()
        automaticSpace = nil
        lastSpace = nil
        for _ in undo.remove { target.deleteBackward() }
        let original = backspace ? (undo.backspaceRestore ?? undo.restore) : undo.restore
        if !original.isEmpty { target.insertText(original) }
        if let pair = undo.automaticPair, canPersonalizeTyping, learnFromUndo {
            correctionPreferences.recordUndo(typed: pair.typed, replacement: pair.replacement)
            correctionPreferences.saveLocal()
        }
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
            recomputeAutomaticShift(before: previous.document.before)
            offerNextWord(after: previous)
        } else {
            swipeResult = nil
            refreshAfterEdit()
        }
        return true
    }

    /// Only correct a complete word tapped here, in the same field, immediately
    /// before this boundary. A swipe, paste or Undo cannot trigger a second fix.
    private func correctTappedWord(boundary: String) -> Bool {
        defer {
            typedToken = nil
            typedContext = nil
            listMarker = nil
            spelling.reset()
        }
        guard let token = typedToken, let target, target.canInsert, target.allowsSpellingCorrections,
              target.allowsSwipeTyping, let current = currentDocument, let before = target.textBeforeCursor,
              token.matches(current, beforeCursor: before),
              let word = TypingBehavior.suggestionWord(before: before, after: current.after),
              token.literal == word else { return false }
        let learning = learnFromUndo && canPersonalizeTyping
        let protected = protection(for: word)
        let choice = automaticCorrection ? TypedCorrection(
            token: token, before: before, after: current.after, boundary: boundary,
            sentence: sentenceCorrections, protected: protected,
            preferences: learning ? correctionPreferences : nil,
            ranking: spelling.ranking(for: word, before: before, document: current,
                                       privateTyping: privateTyping, protected: protected, level: correctionLevel)
        ) : nil
        guard let choice else {
            if learningWords && [" ", ".", "!", "?", ","].contains(boundary) && current.after.isEmpty &&
                !before.suffix(96).contains(where: { "@#=/:_\\<>\u{60}{}".contains($0) }) {
                let phrase = (token.preceding + [token.literal]).reversed().prefix {
                    !dictation.protectedWords.contains(TypingLexicon.normalized($0))
                }
                if learned.observe(Array(phrase.reversed())) { learned.saveLocal() }
            }
            if personalizingTaps, !token.evidence.isEmpty, TypingLexicon.frequency(word) != nil {
                var next = tapCalibration
                for sample in token.evidence { next.observe(sample, intended: sample.letter) }
                if next != tapCalibration {
                    tapCalibration = next
                    next.saveLocal()
                }
            }
            return false
        }
        let edit = choice.edit
        guard currentDocument?.matchesReplacement(current, expected: edit.typed,
                                                   beforeCursor: target.textBeforeCursor) == true else { return false }
        let replacement = edit.replacement + boundary
        for _ in edit.typed { target.deleteBackward() }
        target.insertText(replacement)
        let post = KeyboardDocument(id: current.id, revision: target.documentRevision,
                                    before: String(before.dropLast(edit.typed.count).suffix(24)) + replacement,
                                    after: current.after, hasSelection: false)
        offerUndo(CorrectionUndo(receipt: KeyboardEditReceipt(post), remove: replacement,
                                 restore: edit.typed + boundary, automaticPair: learning ? choice.pair : nil,
                                 backspaceRestore: edit.typed))
        lastSpace = boundary == " " ? (ProcessInfo.processInfo.systemUptime, post) : nil
        if boundary != " " && smartPunctuation { typedPunctuation = post }
        if boundary == " " { plane = .letters }
        shift.consumedByCharacter()
        refreshAfterEdit()
        return true
    }

    private func tapCharacter(_ ch: String, evidence: TapCalibration.Evidence? = nil) {
        clearUndo()
        keyClick()
        let punctuation = ".!?,;:".contains(ch)
        if punctuation && expandQuickText(boundary: ch) { return }
        if punctuation && correctTappedWord(boundary: ch) { return }
        let before = currentDocument
        let adjustment = punctuationEdit(for: ch, in: before)
        typedPunctuation = nil
        listMarker = nil
        let removeSuggestionSpace = (punctuation || ch == "'") && before?.before.last == " " &&
            before.map { automaticSpace?.document.matches($0) == true } == true
        if removeSuggestionSpace || adjustment?.deleteBackward == 1 { target?.deleteBackward() }
        automaticSpace = nil
        acceptPending()
        let pending = swipeResult?.expectsSpace == true ? swipeResult?.document : spaceAfterEmoji
        let pendingSpace = pending.map { snapshot in before.map(snapshot.matches) == true } ?? false
        spaceAfterEmoji = nil
        swipeResult = nil
        let separate = pendingSpace && (ch.first?.isLetter == true || ch.first?.isNumber == true)
        if punctuation { capitalizeStandaloneI() }
        let output = adjustment?.insert ?? (separate ? " " + ch : ch)
        let leadingSpace = output.hasPrefix(" ")
        let literal = leadingSpace ? String(output.dropFirst()) : output
        // Ordinary letters never read the snippet setting or request extra host context.
        let priorSnippet = typedSnippet
        let trackSnippet = !privateTyping && !leadingSpace && (ch == ";" || priorSnippet != nil)
        let insertionDocument = trackSnippet ? currentDocument : nil
        let prior = typedToken
        let trackWord = ((automaticCorrection || personalizingTaps || learningWords) && target?.allowsSwipeTyping == true && target?.allowsSpellingCorrections == true)
            || (!privateTyping && target?.allowsQuickText == true)
        let wordDocument = trackWord ? before.map {
            leadingSpace ? $0.afterInserting(" ", revision: $0.revision) : $0
        } : nil
        target?.insertText(output)
        if let wordDocument, let target {
            typedToken = TypedToken.recording(literal, before: wordDocument, revision: target.documentRevision,
                                              previous: prior, context: typedContext,
                                              evidence: personalizingTaps ? evidence : nil)
        } else {
            typedToken = nil
        }
        typedContext = nil
        if punctuation, smartPunctuation { typedPunctuation = currentDocument }
        lastSpace = nil
        if let insertionDocument, !insertionDocument.hasSelection, let target, target.allowsSwipeTyping {
            let startsAtBoundary = insertionDocument.before.isEmpty || insertionDocument.before.last?.isWhitespace == true
            let isTriggerCharacter = ch.unicodeScalars.allSatisfy {
                CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-"
            }
            if ch == ";", startsAtBoundary, dictation.typedSnippetsEnabled {
                typedSnippet = (";", insertionDocument.afterInserting(ch, revision: target.documentRevision))
            } else if isTriggerCharacter, let priorSnippet,
                      priorSnippet.document.sameInsertionPoint(as: insertionDocument),
                      priorSnippet.literal.count < 80 {
                typedSnippet = (priorSnippet.literal + ch,
                                insertionDocument.afterInserting(ch, revision: target.documentRevision))
            } else {
                typedSnippet = nil
            }
        } else {
            typedSnippet = nil
        }
        shift.consumedByCharacter()
        refreshAfterEdit()
    }

    /// Only adjust a separator we inserted. Never trim pasted or selected text.
    private func punctuationEdit(for key: String, in document: KeyboardDocument?) -> SmartPunctuation.Edit? {
        guard smartPunctuation, let document, !document.hasSelection, let target,
              target.allowsSwipeTyping, target.allowsSpellingCorrections,
              lastSpace?.document.sameInsertionPoint(as: document) == true
                || typedPunctuation?.sameInsertionPoint(as: document) == true,
              let before = target.textBeforeCursor else { return nil }
        return SmartPunctuation.edit(before: before, after: document.after, inserting: key,
            capitalize: autoCapitalize && target.autocapitalization == .sentences)
    }

    private func tapReturn() {
        guard let target else { return }
        let marker = listMarker
        acceptPending()
        clearUndo()
        keyClick()
        forgetTap()
        automaticSpace = nil
        lastSpace = nil
        swipeResult = nil
        typedSnippet = nil
        defer { refreshAfterEdit() }
        guard continueLists, target.returnKeyLabel == "return", target.allowsSwipeTyping,
              target.allowsSpellingCorrections, let doc = currentDocument, !doc.hasSelection,
              doc.after.isEmpty || doc.after.first?.isNewline == true,
              let before = target.textBeforeCursor else { target.insertText("\n"); return }
        let line = String(before.reversed().prefix { !$0.isNewline }.reversed())
        if marker?.sameInsertionPoint(as: doc) == true, SmartFormatting.emptyListMarker(line) {
            for _ in line { target.deleteBackward() }
            return
        }
        guard let next = SmartFormatting.nextListPrefix(for: line) else {
            target.insertText("\n")
            return
        }
        let insertion = "\n" + next
        target.insertText(insertion)
        let post = doc.afterInserting(insertion, revision: target.documentRevision)
        listMarker = post
        offerUndo(CorrectionUndo(receipt: .init(post), remove: next, restore: "", backspaceRestore: ""))
        plane = .letters
    }

    private func tapShift() {
        keyClick()
        let now = Date()
        shift.tapped(withinDoubleTapWindow: now.timeIntervalSince(lastShiftTap) < 0.35)
        shiftIsAutomatic = false
        lastShiftTap = now
    }

    private func capitalizeStandaloneI() {
        guard autoCapitalize, let target, !target.hasSelection, target.autocapitalization != .none,
              TypingBehavior.shouldCapitalizeStandaloneI(before: target.textBeforeCursor) else { return }
        target.deleteBackward()
        target.insertText("I")
    }

    private func tapSpace() {
        guard let target else { return }
        typedPunctuation = nil
        clearUndo()
        keyClick()
        automaticSpace = nil
        if expandQuickText(boundary: " ") { return }
        if expandTypedSnippet() { return }
        let literal = ((automaticCorrection && sentenceCorrections) || learningWords) && target.allowsSpellingCorrections
            && target.allowsSwipeTyping ? typedToken : nil
        if correctTappedWord(boundary: " ") { return }
        acceptPending()
        swipeResult = nil
        spaceAfterEmoji = nil
        let now = ProcessInfo.processInfo.systemUptime
        capitalizeStandaloneI()
        let document = currentDocument
        if doubleSpacePeriod, target.autocapitalization == .sentences,
           let lastSpace, let document, lastSpace.document.matches(document),
           TypingBehavior.completesSentence(before: document.before, secondsSincePreviousSpace: now - lastSpace.at) {
            target.deleteBackward()
            target.insertText(". ")
            self.lastSpace = nil
        } else {
            let before = literal == nil ? nil : target.textBeforeCursor
            target.insertText(" ")
            if let literal, let document {
                typedContext = TypedContext(token: literal, at: document, before: before,
                                            revision: target.documentRevision)
            }
            lastSpace = document.map { (now, $0.afterInserting(" ", revision: target.documentRevision)) }
        }
        if plane != .letters { plane = .letters }
        refreshAfterEdit()
    }

    private func expandQuickText(boundary: String) -> Bool {
        guard !privateTyping, let target, target.allowsQuickText, !target.hasSelection,
              let token = typedToken, let document = currentDocument,
              let before = target.textBeforeCursor, token.matches(document, beforeCursor: before),
              let match = dictation.quickText(in: before + boundary) else { return false }
        let combined = (before + boundary) as NSString
        guard NSMaxRange(match.range) == combined.length else { return false }
        let original = combined.substring(with: match.range)
        guard original == token.literal + boundary else { return false }
        forgetTap()
        typedSnippet = nil
        swipeResult = nil
        spaceAfterEmoji = nil
        for _ in token.literal { target.deleteBackward() }
        target.insertText(match.replacement)
        let preceding = String(before.dropLast(token.literal.count))
        let projected = KeyboardDocument(id: document.id, revision: target.documentRevision,
                                         before: preceding + match.replacement, after: document.after,
                                         hasSelection: false)
        rewriteUndo = (original, match.replacement, projected)
        refreshAfterEdit()
        return true
    }

    private func expandTypedSnippet() -> Bool {
        defer { typedSnippet = nil }
        guard !privateTyping, let target, target.allowsSwipeTyping, !target.hasSelection,
              let document = currentDocument, let before = target.textBeforeCursor,
              let typedSnippet, typedSnippet.document.sameInsertionPoint(as: document),
              before.hasSuffix(typedSnippet.literal),
              let match = dictation.typedSnippet(in: before + " ") else { return false }
        let combined = (before + " ") as NSString
        guard NSMaxRange(match.range) == combined.length else { return false }
        let original = combined.substring(with: match.range)
        let typed = String(original.dropLast())
        guard typed == typedSnippet.literal, !typed.isEmpty, before.hasSuffix(typed) else { return false }
        forgetTap()
        swipeResult = nil
        spaceAfterEmoji = nil
        for _ in typed { target.deleteBackward() }
        target.insertText(match.replacement)
        let preceding = String(before.dropLast(typed.count))
        let projected = KeyboardDocument(id: document.id, revision: target.documentRevision,
                                         before: preceding + match.replacement, after: document.after,
                                         hasSelection: false)
        rewriteUndo = (original, match.replacement, projected)
        refreshAfterEdit()
        return true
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
        if reverseCorrection(backspace: true) { return }
        let token = typedToken
        let prior = token == nil ? nil : currentDocument
        typedSnippet = nil
        forgetTap()
        automaticSpace = nil
        let previousSwipe = swipeResult
        swipeResult = nil
        clearUndo()
        keyClick()
        if deleteSwipeWord, let previousSwipe, !previousSwipe.insertion.isEmpty,
           let currentDocument, previousSwipe.document.matches(currentDocument),
           target?.textBeforeCursor?.hasSuffix(previousSwipe.insertion) == true {
            for _ in previousSwipe.insertion { target?.deleteBackward() }
        } else {
            target?.deleteBackward()
            if let token, let prior, let current = currentDocument {
                typedToken = token.removingLast(at: prior, result: current)
            }
        }
        guard !showingEmoji else { return }
        refreshAfterEdit()
    }

    private func deleteWordBackward() {
        forgetTap()
        typedSnippet = nil
        guard let target else { return }
        let reversed = (target.textBeforeCursor ?? "").reversed()
        let spaces = reversed.prefix(while: \.isWhitespace).count
        let word = reversed.dropFirst(spaces).prefix { !$0.isWhitespace }.count
        for _ in 0..<max(1, spaces + word) {
            target.deleteBackward()
        }
        refreshAfterEdit()
    }

    private func recomputeAutomaticShift() {
        recomputeAutomaticShift(before: target?.textBeforeCursor)
    }

    private func recomputeAutomaticShift(before: String?) {
        guard plane == .letters, shift != .locked else { return }
        if shift == .oneShot && !shiftIsAutomatic { return }
        let should = autoCapitalize && TypingBehavior.shouldCapitalizeNext(
            before: before,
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

    private var predictionCorrections: [SwipeLearning.Record] {
        learnSwipeCorrections && !privateTyping ? swipeLearning.corrections : []
    }

    private func nextPredictions(_ before: String, forDecoder: Bool = false) -> [String] {
        KeyboardPredictions.nextWords(
            before: before, capitalized: !forDecoder && shift != .off,
            locked: !forDecoder && shift == .locked, corrections: predictionCorrections,
            phrases: !forDecoder && phraseSuggestions, enabled: predictWords,
            learned: !forDecoder && learningWords && predictWords
                ? learned.suggestions(before: before, prefix: "", phrases: phraseSuggestions) : []
        )
    }

    /// Share one proxy read across shift, word boundaries and the suggestion
    /// snapshot. Keep the full context local to this call.
    private func refreshAfterEdit() {
        guard let target, target.canInsert else {
            suggestions = nil
            return
        }
        let before = target.textBeforeCursor
        recomputeAutomaticShift(before: before)
        guard predictWords || suggestEmoji, target.allowsSwipeTyping, !target.hasSelection,
              let id = target.documentID else {
            suggestions = nil
            return
        }
        let document = KeyboardDocument(id: id, revision: target.documentRevision,
                                        before: before, after: target.textAfterCursor, hasSelection: false)
        guard let word = KeyboardPredictions.prefix(before: before, after: document.after) else {
            let atBoundary = document.before.isEmpty || document.before.last?.isWhitespace == true
            guard atBoundary, document.after.isEmpty || document.after.first?.isWhitespace == true else {
                suggestions = nil
                return
            }
            let words = nextPredictions(document.before)
            suggestions = WordSuggestions(document: document, originalWord: "", words: words)
            return
        }
        guard predictWords else {
            suggestions = WordSuggestions(document: document, originalWord: word, words: [])
            return
        }
        let protected = protection(for: word)
        let words = KeyboardPredictions.suggestionWords(
            for: word,
            before: document.before,
            capitalized: word.first?.isUppercase == true,
            vocabulary: privateTyping ? [] : dictation.swipeWords,
            corrections: predictionCorrections,
            protected: protected,
            correctionsForPrefix: {
                guard target.allowsSpellingCorrections, let before else { return [] }
                return spelling.ranking(for: word, before: before, document: document,
                                        privateTyping: privateTyping, protected: protected, level: correctionLevel)?.words ?? []
            },
            guesses: { target.allowsSpellingCorrections ? spelling.spellingGuesses(word) : [] },
            completions: { spelling.systemCompletions(word) },
            learned: learningWords ? learned.suggestions(before: document.before, prefix: word,
                                                         phrases: phraseSuggestions) : [],
            phrases: phraseSuggestions
        )
        suggestions = WordSuggestions(document: document, originalWord: word, words: words)
    }

    private func acceptSuggestion(_ word: String) {
        guard predictWords, let target, let suggestions, let current = currentDocument,
              target.allowsSwipeTyping, suggestions.document.matches(current),
              suggestions.words.contains(word),
              suggestions.originalWord.isEmpty ||
                  KeyboardPredictions.prefix(before: target.textBeforeCursor, after: current.after) == suggestions.originalWord
        else {
            self.suggestions = nil
            return
        }
        clearUndo()
        acceptPending()
        forgetTap()
        for _ in suggestions.originalWord { target.deleteBackward() }
        let afterSwipe = swipeResult?.expectsSpace == true && swipeResult?.document.matches(current) == true
        let insertion = TypingBehavior.suggestionInsertion(word, after: current.after)
        let text = afterSwipe ? " " + insertion : insertion
        target.insertText(text)
        automaticSpace = text.last == " " ? currentDocument.map(KeyboardEditReceipt.init) : nil
        if (!suggestions.originalWord.isEmpty || word.contains(" ")),
           let post = currentDocument, post.before.hasSuffix(text) {
            if learnFromUndo, canPersonalizeTyping, !correctionPreferences.isEmpty,
               correctionPreferences.accept(typed: suggestions.originalWord, replacement: word) {
                correctionPreferences.saveLocal()
            }
            offerUndo(CorrectionUndo(receipt: KeyboardEditReceipt(post), remove: text,
                                     restore: suggestions.originalWord))
        }
        swipeResult = nil
        lastSpace = nil
        shift.consumedByCharacter()
        refreshAfterEdit()
    }

    // MARK: - Emoji suggestions

    private var emojiDocument: KeyboardDocument? {
        guard suggestEmoji, !showingEmoji, dictation.phase == .warmIdle,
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
        let glyph = entry.glyph(tone: emojiTone)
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
              emojiDocument == document,
              let edit = emojiIndex?.replacement(glyph, from: document, at: current,
                                                 beforeCursor: target.textBeforeCursor) else { return }
        clearUndo()
        lastSpace = nil
        keyClick()
        forgetTap()
        automaticSpace = nil
        for _ in edit.trigger { target.deleteBackward() }
        target.insertText(edit.text)
        spaceAfterEmoji = edit.text.last == " " ? nil : currentDocument
        if !privateTyping { EmojiRecents.record(glyph) }
        shift.consumedByCharacter()
        recomputeAutomaticShift()
    }

    // MARK: - Swipe Typing

    private var canUseSwipeResults: Bool {
        switch dictation.phase {
        case .warmIdle, .failed: return true
        case .recording, .processing, .ready: return false
        }
    }

    private var currentDocument: KeyboardDocument? {
        guard let target, target.canInsert, let id = target.documentID else { return nil }
        return KeyboardDocument(id: id, revision: target.documentRevision,
                                before: target.textBeforeCursor, after: target.textAfterCursor,
                                hasSelection: target.hasSelection)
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

    /// Build both coordinate tables with the visible grid. The touch surface
    /// uses the visible layout. Tap adjustment is independent of swipe calibration.
    private struct SwipeGeometry {
        let pitch: CGSize
        let layout: SwipeCalibration.Layout
        let centers: [CGPoint]
        let adjusted: [CGPoint]

        init(_ grid: KeyboardGrid, landscape: Bool, profile: SwipeCalibration?) {
            pitch = grid.pitch
            layout = landscape ? .landscape : .portrait
            let points = "abcdefghijklmnopqrstuvwxyz".compactMap { key in
                grid.letters[String(key)].map {
                    CGPoint(x: $0.midX / grid.pitch.width, y: $0.midY / grid.pitch.height)
                }
            }
            centers = points
            adjusted = profile?.adjustedCenters(points, layout: layout) ?? points
        }
    }

    private var calibrating: Bool { adaptiveSwipe && !privateTyping }

    /// Retire only the token leaving the correction window. Deleting a swipe,
    /// losing the cursor, switching fields or cancelling a gesture learns nothing.
    private func acceptPending(keepingLatest: Bool = false) {
        guard calibrating, learnAccepted, let last = swipeResult, !last.insertion.isEmpty,
              let current = currentDocument, last.document.matches(current),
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
        guard canUseSwipeResults, swipeTypingEnabled, target?.allowsSwipeTyping == true,
              let current = currentDocument else { return }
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
                          canUseSwipeResults, swipeTypingEnabled, plane == .letters,
                          let live = currentDocument, let result = swipeResult else { return }
                    if ContinuousClock.now > deadline { break }
                    if document.sameInsertionPoint(as: live), result.document.matches(live),
                       result.document.sameInsertionPoint(as: document) {
                        finishSwipe(points, grid: grid, document: live)
                        return
                    }
                    // The text callback can reach the controller one render
                    // before the view observes hostRevision. Validate it here too.
                    var acknowledged = result
                    if document.sameInsertionPoint(as: live),
                       acknowledged.acknowledgeInsertion(at: live, textRevision: dictation.hostTextRevision) {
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
        decodeSwipe(points, grid: grid, at: current, awaitingHost: false)
    }

    private func decodeSwipe(_ points: [CGPoint], grid: SwipeGeometry, at current: KeyboardDocument,
                             awaitingHost: Bool) {
        let path = points.map { CGPoint(x: $0.x / grid.pitch.width, y: $0.y / grid.pitch.height) }
        let followsSwipe = swipeResult?.expectsSpace == true && swipeResult?.document.matches(current) == true
        let context = nextPredictions(current.before + (followsSwipe ? " " : ""), forDecoder: true)
        let rawCandidates = SwipeDecoder.english.candidates(
            for: path, centers: grid.adjusted, personal: privateTyping ? nil : dictation.personalDecoder,
            context: context
        )
        let ranked = predictWords ? SwipeContext.ranked(rawCandidates, before: current.before, after: current.after,
                                                       protected: privateTyping ? [] : dictation.protectedWords) : rawCandidates
        let candidates = swipeLearning.rerank(ranked, enabled: learnSwipeCorrections && !privateTyping)
        guard !candidates.isEmpty else {
            // Clear stale alternatives, but retain the last inserted word for
            // spacing and correction if the user retries the unrecognized path.
            if var previous = swipeResult, previous.document.matches(current), !previous.insertion.isEmpty {
                previous.missed = true
                swipeResult = previous
            } else {
                swipeResult = SwipeResult(document: current, choices: [], missed: true)
            }
            return
        }
        let mode = autoCapitalize ? target?.autocapitalization : nil
        let words = candidates.map { item in
            if shift == .locked || mode == .allCharacters { return item.word.uppercased() }
            if shift == .oneShot || mode == .words {
                return item.word.prefix(1).uppercased() + item.word.dropFirst()
            }
            return item.word
        }
        suggestions = nil
        var result = SwipeResult(document: current, choices: words, preceding: swipeResult,
                                 beforeCursor: current.before)
        if awaitingHost {
            result.holdForHost()
        } else if autoInsertSwipe, let first = words.first,
           let edit = result.select(first, at: current, beforeCursor: current.before) {
            guard let target, target.allowsSwipeTyping, currentDocument?.matches(current) == true else { return }
            acceptPending(keepingLatest: result.previousWord != nil)
            if calibrating {
                result.latestEvidence = SwipeEvidence(path: path, centers: grid.centers, layout: grid.layout,
                                                      candidates: rawCandidates, inserted: first, passive: learnAccepted)
            }
            let contextual = predictWords && correctPreviousSwipe && target.allowsSpellingCorrections
            if contextual, candidates.first?.word == ranked.first?.word, shift != .locked {
                result.allowContextReview(candidates)
            }
            if contextual, candidates.first?.usedRecovery == false,
               let change = result.contextualEdit(at: current, beforeCursor: target.textBeforeCursor,
                                                  protected: privateTyping ? [] : dictation.protectedWords) {
                applySwipe(change.edit, to: &result)
                var undo = change.undo
                undo.receipt = KeyboardEditReceipt(result.document)
                offerUndo(undo)
            } else {
                applySwipe(edit, to: &result)
            }
        } else if calibrating {
            result.latestEvidence = SwipeEvidence(path: path, centers: grid.centers, layout: grid.layout,
                                                  candidates: rawCandidates, inserted: nil, passive: false)
        }
        swipeResult = result
    }

    private func chooseSwipeWord(_ word: String) {
        guard canUseSwipeResults, swipeTypingEnabled, let target, target.allowsSwipeTyping,
              var result = swipeResult, let current = currentDocument else {
            swipeResult = nil
            return
        }
        if result.awaitingHost && !result.document.matches(current) {
            // A premature tap cannot discard the alternatives or mutate stale text.
            guard result.acknowledgeInsertion(at: current, textRevision: dictation.hostTextRevision) else { return }
        }
        let beforeChoice = result
        guard let edit = result.select(word, at: current, beforeCursor: target.textBeforeCursor) else {
            swipeResult = nil
            return
        }
        applySwipe(edit, to: &result)
        swipeResult = result
        guard let prior = edit.replacing else {
            if calibrating && learnAccepted, let evidence = beforeChoice.selectedEvidence,
               evidence.apply(to: &calibration, correction: word, weight: 1) { calibration.saveLocal() }
            return
        }
        var undo = CorrectionUndo(receipt: KeyboardEditReceipt(result.document),
                                  remove: edit.insert, restore: edit.remove, previous: beforeChoice)
        if learnSwipeCorrections && !privateTyping {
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

    private func applySwipe(_ edit: SwipeResult.Edit, to result: inout SwipeResult) {
        guard let target else { return }
        clearUndo()
        forgetTap()
        automaticSpace = nil
        spaceAfterEmoji = nil
        keyClick()
        for _ in edit.remove { target.deleteBackward() }
        target.insertText(edit.insert)
        result.didInsert(revision: target.documentRevision)
        shift.consumedByCharacter()
        recomputeAutomaticShift(before: result.document.before)
        offerNextWord(after: result)
    }

    private func offerNextWord(after result: SwipeResult) {
        suggestions = nil
        if predictWords, result.expectsSpace, result.document.after.isEmpty {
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
        lastDictation = (formatted, document.afterInserting(formatted, revision: target.documentRevision))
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
        rewriteUndo = nil
        dismissCorrection()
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
        refreshAfterEdit()
    }
}
#endif
