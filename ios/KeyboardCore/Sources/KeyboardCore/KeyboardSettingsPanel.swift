#if canImport(UIKit)
import SwiftUI
import UIKit
import PersonalFlowContracts

/// Shared defaults for the live keyboard and its settings, with stable migration keys.
struct KeyboardPreferences: DynamicProperty {
    @AppStorage("learnFromUndo") var learnFromUndo = true
    @AppStorage("personalizeTaps") var personalizeTaps = true
    @AppStorage("sentenceCorrections") var sentenceCorrections = true
    @AppStorage("suggestEmoji") var suggestEmoji = true
    @AppStorage("emojiTone") var emojiTone = 0
    @AppStorage("swipeTypingEnabled") var swipeTypingEnabled = true
    @AppStorage("predictWords") var predictWords = true
    @AppStorage("autoInsertSwipe") var autoInsertSwipe = true
    @AppStorage("deleteSwipeWord") var deleteSwipeWord = true
    @AppStorage("privateTyping") var privateTyping = false
    @AppStorage("adaptiveSwipe") var adaptiveSwipe = true
    @AppStorage("learnAccepted") var learnAccepted = true
    @AppStorage("correctPreviousSwipe") var correctPreviousSwipe = true
    @AppStorage("automaticCorrection") var automaticCorrection = true
    @AppStorage("correctionUndoEnabled") var correctionUndoEnabled = true
    @AppStorage("keyboardHaptics") var keyboardHaptics = false
    @AppStorage("phraseSuggestions") var phraseSuggestions = true
    @AppStorage("correctionLevel") var correctionLevel: CorrectionLevel = .balanced
    @AppStorage("smartPunctuation") var smartPunctuation = true
    @AppStorage("continueLists") var continueLists = true
    @AppStorage("learnFrequentWords") var learnFrequentWords = false
    @AppStorage("keyboardAlignment") var keyboardAlignment = 0
    /// Apple's Full or Split keyboard on iPhone Duo, open and on its side. Full until Split is chosen.
    @AppStorage(KeyboardArrangement.splitKey) var splitKeyboard = false
    @AppStorage("autoCapitalize") var autoCapitalize = true
    @AppStorage("doubleSpacePeriod") var doubleSpacePeriod = true
    @AppStorage("learnSwipeCorrections") var learnSwipeCorrections = false
}

