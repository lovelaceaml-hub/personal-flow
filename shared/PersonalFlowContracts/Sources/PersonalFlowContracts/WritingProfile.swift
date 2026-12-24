import Foundation

/// From before styles. Read once, to turn it into a style (`ToneProfile.combining`).
public enum CleanupStrength: String, Codable, CaseIterable, Sendable {
    case legacy, verbatim, light, concise

    public var displayName: String {
        switch self {
        case .legacy: "Automatic"
        case .verbatim: "Verbatim"
        case .light: "Light"
        case .concise: "Concise"
        }
    }
}

public struct WritingProfile: Codable, Sendable, Equatable {
    public var strength: CleanupStrength
    public var structurePrompts: Bool

    public var smartFormatting: Bool

    private enum CodingKeys: String, CodingKey { case strength, structurePrompts, smartFormatting }

    public init(strength: CleanupStrength = .legacy, structurePrompts: Bool = false, smartFormatting: Bool = true) {
        self.strength = strength
        self.structurePrompts = structurePrompts
        self.smartFormatting = smartFormatting
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        strength = try values.decodeIfPresent(CleanupStrength.self, forKey: .strength) ?? .legacy
        structurePrompts = try values.decodeIfPresent(Bool.self, forKey: .structurePrompts) ?? false
        smartFormatting = try values.decodeIfPresent(Bool.self, forKey: .smartFormatting) ?? true
    }

    var prompt: String {
        switch strength {
        case .legacy, .verbatim: return ""
        case .light:
            return "Correct punctuation and obvious grammar only. Preserve wording, uncertainty, negation, and all technical literals."
        case .concise:
            return "Remove redundant filler and tighten wording while preserving every fact, uncertainty, negation, and technical literal."
        }
    }
}

/// From before styles. Kept to tell a transform someone wrote from one that styles replaced.
public enum WritingTransformPreset: String, CaseIterable, Sendable {
    case organize, plan, professional, concise, task, technical, structuredPrompt

    public var displayName: String {
        switch self {
        case .organize: "Organize thoughts"
        case .plan: "Create a plan"
        case .professional: "Professional"
        case .concise: "Make concise"
        case .task: "Extract tasks"
        case .technical: "Technical"
        case .structuredPrompt: "Structure AI prompt"
        }
    }

    public var spec: TransformSpec {
        let instruction: String
        switch self {
        case .organize:
            instruction = "Organize the text into clear sections or bullets. Preserve all facts and intent."
        case .plan:
            instruction = "Organize the supplied ideas into a practical plan. Preserve constraints and distinguish proposed steps from facts."
        case .professional:
            instruction = "Rewrite in clear professional language. Preserve meaning, uncertainty, and technical details."
        case .concise:
            instruction = "Make the text concise while retaining all facts, qualifications, and technical details."
        case .task:
            instruction = "Turn the supplied information into actionable tasks. Preserve owners and deadlines when provided. Do not invent them."
        case .technical:
            instruction = "Clarify the technical explanation while preserving identifiers, commands, paths, uncertainty, and meaning exactly."
        case .structuredPrompt:
            instruction = "Structure the supplied idea as an AI prompt with Goal, Context, Constraints, and Output Format. Use only supplied details and identify missing information."
        }
        return TransformSpec(id: "writing-\(rawValue)", name: displayName, instruction: instruction,
                             isExpanding: self == .plan || self == .task || self == .structuredPrompt)
    }
}

