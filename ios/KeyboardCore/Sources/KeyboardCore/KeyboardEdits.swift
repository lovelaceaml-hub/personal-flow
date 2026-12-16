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

struct CorrectionUndo {
    var receipt: KeyboardEditReceipt
    let remove: String
    let restore: String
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
        guard let best = candidates.first, best.isCalibrationEligible(scoreMargin: 0) else { return nil }
        var offsets = [String: [Anchor]]()
        for item in candidates where item.isCalibrationEligible(scoreMargin: 0) {
            let word = item.word.lowercased()
            offsets[word] = SwipeCalibration.anchors(path: path, word: word, centers: centers)
        }
        guard !offsets.isEmpty else { return nil }
        self.layout = layout
        self.offsets = offsets
        let gap = candidates.dropFirst().first.map { $0.score - best.score } ?? 1
        accepted = passive && inserted?.lowercased() == best.word.lowercased()
            && best.score <= 0.45 && gap >= 0.20 && best.isCalibrationEligible(scoreMargin: gap)
            ? best.word.lowercased() : nil
    }

    @discardableResult
    func apply(to profile: inout SwipeCalibration, correction: String? = nil, weight: Int? = nil) -> Bool {
        guard let word = correction?.lowercased() ?? accepted, let anchors = offsets[word] else { return false }
        return profile.observe(anchors: anchors, layout: layout, weight: weight ?? (correction == nil ? 1 : 4))
    }
}
