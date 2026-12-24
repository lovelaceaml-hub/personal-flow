import Foundation

/// Why a rewrite was refused. Stored with the dictation as a code and shown as one plain sentence.
public enum StyleRefusal: String, CaseIterable, Sendable {
    case number, name, date, link, literal, meaning, invented, layout, dropped, tooLong = "too_long", empty, truncated, unavailable, slow

    /// Reads after the style's name: "Friendly changed a number."
    var happened: String {
        switch self {
        case .number: "changed a number"
        case .name: "changed a name"
        case .date: "changed a day"
        case .link: "changed a link or address"
        case .literal: "changed quoted text or code"
        case .meaning: "wrote something else"
        case .invented, .tooLong: "added something"
        case .layout: "changed your list"
        case .dropped, .empty: "left something out"
        case .truncated: "stopped partway"
        case .unavailable: "was not available"
        case .slow: "took too long"
        }
    }

    /// What a refused style says to the person, in one sentence for a small space.
    public func notice(style: String, rerun: Bool = false) -> String {
        "\(rerun ? "Nothing changed" : "Kept your words"). \(style) \(happened)."
    }

    /// Reads the code stored with a dictation, including codes from before styles.
    init?(code: String) {
        if let refusal = StyleRefusal(rawValue: code) { self = refusal; return }
        switch code {
        case "dropped_protected_token", "invented_protected_token", "reordered_numbers": self = .number
        case "writing_literal": self = .literal
        case "snippet_token", "layout_changed", "invented_list": self = .layout
        case "inserted_terms": self = .invented
        case "word_ratio_low", "empty_polish": self = .dropped
        case "word_ratio_high": self = .tooLong
        case "polish_timeout": self = .slow
        default:
            guard code.hasPrefix("polish_") else { return nil }
            self = .unavailable
        }
    }
}

