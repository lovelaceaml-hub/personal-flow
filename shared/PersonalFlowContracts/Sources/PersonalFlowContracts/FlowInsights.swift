import Foundation

public struct FlowInsightDay: Identifiable, Sendable {
    public var id: Date { date }
    public let date: Date
    public internal(set) var dictations = 0
    public internal(set) var words = 0
}

public struct FlowInsightGroup: Identifiable, Sendable {
    public var id: String { name }
    public let name: String
    public let count: Int
}

public struct FlowInsights: Sendable {
    public internal(set) var days: [FlowInsightDay] = []
    public internal(set) var dictations = 0
    public internal(set) var words = 0
    public internal(set) var edits = 0
    public internal(set) var notes = 0
    public internal(set) var failures = 0
    public internal(set) var uncertain = 0
    public internal(set) var guarded = 0
    public internal(set) var skippedPolish = 0
    public internal(set) var speechMS = 0
    public internal(set) var timedWords = 0
    public internal(set) var processingMS = 0
    public internal(set) var timedRequests = 0
    public internal(set) var streak = 0
    public internal(set) var sources: [FlowInsightGroup] = []
    public internal(set) var apps: [FlowInsightGroup] = []
    public var speechWPM: Int? {
        guard speechMS > 0, timedWords > 0 else { return nil }
        return Int((Double(timedWords) * 60_000 / Double(speechMS)).rounded())
    }
    public var averageProcessingSeconds: Double? {
        guard timedRequests > 0 else { return nil }
        return Double(processingMS) / Double(timedRequests) / 1000
    }
    /// Comparison with typing at the chosen rate, minus recorded speaking time.
    public func estimatedMinutesSaved(typingWPM: Int) -> Double? {
        guard typingWPM > 0, speechMS > 0, timedWords > 0 else { return nil }
        return max(0, Double(timedWords) / Double(typingWPM) - Double(speechMS) / 60_000)
    }
    public init() {}
}