extension TextPipeline {
    private static let literalPatterns = [
        #"`[^`\n]+`"#,
        #""[^"\n]+""#,
        #"https?://[^\s]+"#,
        #"(?<!\w)(?:--[A-Za-z][\w-]*|[A-Za-z_]+_[A-Za-z_\d]+|[a-z]+[A-Z][A-Za-z\d]*|[\w-]+\.[A-Za-z][A-Za-z0-9]{0,5}\b|(?:[A-Za-z]:)?/[\w./-]+)"#,
    ].compactMap { try? NSRegularExpression(pattern: $0) }
    private static let meaningWords = try! NSRegularExpression(
        pattern: #"(?i)\b(?:not|never|no|cannot|\w+n't|without|maybe|perhaps|possibly|probably|might|may|uncertain|unsure)\b"#)

    private static func plainQuotes(_ text: String) -> String {
        text.replacingOccurrences(of: "[‘’]", with: "'", options: .regularExpression)
            .replacingOccurrences(of: "[“”]", with: "\"", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\b([ap])\.m\b\.?"#, with: "$1m", options: .regularExpression)
            // Writers put a comma or period inside the closing quote, whoever said it.
            .replacingOccurrences(of: #"[.,]"(?=[\s.,;:!?)]|$)"#, with: "\"", options: .regularExpression)
    }

    private static func matches(_ regex: NSRegularExpression, _ text: String) -> [String] {
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }

    /// Code, paths, links and quoted text are written exactly as they were said. Every style keeps this.
    /// Case and curly quotes are cleanup, not a change.
    static func literalsIntact(source: String, candidate: String) -> Bool {
        let said = plainQuotes(source), written = plainQuotes(candidate)
        let saidLower = said.lowercased()
        for regex in literalPatterns {
            guard matches(regex, said).allSatisfy({ literal in
                // A quotation may start with a capital: he said "Are you coming?"
                written.contains(literal) || literal.first == "\"" && written.contains("\"" + literal.dropFirst().prefix(1).uppercased() + literal.dropFirst(2))
            }) else { return false }
            // Quoting or capitalizing something that was said is fine. Adding something is not.
            guard matches(regex, written).allSatisfy({
                saidLower.contains($0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "`\".,;:!?")))
            }) else { return false }
        }
        return true
    }

    /// For styles that keep the speaker's wording: the literals, and every word that says "no" or "maybe".
    /// A repeated word and a correction the speaker made ("no wait") are cleanup, not a change of meaning.
    static func protectedWritingLiteralsIntact(source: String, candidate: String) -> Bool {
        guard literalsIntact(source: source, candidate: candidate) else { return false }
        func meaning(_ text: String) -> [String: Int] {
            let text = text.lowercased()
                .replacingOccurrences(of: #"\bno,?\s+wait\b"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"\b(\w+(?:'\w+)?)(?:[\s,]+\1\b)+"#, with: "$1", options: .regularExpression)
            var counts: [String: Int] = [:]
            for word in matches(meaningWords, text) {
                // "do not" and "don't" say the same thing.
                counts[word == "cannot" || word.hasSuffix("n't") ? "not" : word, default: 0] += 1
            }
            return counts
        }
        let before = meaning(plainQuotes(source)), after = meaning(plainQuotes(candidate))
        guard hasCorrectionCue(source) else { return before == after }
        // A correction may take back a word like these. It never adds one.
        return after.allSatisfy { $1 <= before[$0, default: 0] }
    }
}

extension FlowDatabase {
    private func writingProfileKey(_ bundleID: String?) -> String {
        guard let bundleID, !bundleID.isEmpty else { return "writing.profile.global" }
        return "writing.profile.app." + bundleID.lowercased()
    }

    /// A missing app setting inherits the global profile.
    public func resolveWritingProfile(forBundleID bundleID: String?) -> WritingProfile {
        func read(_ key: String) -> WritingProfile? {
            guard let value = getSetting(key), let data = value.data(using: .utf8) else { return nil }
            return try? JSONDecoder().decode(WritingProfile.self, from: data)
        }
        if let bundleID, let app = read(writingProfileKey(bundleID)) { return app }
        return read(writingProfileKey(nil)) ?? WritingProfile()
    }

    public func writingProfileOverride(forBundleID bundleID: String) -> WritingProfile? {
        guard let value = getSetting(writingProfileKey(bundleID)), let data = value.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(WritingProfile.self, from: data)
    }

    /// Pass nil with a bundle ID to restore inheritance.
    public func setWritingProfile(_ profile: WritingProfile?, forBundleID bundleID: String? = nil) throws {
        let value = try profile.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) } ?? ""
        try setSettings([writingProfileKey(bundleID): value])
    }

    /// Changes one thing and keeps the rest as it is stored now, not as a screen last read it. An app without
    /// settings of its own gets them, starting from the shared ones.
    public func updateWritingProfile(forBundleID bundleID: String? = nil, _ change: (inout WritingProfile) -> Void) throws {
        try transaction {
            var profile = resolveWritingProfile(forBundleID: bundleID)
            change(&profile)
            try saveSetting(String(decoding: JSONEncoder().encode(profile), as: UTF8.self), as: writingProfileKey(bundleID))
        }
    }
}
