import Foundation

/// A single keyboard edit can be acknowledged by the host once. Selection
/// events and even identical text in another field invalidate the edit.
struct KeyboardEditReceipt {
    private(set) var document: KeyboardDocument
    private var acknowledged = false

    init(_ document: KeyboardDocument) { self.document = document }

    mutating func reconcile(_ current: KeyboardDocument, textRevision: Int?) -> Bool {
        if document.matches(current) { return true }
        guard !acknowledged, current.revision == document.revision &+ 1,
              textRevision == current.revision, document.sameInsertionPoint(as: current) else { return false }
        acknowledged = true
        document = current
        return true
    }
}

/// A sentence edit may include two untouched words needed to prove intent.
/// Only its changed word participates in Undo learning.
struct TypedCorrection {
    let edit: TapCorrection.Decision
    var pair: TapCorrection.Decision {
        let original = edit.typed.split(separator: " ")
        let replacement = edit.replacement.split(separator: " ")
        var start = 0
        while start < min(original.count, replacement.count),
              original[start] == replacement[start] { start += 1 }
        var end = 0
        while end < min(original.count, replacement.count) - start,
              original[original.count - 1 - end] == replacement[replacement.count - 1 - end] { end += 1 }
        guard start < original.count, start < replacement.count else { return edit }
        return .init(typed: original[start..<(original.count - end)].joined(separator: " "),
                     replacement: replacement[start..<(replacement.count - end)].joined(separator: " "))
    }

    init?(token: TypedToken, before: String, after: String, boundary: String,
          sentence: Bool, protected: Set<String>, preferences: CorrectionPreferences?,
          level: CorrectionLevel = .balanced, ranking: @autoclosure () -> TapCorrection.Ranking?) {
        guard before.hasSuffix(token.literal), after.first != boundary.first else { return nil }
        if sentence, !token.preceding.isEmpty,
           let contextual = SentenceCorrection.completed(tokens: token.preceding + [token.literal],
               before: String(before.suffix(160)), after: after, boundary: boundary, personalWords: protected) {
            edit = contextual
        } else if sentence, level != .conservative,
                  let prior = token.preceding.last, let split = token.previousSplit,
                  let revised = SentenceCorrection.confirmSplit(prior, as: split, next: token.literal,
                      before: before, after: after, boundary: boundary, personalWords: protected) {
            edit = revised
        } else {
            guard let result = ranking(), result.confident, let first = result.words.first else { return nil }
            edit = .init(typed: token.literal, replacement: first)
        }
        if let preferences, !preferences.isEmpty,
           preferences.suppresses(typed: pair.typed, replacement: pair.replacement) { return nil }
    }
}

struct CorrectionUndo {
    var receipt: KeyboardEditReceipt
    let remove: String
    let restore: String
    /// Only automatic typed corrections supply a pair. Manual choices, dictation,
    /// Quick Text and swipes must never count as a rejected correction.
    var automaticPair: TapCorrection.Decision?
    /// The separate arrow restores the original including its delimiter.
    /// Backspace puts the user immediately after the original word.
    var backspaceRestore: String?
    var previous: SwipeResult?
    var calibration: SwipeCalibration?
    var learning: SwipeLearning?
    var expires = ProcessInfo.processInfo.systemUptime + 6

    func isValid(at current: KeyboardDocument, beforeCursor: String?,
                 now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        now < expires && !remove.isEmpty && receipt.document.matches(current)
            && beforeCursor?.hasSuffix(remove) == true
    }
}

/// Only per-key residuals survive the lift. No path, timestamp, or document
/// context goes into the profile. Candidates are indexed by their visible word.
struct SwipeEvidence {
    typealias Anchor = SwipeCalibration.Anchor
    let layout: SwipeCalibration.Layout
    private let offsets: [String: [Anchor]]
    private let accepted: String?

    init?(path: [CGPoint], centers: [CGPoint], layout: SwipeCalibration.Layout,
          candidates: [SwipeDecoder.Candidate], inserted: String?, passive: Bool) {
        guard let best = candidates.first, best.isCalibrationEligible else { return nil }
        var offsets = [String: [Anchor]]()
        for item in candidates where item.isCalibrationEligible {
            let word = item.word.lowercased()
            offsets[word] = SwipeCalibration.anchors(path: path, word: word, centers: centers)
        }
        guard !offsets.isEmpty else { return nil }
        self.layout = layout
        self.offsets = offsets
        let gap = candidates.dropFirst().first.map { $0.score - best.score } ?? 1
        accepted = passive && inserted?.lowercased() == best.word.lowercased()
            && best.score <= 0.45 && gap.isFinite && gap >= 0.20
            ? best.word.lowercased() : nil
    }

    @discardableResult
    func apply(to profile: inout SwipeCalibration, correction: String? = nil, weight: Int? = nil) -> Bool {
        guard let word = correction?.lowercased() ?? accepted, let anchors = offsets[word] else { return false }
        return profile.observe(anchors: anchors, layout: layout, weight: weight ?? (correction == nil ? 1 : 4))
    }
}
