#if canImport(UIKit)
import SwiftUI

/// Shared defaults for the live keyboard and its settings, with stable migration keys.
struct KeyboardPreferences: DynamicProperty {
    @AppStorage("learnFromUndo") var learnFromUndo = true
    /// The style whose result was put in last. It comes first in the row after Clean up.
    @AppStorage("lastRewriteStyle") var lastRewriteStyle = ""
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
#endif
