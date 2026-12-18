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

public struct MeetingAnswer: Sendable, Equatable {
    public var text: String
    public var evidence: [MeetingEvidence]
    public var usedProvider: Bool = false
    public var hasEvidence: Bool { !evidence.isEmpty }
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

    public static func summarize(_ record: MeetingRecord) -> MeetingSummary {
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

    /// Date expressions are evaluated using the caller's calendar and time zone.
    public static func answer(_ question: String, in records: [MeetingRecord], now: Date = Date(), calendar: Calendar = .current) -> MeetingAnswer {
        let lower = question.lowercased().replacingOccurrences(of: "’", with: "'")
        let requested: MeetingInsight.Kind?
        if lower.contains("decid") || lower.contains("decision") || lower.contains("agreed") || lower.contains("approved") {
            requested = .decision
        } else if lower.contains("action") || lower.contains("task") || lower.contains("follow up") {
            requested = .action
        } else if lower.contains("uncertain") || lower.contains("open question") {
            requested = .uncertainty
        } else {
            requested = nil
        }
        var interval: DateInterval?
        if lower.contains("this week") || lower.contains("this week's") {
            interval = calendar.dateInterval(of: .weekOfYear, for: now)
        } else if lower.contains("last week") {
            interval = calendar.date(byAdding: .weekOfYear, value: -1, to: now).flatMap { calendar.dateInterval(of: .weekOfYear, for: $0) }
        } else if lower.contains("this month") {
            interval = calendar.dateInterval(of: .month, for: now)
        } else if lower.contains("last month") {
            interval = calendar.date(byAdding: .month, value: -1, to: now).flatMap { calendar.dateInterval(of: .month, for: $0) }
        } else if lower.contains("today") {
            interval = calendar.dateInterval(of: .day, for: now)
        } else if lower.contains("yesterday") {
            interval = calendar.date(byAdding: .day, value: -1, to: now).flatMap { calendar.dateInterval(of: .day, for: $0) }
        }
        let scoped = records.filter { record in
            guard let interval else { return true }
            return record.startedAt >= interval.start && record.startedAt < interval.end
        }
        var query = terms(question)
        query.subtract(["open", "question", "questions", "s", "week's", "month's", "follow", "up"])
        if requested == nil && query.isEmpty {
            return MeetingAnswer(text: "Ask about a topic, decision, or action in the selected meetings.", evidence: [])
        }
        var ranked: [(Int, String, MeetingEvidence)] = []
        for record in scoped.sorted(by: { $0.startedAt > $1.startedAt }) {
            if let requested {
                let insights = summarize(record).insights.filter { $0.kind == requested }
                for insight in insights {
                    let matching = record.segments.filter { insight.segmentIDs.contains($0.id) }
                    guard let segment = matching.first else { continue }
                    let score = query.intersection(terms(insight.text + " " + record.title)).count
                    guard query.isEmpty || score > 0 else { continue }
                    ranked.append((score, insight.text, MeetingEvidence(meetingID: record.id, title: record.title, segment: segment)))
                }
            } else {
                for segment in record.segments {
                    let score = query.intersection(terms(segment.text + " " + (segment.speaker ?? "") + " " + record.title)).count
                    guard score > 0 else { continue }
                    ranked.append((score, segment.text, MeetingEvidence(meetingID: record.id, title: record.title, segment: segment)))
                }
            }
        }
        guard !ranked.isEmpty else {
            return MeetingAnswer(text: "No matching evidence in the selected meetings.", evidence: [])
        }
        let selected = ranked.sorted { $0.0 > $1.0 }.prefix(10)
        return MeetingAnswer(text: selected.map { "\($0.2.title): \($0.1)" }.joined(separator: "\n"), evidence: selected.map { $0.2 })
    }
}