/// The one check of a rewrite. It is small on purpose (Anthony, December 24, 2026): it refuses only what is plainly not the same
/// message. That is a text that is empty, holds a number, day, link or name nobody said, lost a number, link or name, is far
/// longer or shorter than what was said, or is about something else or in another language. It does not read meaning, so a lost "not" or
/// "maybe" gets through. Preventing those is up to the instruction to Claude.
enum StyleGuard {
    /// `followsRequests` lets a wish for a length go, such as "keep it under 100 words", because it may have been followed.
    /// `hasParts` is for an AI prompt, where the task, the background and the limits may each name the same thing.
    static func refusal(source: String, candidate: String, vocabulary: [VocabEntry] = [], followsRequests: Bool = false, hasParts: Bool = false) -> StyleRefusal? {
        let source = plain(source), candidate = plain(candidate)
        guard candidate.contains(where: { $0.isLetter || $0.isNumber }) else { return .empty }
        let (links, said) = TextPipeline.separatingAddresses(source), (writtenLinks, written) = TextPipeline.separatingAddresses(candidate)
        // One may end up in brackets.
        func bare(_ links: Set<String>) -> Set<String> { Set(links.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ")]>.,")) }) }
        guard bare(links) == bare(writtenLinks) else { return .link }

        let before = words(said), after = words(written), unasked = withoutLengthWishes(said)
        let corrects = corrects(unasked)
        let spoken = numbers(in: said, beside: written), kept = numbers(in: written, beside: said)
        /// "One" is mostly a word, and the end of "4:00" and "$84.00" says nothing.
        /// Digits may be grouped another way: "nineteen ninety" and "1990", "555 0142" and "5550142".
        func holds(_ number: String, _ numbers: [String], _ words: [String]) -> Bool {
            ["0", "00", "1"].contains(number) || numbers.contains(number) || number.count > 1 && numbers.joined().contains(number) || words.contains { sameAs[$0]?.contains(number) == true }
        }
        guard kept.allSatisfy({ holds($0, spoken, before) }) else { return .number }
        // What the speaker took back may go, as in "at 3, sorry, at 4", and so may "three things", which only announces them.
        let needed = numbers(in: (followsRequests ? unasked : said).replacing(#/\b\w+ (?=(?:things|points|reasons)\b)/#.ignoresCase(), with: ""), beside: written)
        guard corrects || needed.joined() == kept.joined() || needed.allSatisfy({ holds($0, kept, after) }) else { return .number }

        // A misheard "wensday" or a short "thurs" is the day that begins the same way.
        let begun = Set(before.map { $0.hasPrefix("wen") ? "wed" : $0.hasPrefix("tmr") ? "tom" : $0.prefix(3) })
        guard after.allSatisfy({ !isDay($0) || begun.contains($0.prefix(3)) }) else { return .date }

        // "Ann" is in "Ann's", and "WhatsApp" in "whats app".
        let heard = before.joined(), shown = after.joined()
        // A title that was asked for may have capitals and words of its own.
        let isTitled = followsRequests && said.contains(#/\b(?:title|heading|headline)\b/#.ignoresCase())
        guard names(in: isTitled ? written.replacing(#/^[^\n]{1,80}\n/#, with: "") : written).allSatisfy({ name in
            // The library may spell a name better than the recognizer did.
            heard.contains(name) || vocabulary.contains { $0.correct.lowercased().contains(name) && TextPipeline.rawHasSoundAlike(of: $0, in: said) }
        }) else { return .name }
        guard corrects || names(in: said).allSatisfy(shown.contains) else { return .name }

        if after.count > before.count * (hasParts ? 5 : 3) / 2 + 15 { return .tooLong }
        // The briefest good one of this length that was judged kept 4 in 10. "Make that one sentence" may leave less.
        if before.count >= 20, after.count * 10 < before.count * (followsRequests && unasked != said ? 1 : 3) { return .dropped }
        // An answer or another language shares few of its longer words with what was said. "Delivered" and "delivery" begin alike.
        let known = Set(before.map { $0.prefix(4) }), long = after.filter { $0.count > 3 }
        // A few polite words say little: "Could you please send me the photographs as soon as possible?"
        return long.count >= 8 && long.count { known.contains($0.prefix(4)) } * 4 < long.count ? .meaning : nil
    }

    /// Whether the speaker took something back, as in "at 3, sorry, at 4".
    static func corrects(_ said: String) -> Bool {
        said.replacing(#/can(?:no|')t wait/#.ignoresCase(), with: "").contains(correction) || replaces(said)
    }

    /// The words without a wish for a length: "make that shorter, two hundred words at most". "The essay had 200 words" is a fact.
    private static func withoutLengthWishes(_ text: String) -> String {
        var text = text
        let wish = #/\b(?:make|keep|cut|put|turn) (?:this|that|it)\b([^.?!]{0,50}?(?:\. (?:(?:under|about|at most|no more than) (?:[\w,]+[ -]){1,4}|(?:[\w,]+[ -]){1,3}))?)\b(?:(?:word|sentence|bullet|line|paragraph|page|character)s?\b|percent shorter\b)/#
        for match in text.matches(of: wish.ignoresCase()).reversed() {
            // One length, right before its unit. "Make that 4, and bring 2 pages" is something else.
            var parts = match.1.split(separator: #/[,.] /#).map(String.init)
            let length = parts.popLast() ?? ""
            guard parts.allSatisfy({ numbers(in: $0, beside: "").isEmpty }), numbers(in: length, beside: "").count < 2 || length.contains(/\b(?:or|to)\b/) else { continue }
            text.removeSubrange(match.range)
        }
        return text
    }

    /// "Make that Wednesday" and "make it less, 8" put something in place of what was said. "Make that shorter" does not, and every
    /// fact has to stay.
    private static func replaces(_ said: String) -> Bool {
        said.matches(of: #/\bmake (?:that|it) (\w+)((?:[ ,]+\w+){0,2})/#.ignoresCase()).contains { match in
            let next = "a " + match.1 + match.2
            return match.1.lowercased() == "the" || !names(in: "a " + match.1).isEmpty || !numbers(in: next, beside: "").isEmpty
                || words(next).contains { isDay($0) || sameAs[$0] != nil && $0 != "half" }
        }
    }

    /// Around a pause, the two numbers have to be of one kind: "the 12th, uh, the 13th" or "at 3, um, at 4", and not "at 4, um, for 30 people".
    private static var correction: some RegexComponent {
        #/[,.] no,|\b(?:no,? (?:wait|it|that|make|sorry|not)|wait|sorry|i mean|i meant|scratch that|rather|actually|hang on|hold on|correction)\b|\d\W+(?:uh|um|er|no)\W+\d|\d(?:st|nd|rd|th)\W+(?:uh|um|er|no)\W+(?:(?:the|on|by|for|until)\W+){0,2}\d+(?:st|nd|rd|th)\b|\b(the|a|at|on|to|by|for|from|about|until)\W+\d[\d:]*\W+(?:uh|um|er|no)\W+\1\W+\d/#.ignoresCase().wordBoundaryKind(.simple)
    }

    private static func plain(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "’", with: "'")
    }

    private static func words(_ text: String) -> [String] {
        text.lowercased().matches(of: /[\p{L}\p{N}]+(?:'\p{L}+)*/).map { String($0.output) }
    }

    // MARK: - Numbers

    /// The digits of every number, also of one that was said in words: "half past three" beside "3:30" is 3 and 30.
    static func numbers(in text: String, beside other: String) -> [String] {
        var text = text
        func change(_ pattern: String, _ template: String) { text = text.replacingOccurrences(of: "(?i)" + pattern, with: template, options: .regularExpression) }
        change(#"\b(?:thanks|one in) a million\b"#, "")
        change(#"\ban? (?=hundred|thousand|million)"#, "one ")
        change(#"(?<=\p{L}) k\b"#, " thousand")
        change("\\b(\(ones.joined(separator: "|"))|\\d+) grand\\b", "$1 thousand")
        text = text.replacing(/(\d)M\b/) { "\($0.1) million" }
        for (words, number) in ordinals { change("\\b\(words)\\b", number) }
        if text.contains(/\b(?:past|to|half)\b/.ignoresCase()) { text = clock(text, beside: other) }
        // "3 thousand" and "3k" are 3,000, and 16:30 is 4:30.
        for match in text.matches(of: #/\b(\d[\d,]{0,11}(?:\.\d{1,6})?) ?(k|thousand|million)\b/#.ignoresCase()).reversed() {
            guard let value = Double(match.1.replacing(",", with: "")), value < 1e6 else { continue }
            text.replaceSubrange(match.range, with: String(Int(value * (match.2.lowercased() == "million" ? 1e6 : 1000))))
        }
        for match in text.matches(of: /\b(\d\d)(?=:\d\d\b)/).reversed() {
            if let hour = Int(match.1), (13...23).contains(hour) { text.replaceSubrange(match.range, with: String(hour - 12)) }
        }
        let plain = SpokenNumbers.withoutListMarkers(SpokenNumbers.normalize(text), comparedTo: SpokenNumbers.normalize(other))
        return (TextPipeline.locatedTokens(in: plain) + SpokenNumbers.spelled(in: plain)).sorted { $0.location < $1.location }
            .flatMap { $0.value.matches(of: /\d+/).map { String($0.output) } }
    }

    /// Words that are also a number.
    private static let sameAs: [String: [String]] = [
        "both": ["2"], "two": ["2"], "twice": ["2"], "double": ["2"], "second": ["2"], "pair": ["2"], "couple": ["2"], "third": ["3"], "dozen": ["12"],
        "half": ["30", "50", "5"], "quarter": ["15", "25", "45"], "noon": ["12"], "midday": ["12"], "midnight": ["12"],
    ]

    private static let ones = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve"]
    /// "First", "second" and "third" mostly put things in order.
    private static let ordinals: [(String, String)] = {
        let ones = ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth"].enumerated().map { ($1, $0 + 1) }
        let teens = ["tenth", "eleventh", "twelfth", "thirteenth", "fourteenth", "fifteenth", "sixteenth", "seventeenth", "eighteenth", "nineteenth", "twentieth"]
            .enumerated().map { ($1, $0 + 10) }
        return (ones.map { ("twenty[ -]" + $0.0, $0.1 + 20) } + [("thirty[ -]first", 31), ("thirtieth", 30)] + teens + ones.dropFirst(3)).map { ($0.0, String($0.1)) }
    }()

    /// "Twenty to nine" is 8:40 when the other text says so.
    private static func clock(_ text: String, beside other: String) -> String {
        var text = text
        for (index, word) in ones.enumerated() {
            for (said, minutes) in [("half(?: past)?", 30), ("quarter past", 15), ("twenty[ -]five past", 25), ("twenty past", 20), ("ten past", 10), ("five past", 5),
                                    ("quarter to", -15), ("twenty[ -]five to", -25), ("twenty to", -20), ("ten to", -10), ("five to", -5)] {
                let hour = minutes > 0 ? index + 1 : index == 0 ? 12 : index, minute = String(format: "%02d", (minutes + 60) % 60)
                guard other.contains("\(hour):\(minute)") || other.contains("\(hour) \(minute)") else { continue }
                text = text.replacingOccurrences(of: "(?i)\\b\(said) (?:\(word)|\(index + 1))\\b", with: "\(hour):\(minute)", options: .regularExpression)
            }
        }
        return text
    }

    // MARK: - Days and names

    private static let days: Set<String> = [
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "today", "tomorrow", "yesterday", "january",
        "february", "april", "june", "july", "august", "september", "october", "november", "december",
    ]
    private static func isDay(_ word: String) -> Bool { days.contains(word) || word.hasSuffix("s") && days.contains(String(word.dropLast())) }

    /// Words with a capital inside a sentence, also a "[Name]". One at the start may be any word.
    private static func names(in text: String) -> [String] {
        let text = text.replacing(#/\b(?:Mr|Mrs|Ms|Dr)\.? /#, with: "")
        return text.matches(of: #/ [\[("]?(\p{Lu}\p{Ll}\p{L}*)/#)
            .filter { match in text[..<match.range.lowerBound].last.map { $0.isLetter || $0.isNumber || ",;)".contains($0) } == true }
            .map { String($0.output.1).lowercased() }
            .filter { !$0.hasSuffix("day") && !isDay($0) }
            .map { $0.count > 3 && $0.hasSuffix("s") ? String($0.dropLast()) : $0 }
    }
}
