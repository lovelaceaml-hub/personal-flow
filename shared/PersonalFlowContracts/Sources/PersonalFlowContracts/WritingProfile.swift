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
    static let meaningWords = try! NSRegularExpression(
        pattern: #"(?i)\b(?:not|never|no|cannot|\w+n't|without|maybe|perhaps|possibly|probably|might|may|uncertain|unsure)\b"#)

    static func plainQuotes(_ text: String) -> String {
        text.replacingOccurrences(of: "[‘’]", with: "'", options: .regularExpression)
            .replacingOccurrences(of: "[“”]", with: "\"", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\b([ap])\.m\b\.?"#, with: "$1m", options: .regularExpression)
            // Writers put a comma or period inside the closing quote, whoever said it.
            .replacingOccurrences(of: #"[.,]"(?=[\s.,;:!?)]|$)"#, with: "\"", options: .regularExpression)
    }

    static func matches(_ regex: NSRegularExpression, _ text: String) -> [String] {
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }

    /// Code, paths, links and quoted text are written exactly as they were said.
    /// Case and curly quotes are cleanup, not a change.
    static func literalsIntact(source: String, candidate: String) -> Bool {
        let said = plainQuotes(source), written = plainQuotes(candidate)
        let saidLower = said.lowercased()
        for regex in literalPatterns {
            let shown = Set(matches(regex, written).map { $0.lowercased() })
            guard matches(regex, said).allSatisfy({ literal in
                if written.contains(literal) || isAbbreviation(literal) { return true }
                let capital = literal.prefix(1).uppercased() + literal.dropFirst()
                // A quotation may start with a capital: he said "Are you coming?" And so may "example.com" at the start of a sentence.
                return literal.first == "\"" && written.contains("\"" + literal.dropFirst().prefix(1).uppercased() + literal.dropFirst(2))
                    || literal.wholeMatch(of: /[a-z\d-]+(?:\.[a-z\d-]+)+/) != nil && written.contains(capital)
                    // Two sentences without a space between them, and a link that loses its bracket.
                    || written.contains(literal.replacingOccurrences(of: #"(?<=[a-z])\.(?=[A-Z][a-z])"#, with: ". ", options: .regularExpression))
                    || literal.hasPrefix("http") && written.contains(literal.trimmingCharacters(in: CharacterSet(charactersIn: ")]>.,;:!?")))
                    || isLiteralTakenBack(literal, in: said, by: written, others: shown)
            }) else { return false }
            // Quoting or capitalizing something that was said is fine. Adding something is not.
            guard matches(regex, written).allSatisfy({
                saidLower.contains($0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "`\".,;:!?"))) || isAbbreviation($0) || isSpelledOut($0, in: said)
            }) else { return false }
        }
        return true
    }

    /// "U.S." and "e.g." may gain or lose their points.
    private static func isAbbreviation(_ literal: String) -> Bool { literal.wholeMatch(of: /\p{L}(?:\.\p{L})+\.?/) != nil }

    /// Whether the speaker took this address, file or flag back and gave another one of its kind instead.
    static func isLiteralTakenBack(_ literal: String, in said: String, by written: String, others: Set<String>) -> Bool {
        let ns = said as NSString, place = ns.range(of: literal, options: .caseInsensitive)
        guard place.location != NSNotFound else { return false }
        return SpokenCorrection.takenBack(in: said, by: written).contains { reach in
            NSLocationInRange(place.location, reach.range) && reach.cue.location - NSMaxRange(place) <= 12
                && others.contains { $0 != literal.lowercased() && ns.substring(from: NSMaxRange(reach.cue)).lowercased().contains($0) }
        }
    }

    /// Whether every letter of an added literal was said: "build cache" for buildCache, "config dot json", "dash dash verbose",
    /// "ann at example dot com", and the words of a quotation.
    static func isSpelledOut(_ literal: String, in said: String) -> Bool {
        if literal.first == "\"" {
            func words(_ text: String) -> String { " " + text.lowercased().split { !($0.isLetter || $0.isNumber || $0 == "'") }.joined(separator: " ") + " " }
            return words(literal).count > 2 && words(withoutRepeats(said)).contains(words(literal))
        }
        var signed = said
        for (word, sign) in [("(?:double dash|dash dash|minus minus)", "--"), ("dash", "-"), ("dot", "."), ("underscore", "_"), ("slash", "/")] {
            signed = signed.replacingOccurrences(of: "(?i)\\b" + word + "\\b", with: sign, options: .regularExpression)
        }
        if literal.contains("@") { signed = signed.replacingOccurrences(of: #"(?i)\bat\b"#, with: "@", options: .regularExpression) }
        let letters = literal.trimmingCharacters(in: CharacterSet(charactersIn: "`.,;:!?")).map { NSRegularExpression.escapedPattern(for: String($0)) }
        guard letters.count > 1 else { return false }
        return signed.range(of: #"(?i)(?<![\p{L}\p{N}])"# + letters.joined(separator: #"\s*"#) + #"(?![\p{L}\p{N}])"#, options: .regularExpression) != nil
    }

    /// For styles that keep the speaker's wording: the literals, and every word that says "no" or "maybe".
    /// A repeated word and a correction the speaker made ("No. Wait.") are cleanup, not a change of meaning.
    static func protectedWritingLiteralsIntact(source: String, candidate: String) -> Bool {
        literalsIntact(source: source, candidate: candidate) && changedDoubts(source: source, written: candidate).isEmpty
    }
}

extension FlowDatabase {
    private func writingProfileKey(_ bundleID: String?) -> String {
        guard let bundleID, !bundleID.isEmpty else { return "writing.profile.global" }
        return "writing.profile.app." + bundleID.lowercased()
    }

    private func storedProfile(_ key: String) -> WritingProfile? {
        getSetting(key).flatMap { try? JSONDecoder().decode(WritingProfile.self, from: Data($0.utf8)) }
    }

    /// The key of the profile that counts for an app, or for all.
    private func usedKey(_ bundleID: String?) -> String {
        let key = writingProfileKey(bundleID)
        return storedProfile(key) == nil ? writingProfileKey(nil) : key
    }

    /// A missing app setting inherits the global profile. A strength that is a style now reads as none.
    public func resolveWritingProfile(forBundleID bundleID: String?) -> WritingProfile {
        let key = usedKey(bundleID)
        var profile = storedProfile(key) ?? WritingProfile()
        if convertedStrengths[key] == profile.strength { profile.strength = .legacy }
        return profile
    }

    public func writingProfileOverride(forBundleID bundleID: String) -> WritingProfile? { storedProfile(writingProfileKey(bundleID)) }

    /// Pass nil with a bundle ID to restore inheritance.
    public func setWritingProfile(_ profile: WritingProfile?, forBundleID bundleID: String? = nil) throws {
        try transaction { try store(profile, bundleID) }
    }

    /// A strength that became a style stays in what is stored, for the last version. Call it inside a transaction.
    private func store(_ profile: WritingProfile?, _ bundleID: String?) throws {
        let key = writingProfileKey(bundleID), used = usedKey(bundleID)
        var converted = convertedStrengths
        guard var profile else {
            if converted.removeValue(forKey: key) != nil { try rememberConverted(converted) }
            return try saveSetting("", as: key)
        }
        if profile.strength == .legacy, let old = storedProfile(used)?.strength, old != .legacy, converted[used] == old {
            profile.strength = old
            if key != used {
                converted[key] = old
                try rememberConverted(converted)
            }
        }
        try saveSetting(String(decoding: JSONEncoder().encode(profile), as: UTF8.self), as: key)
    }

    /// Changes one thing and keeps the rest as it is stored now, not as a screen last read it. An app without
    /// settings of its own gets them, starting from the shared ones.
    public func updateWritingProfile(forBundleID bundleID: String? = nil, _ change: (inout WritingProfile) -> Void) throws {
        try transaction {
            var profile = resolveWritingProfile(forBundleID: bundleID)
            change(&profile)
            try store(profile, bundleID)
        }
    }
}