/// Panel-local disclosures never invalidate the letter grid or retain a host document.
struct KeyboardSettingsPanel: View {
    let dictation: KeyboardDictation
    weak var target: (any KeyboardTextTarget)?
    @Binding var settingsPage: SettingsPage?
    @Binding var swipeResult: SwipeResult?
    @Binding var calibration: SwipeCalibration
    @Binding var swipeLearning: SwipeLearning
    let canRewrite: Bool
    let openRewrite: () -> Void
    let close: () -> Void
    let resetInput: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.keyboardArrangement) private var arrangement
    private var preferences = KeyboardPreferences()
    private var adaptation: KeyboardLearning { dictation.adaptation }
    @State private var resettingTyping = false
    @State private var showingLearned = false
    @State private var clearingLearned = false
    @State private var dictionaryChangeFailed = false
    @State private var resettingCalibration = false
    @State private var reviewingLearning = false
    @State private var confirmClearing = false

    private var dictationTeal: Color { KeyboardPalette.teal }
    private var settingsAccent: Color { KeyboardPalette.accent(scheme) }

    enum SettingsPage: String, CaseIterable {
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

    var body: some View {
        if arrangement == .standard { panel } else { openPanel }
    }

    /// The categories stay on the left and the chosen one is on the right.
    private var openPanel: some View {
        let page = settingsPage ?? .typing
        return VStack(spacing: 0) {
            FoldSides(.panel) {
                HStack(spacing: 0) {
                    globe
                    Text("Keyboard settings").font(.headline).lineLimit(1).minimumScaleFactor(0.75)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.leading, 4)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    appLink
                    doneButton
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if let hint = dictation.appLaunch.hint {
                FoldSides(.panel) {
                    KeyboardLaunchHint(message: hint, dismiss: dictation.appLaunch.reset)
                    Color.clear.frame(height: 1)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            FoldSides(.panel) {
                openColumn(nil).id("categories")
                openColumn(page).id(page)
            }
        }
        .tint(settingsAccent)
    }

    private func openColumn(_ page: SettingsPage?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let page { pageTitle(page) }
                settingsContents(for: page)
            }
            .font(.subheadline)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
        }
    }

    private func pageTitle(_ page: SettingsPage) -> some View {
        Text(page.rawValue)
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
            .padding(.horizontal, 4)
    }

    @ViewBuilder
    private var globe: some View {
        if target?.needsGlobeKey == true {
            KeyboardGlobe(controller: target as? UIInputViewController,
                          fallback: { target?.advanceToNextInputMode() })
                .frame(width: 44, height: 44)
        }
    }

    private var appLink: some View {
        KeyboardAppLink(dictation: dictation)
            .fixedSize(horizontal: true, vertical: false)
            .layoutPriority(1)
    }

    private var doneButton: some View {
        Button {
            close()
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

    private var panel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                globe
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
                if settingsPage == nil { appLink }
                doneButton
            }
            .padding(.horizontal, 10)
            Divider()
            if let hint = dictation.appLaunch.hint {
                KeyboardLaunchHint(message: hint, dismiss: dictation.appLaunch.reset)
                Divider()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let page = settingsPage {
                        pageTitle(page)
                    } else if dynamicTypeSize.isAccessibilitySize {
                        Text("Keyboard settings")
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.horizontal, 4)
                    }
                    settingsContents(for: settingsPage)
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
    private func settingsContents(for page: SettingsPage?) -> some View {
        switch page {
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
                    Label("Edit message", systemImage: "text.badge.star")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .disabled(!canRewrite)
            }
            settingsCategories
        case .typing:
            settingsCard {
                settingsToggle("Predictive text", isOn: preferences.$predictWords)
                if preferences.predictWords {
                    Divider()
                    settingsToggle("Phrase suggestions", isOn: preferences.$phraseSuggestions)
                }
                Divider()
                settingsToggle("Emoji suggestions", isOn: preferences.$suggestEmoji)
            }
            settingsCard {
                settingsToggle("Automatic typo correction", isOn: preferences.$automaticCorrection)
                if preferences.automaticCorrection {
                    Divider()
                    settingsPickerRow("Correction level", value: preferences.correctionLevel.rawValue.capitalized) {
                        Picker("Correction level", selection: preferences.$correctionLevel) {
                            ForEach(CorrectionLevel.allCases, id: \.self) { level in
                                Text(level.rawValue.capitalized).tag(level)
                            }
                        }
                    }
                    Divider()
                    settingsToggle("Correct words in context", isOn: preferences.$sentenceCorrections)
                        .accessibilityHint("Corrects words like your and you’re when the next words make the meaning clear.")
                }
                Divider()
                settingsToggle("Correction Undo", isOn: preferences.$correctionUndoEnabled)
                Text("Backspace restores the word you typed. The Undo arrow keeps the space or punctuation too.")
                    .font(.footnote).foregroundStyle(.secondary).padding(.bottom, 10)
                Divider()
                settingsToggle("Auto-capitalization", isOn: preferences.$autoCapitalize)
                Divider()
                settingsToggle("Smart punctuation", isOn: preferences.$smartPunctuation)
                Divider()
                settingsToggle("Continue lists on Return", isOn: preferences.$continueLists)
                Divider()
                settingsToggle("Double-space period", isOn: preferences.$doubleSpacePeriod)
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
                settingsToggle("Swipe to Type", isOn: preferences.$swipeTypingEnabled)
                if preferences.swipeTypingEnabled {
                    Divider()
                    settingsToggle("Auto-insert swipes", isOn: preferences.$autoInsertSwipe)
                        .accessibilityHint("Inserts the best match on lift. Turn off to choose each word.")
                    if preferences.autoInsertSwipe && preferences.predictWords {
                        Divider()
                        settingsToggle("Correct previous swipe", isOn: preferences.$correctPreviousSwipe)
                            .accessibilityHint("Uses the next swipe to resolve a close match. Keeps manual choices.")
                    }
                    Divider()
                    settingsToggle("Delete swipe by word", isOn: preferences.$deleteSwipeWord)
                }
            }
        case .privacy:
            personalizationPanel
        case .layout:
            settingsCard {
                let alignment = preferences.keyboardAlignment < 0 ? "Left" : (preferences.keyboardAlignment > 0 ? "Right" : "Full width")
                settingsPickerRow("One-handed layout", value: alignment) {
                    Picker("One-handed layout", selection: preferences.$keyboardAlignment) {
                        Text("Left").tag(-1)
                        Text("Full width").tag(0)
                        Text("Right").tag(1)
                    }
                }
                if arrangement != .standard {
                    Text("Used when iPhone is closed or upright.")
                        .font(.footnote).foregroundStyle(.secondary).padding(.bottom, 10)
                }
                Divider()
                settingsToggle("Keyboard haptics", isOn: preferences.$keyboardHaptics)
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
        // Only the open screen shows a category beside the page it opened.
        let selected = arrangement != .standard && page == settingsPage ?? .typing
        return Button {
            if selected { return }
            clearSettingsReview()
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
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 13).strokeBorder(settingsAccent, lineWidth: 1.5)
                        .padding(.horizontal, compact ? 0 : -8)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(page.rawValue))
        .accessibilityAddTraits(selected ? .isSelected : [])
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
                settingsToggle("Private typing", isOn: preferences.$privateTyping)
                    .onChange(of: preferences.privateTyping) { _, _ in
                        adaptation.endSession()
                        clearSettingsReview()
                        swipeResult?.dropEvidence()
                        swipeResult?.dismissChoices()
                        resetInput()
                        dictation.refreshSwipeWords(enabled: preferences.swipeTypingEnabled)
                        dictation.refreshDictionary()
                    }
                if preferences.privateTyping {
                    Text("Learning, saved words and emoji recents are paused. Dictation still uses your chosen provider.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 10)
                }
            }
            if !preferences.privateTyping {
                frequentWordSettings
                typingLearningSettings
                settingsCard {
                    settingsToggle("Adaptive swipe calibration", isOn: preferences.$adaptiveSwipe)
                        .onChange(of: preferences.adaptiveSwipe) { _, _ in swipeResult?.dropEvidence() }
                    if preferences.adaptiveSwipe {
                        Divider()
                        settingsToggle("Learn from accepted swipes", isOn: preferences.$learnAccepted)
                            .onChange(of: preferences.learnAccepted) { _, _ in swipeResult?.dropEvidence() }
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
            settingsToggle("Learn frequent words and phrases", isOn: preferences.$learnFrequentWords)
                .onChange(of: preferences.learnFrequentWords) { _, _ in
                    adaptation.endSession()
                    resetInput()
                    showingLearned = false
                    clearingLearned = false
                }
            Text("Save words and short phrases typed at least three times on this iPhone. Turn off to pause learning and suggestions from this list.")
                .font(.footnote).foregroundStyle(.secondary).padding(.bottom, 10)
            let entries = adaptation.vocabulary.entries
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
                                    adaptation.forget(entry)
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
                            adaptation.clearVocabulary()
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
            settingsToggle("Personalize taps", isOn: preferences.$personalizeTaps)
            Text("Adjusts the edges of letter keys as you type. Your keyboard layout stays the same.")
                .font(.footnote).foregroundStyle(.secondary).padding(.bottom, 10)
            Divider()
            settingsToggle("Learn from Undo", isOn: preferences.$learnFromUndo)
            Text("Undo the same correction twice to keep your spelling. Tap the suggestion to accept it again.")
                .font(.footnote).foregroundStyle(.secondary).padding(.bottom, 10)
            Divider()
            if resettingTyping {
                settingsAction("Clear tap and Undo learning", role: .destructive) {
                    resetInput()
                    adaptation.clearAdjustments()
                    resettingTyping = false
                }
                Divider()
                settingsAction("Cancel") { resettingTyping = false }
            } else {
                settingsAction("Reset typing adjustments") { resettingTyping = true }
                    .disabled(adaptation.taps.isEmpty && adaptation.corrections.isEmpty)
            }
        }
    }

    private var learningSettings: some View {
        Group {
            settingsToggle("Learn swipe corrections", isOn: preferences.$learnSwipeCorrections)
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
                        try dictation.addDictionaryWord(word, swipeEnabled: preferences.swipeTypingEnabled)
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
                                try dictation.removeDictionaryEntry(entry, swipeEnabled: preferences.swipeTypingEnabled)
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

    private var dictionaryWord: String? {
        guard !preferences.privateTyping, dictation.canEditDictionary,
              let target, target.allowsSwipeTyping, !target.hasSelection,
              let word = TypingBehavior.suggestionWord(before: target.textBeforeCursor,
                                                       after: target.textAfterCursor),
              KeyboardDictionary.canAdd(word),
              !dictation.dictionaryEntries.contains(where: { $0.word.caseInsensitiveCompare(word) == .orderedSame }) else { return nil }
        return word
    }
}
#endif
