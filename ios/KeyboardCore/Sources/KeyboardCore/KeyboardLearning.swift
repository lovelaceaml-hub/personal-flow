import Foundation
import Observation

/// One keyboard-local owner for persistent typing adjustments. The first accepted
/// sample and explicit changes save immediately. Later samples share a short flush.
@MainActor @Observable
final class KeyboardLearning {
    private(set) var vocabulary: LearnedVocabulary
    private(set) var taps: TapCalibration
    private(set) var corrections: CorrectionPreferences
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var pendingWrite: Task<Void, Never>?
    @ObservationIgnored private var hasSavedWords: Bool
    @ObservationIgnored private var dirtyWords = false
    @ObservationIgnored private var dirtyTaps = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = LearnedVocabulary.loadLocal(defaults: defaults)
        hasSavedWords = !saved.isEmpty
        vocabulary = saved
        taps = TapCalibration.loadLocal(defaults: defaults)
        corrections = CorrectionPreferences.loadLocal(defaults: defaults)
    }

    func observe(_ words: [String]) {
        guard vocabulary.observe(words) else { return }
        dirtyWords = true
        if !hasSavedWords { flush() }
        else { schedule() }
    }

    func observeTaps(_ evidence: [TapCalibration.Evidence]) {
        var updated = taps
        for sample in evidence { updated.observe(sample, intended: sample.letter) }
        guard updated != taps else { return }
        let first = taps.isEmpty
        taps = updated
        dirtyTaps = true
        if first { flush() } else { schedule() }
    }

    private func schedule() {
        guard pendingWrite == nil else { return }
        pendingWrite = Task { @MainActor in // Also when the keyboard has gone by then.
            do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
            self.flush()
        }
    }

    func flush() {
        pendingWrite?.cancel()
        pendingWrite = nil
        if dirtyTaps { taps.saveLocal(defaults: defaults) }
        if dirtyWords {
            vocabulary.saveLocal(defaults: defaults)
            hasSavedWords = !vocabulary.entries.isEmpty
        }
        dirtyTaps = false
        dirtyWords = false
    }

    func endSession() {
        vocabulary.discardPending()
        flush()
    }

    func forget(_ entry: String) {
        vocabulary.forget(entry)
        dirtyWords = true
        flush()
    }

    func clearVocabulary() {
        vocabulary.clear()
        dirtyWords = true
        flush()
    }

    func clearAdjustments() {
        taps.clear()
        corrections.clear()
        dirtyTaps = true
        corrections.saveLocal(defaults: defaults)
        flush()
    }

    /// One rejection is enough until the keyboard closes. `remember` also
    /// counts it toward the saved list.
    func reject(_ pair: TapCorrection.Decision, remember: Bool) {
        corrections.rejectForSession(typed: pair.typed, replacement: pair.replacement)
        guard remember else { return }
        corrections.recordUndo(typed: pair.typed, replacement: pair.replacement)
        corrections.saveLocal(defaults: defaults)
    }

    func accept(_ original: String, as replacement: String, remember: Bool) {
        guard !corrections.isEmpty,
              corrections.accept(typed: original, replacement: replacement, remember: remember) else { return }
        corrections.saveLocal(defaults: defaults)
    }
}
