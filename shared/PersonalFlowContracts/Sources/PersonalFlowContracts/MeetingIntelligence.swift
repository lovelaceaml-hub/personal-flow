import Foundation

public struct MeetingEvidence: Sendable, Equatable {
    public var meetingID: UUID
    public var title: String
    public var segment: MeetingSegment
}

public struct MeetingSummary: Sendable, Equatable {
    public var overview: String
    public var insights: [MeetingInsight]
    public var evidence: [MeetingEvidence]
    public var usedProvider: Bool = false
}

/// Local extractive analysis. Citations point back to the original timed segment.
public enum MeetingIntelligence {
    static let stopWords: Set<String> = [
        "the", "and", "that", "this", "with", "from", "have", "what", "when", "where",
        "were", "was", "are", "for", "did", "does", "about", "our", "their", "who",
        "how", "why", "meeting", "meetings", "said", "will", "would", "could", "theirs",
        "show", "tell", "give", "list", "please", "week", "weeks", "last", "today",
        "yesterday", "month", "months", "decide", "decided", "decisions", "decision",
        "agreed", "agreement", "action", "actions", "items", "item", "tasks", "task",
        "decide", "approved", "approve", "agree", "uncertainties", "uncertainty", "uncertain", "find", "any", "all", "to", "we"
    ]

    static func terms(_ text: String) -> Set<String> {
        Set(text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count > 2 && !stopWords.contains($0) })
    }

    private static func sentences(_ text: String) -> [String] {
        let pattern = #"[^.!?\n]+[.!?]?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [text] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    static func kind(of sentence: String) -> MeetingInsight.Kind? {
        let lower = sentence.lowercased().replacingOccurrences(of: "’", with: "'")
        let uncertainty = #"\b(not sure|uncertain|unclear|maybe|perhaps|might|possibly|could|need to confirm|unconfirmed|proposed|suggested|i think|i believe|we think|we believe|assume|probably|apparently|likely|seems|suppose|would|should|if)\b"#
        let negative = #"\b(not|never|no|cannot|can't|didn't|haven't|hasn't|wasn't|weren't|isn't|aren't|won't|wouldn't|without)\b"#
        func matches(_ pattern: String) -> Bool {
            lower.range(of: pattern, options: .regularExpression) != nil
        }
        if lower.hasSuffix("?") || matches(#"^\s*(are|is|did|do|does|have|has|was|were|can|could|would|should|will)\b"#) { return nil }
        if matches(uncertainty) { return .uncertainty }
        // A negation anywhere in the sentence prevents a positive decision or action label.
        if matches(negative) { return nil }
        if matches(#"\b(we (?:have |had )?(?:decided|agreed|approved)|(?:was|were|is|has been) approved|(?:the )?decision is|agreed to)\b"#) {
            return .decision
        }
        if matches(#"\b(i will|i'll|we will|we'll|action item|follow up|needs to|assigned to)\b"#) {
            return .action
        }
        return nil
    }

    /// Whether something in the text sounds like a decision, a task or an open point.
    static func hasPoint(_ text: String) -> Bool { sentences(text).contains { kind(of: $0) != nil } }

    static func summarize(_ record: MeetingRecord) -> MeetingSummary {
        let usable = record.segments.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let evidence = usable.map { MeetingEvidence(meetingID: record.id, title: record.title, segment: $0) }
        let detected = usable.flatMap { segment -> [MeetingInsight] in
            sentences(segment.text).compactMap { sentence in
                guard let kind = kind(of: sentence) else { return nil }
                return MeetingInsight(kind: kind, text: sentence, segmentIDs: [segment.id])
            }
        }
        let validIDs = Set(usable.map(\.id))
        let supplied = record.insights.filter { insight in
            guard !insight.segmentIDs.isEmpty, Set(insight.segmentIDs).isSubset(of: validIDs) else { return false }
            if insight.kind == .decision {
                return sentences(insight.text).allSatisfy { kind(of: $0) == .decision } &&
                    detected.contains { $0.kind == .decision && insight.segmentIDs.contains($0.segmentIDs[0]) }
            }
            return true
        }
        let overview = usable.prefix(3).map(\.text).joined(separator: " ")
        return MeetingSummary(overview: overview, insights: supplied.isEmpty ? detected : supplied, evidence: evidence)
    }

    /// Whether a question asks for decisions, actions or open points.
    static func requestedKind(in question: String) -> MeetingInsight.Kind? {
        let lower = plain(question)
        if lower.contains("decid") || lower.contains("decision") || lower.contains("agreed") || lower.contains("approved") { return .decision }
        if lower.contains("action") || lower.contains("task") || lower.contains("follow up") { return .action }
        if lower.contains("uncertain") || lower.contains("open question") { return .uncertainty }
        return nil
    }

    /// The time a question names, such as "last week".
    static func interval(in question: String, now: Date, calendar: Calendar) -> DateInterval? {
        let lower = plain(question)
        func whole(_ unit: Calendar.Component, back: Int) -> DateInterval? {
            calendar.date(byAdding: unit, value: -back, to: now).flatMap { calendar.dateInterval(of: unit, for: $0) }
        }
        if lower.contains("this week") { return whole(.weekOfYear, back: 0) }
        if lower.contains("last week") { return whole(.weekOfYear, back: 1) }
        if lower.contains("this month") { return whole(.month, back: 0) }
        if lower.contains("last month") { return whole(.month, back: 1) }
        if lower.contains("today") { return whole(.day, back: 0) }
        if lower.contains("yesterday") { return whole(.day, back: 1) }
        return nil
    }

    private static func plain(_ question: String) -> String { question.lowercased().replacingOccurrences(of: "’", with: "'") }
}
