import Foundation

/// Why a rewrite was refused. Stored with the dictation as a code and shown as one plain sentence.
public enum StyleRefusal: String, CaseIterable, Sendable {
    case number, name, date, link, literal, negation, doubt, promise, question, command
    case strength, condition, scope, tense, meaning
    case invented, layout, dropped, tooLong = "too_long", empty, truncated, unavailable, slow

    /// Reads after the style's name: "Friendly changed a number."
    var happened: String {
        switch self {
        case .number: "changed a number"
        case .name: "changed a name"
        case .date: "changed a day or time"
        case .link: "changed a link or address"
        case .literal: "changed quoted text or code"
        case .negation: "changed a “not”"
        case .doubt: "changed how sure you sounded"
        case .promise: "changed who does what"
        case .strength: "changed a “may”, “should” or “will”"
        case .condition: "changed an “if” or “when”"
        case .scope: "changed “about”, “all” or “only”"
        case .tense: "changed when it happened"
        case .meaning: "may have changed your meaning"
        case .question: "changed your question"
        case .command: "acted on your words"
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

/// Checks a real rewrite, where new wording is expected and meaning may not move. It compares facts
/// instead of words: numbers, names, days, links, code, "not", doubt, promises, questions and commands.
/// When it cannot tell, it refuses, because the spoken words are always a safe answer.
enum StyleGuard {
    /// What was learned from rewrites counts for the styles that rewrite. Light styles on selected text keep the check
    /// they always had, verdict for verdict: `light.json` holds those verdicts.
    @TaskLocal static var isForRewrites = false

    static func refusal(
        source: String, candidate: String, freedom: StyleFreedom, structured: Bool = false,
        mayAddLists: Bool = true, vocabulary: [VocabEntry] = [], cuts: Bool = false, mayOrder: Bool = false
    ) -> StyleRefusal? {
        $isForRewrites.withValue(freedom == .reword || freedom == .reshape) {
            check(source: source, candidate: candidate, freedom: freedom, structured: structured,
                  mayAddLists: mayAddLists, vocabulary: vocabulary, cuts: cuts, mayOrder: mayOrder)
        }
    }

    private static func check(
        source: String, candidate: String, freedom: StyleFreedom, structured: Bool,
        mayAddLists: Bool, vocabulary: [VocabEntry], cuts: Bool, mayOrder: Bool
    ) -> StyleRefusal? {
        var written = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !written.isEmpty else { return .empty }
        var source = source, isUnsettled = false, whole = written
        if isForRewrites {
            // What counts is what the speaker settled on, so what they took back is a word nobody said.
            // "For Ann, sorry, for Joan" may not come back as "for Joan, sorry, Ann", nor as "for Ann and Joan".
            let meant = SelfCorrection.resolve(source), kept = SelfCorrection.resolve(written)
            if !meant.slips.isEmpty {
                if let turned = kept.slips.first(where: { !meant.slips.contains($0) }) { return turned.refusal }
                (source, written) = (meant.text, kept.text)
            }
            // "The test was positive, sorry, negative": nobody can tell what replaces what, so the "sorry" has to stay.
            isUnsettled = !meant.isKept(in: kept)
            (source, written) = (withoutWindUps(plainHalves(source)), withoutWindUps(plainHalves(written)))
            whole = written
            // The two headings the AI prompt style is told to use say nothing themselves.
            if freedom == .reshape { written = written.replacingOccurrences(of: #"(?m)^(?:Background|Limits):[ \t]*\n"#, with: "", options: .regularExpression) }
        }
        func refusal(_ source: String, _ written: String) -> StyleRefusal? {
            compare(source, written, freedom: freedom, structured: structured, mayAddLists: mayAddLists, vocabulary: vocabulary, cuts: cuts, mayOrder: mayOrder)
        }
        var found = refusal(source, written)
        // These are about the text as a whole.
        if isForRewrites, let first = found, ![.link, .literal, .layout, .tooLong].contains(first) {
            let kept = StyleKept(said: source, written: written)
            if kept.foundAny {
                found = kept.blocks.lazy.compactMap { $0.said.isEmpty || $0.written.isEmpty ? first : refusal($0.said, $0.written) }.first
                    ?? checkLayout(source, written, freedom: freedom, structured: structured, mayAddLists: mayAddLists)
            }
        }
        if isForRewrites, found == nil, freedom == .reshape, !isUnsettled, StylePatch.pointsElsewhere(source: source, written: whole) { return .meaning }
        return found ?? (isUnsettled ? .meaning : nil)
    }

    private static func compare(
        _ source: String, _ written: String, freedom: StyleFreedom, structured: Bool,
        mayAddLists: Bool, vocabulary: [VocabEntry], cuts: Bool, mayOrder: Bool
    ) -> StyleRefusal? {
        let said = Speech(source), out = Speech(written)
        if TextPipeline.separatingAddresses(source).addresses != TextPipeline.separatingAddresses(written).addresses { return .link }
        if !TextPipeline.literalsIntact(source: source, candidate: written) { return .literal }
        if !numbersKept(source, written) || !unitsKept(said, out) { return .number }
        if isForRewrites, let refusal = StyleExact.refusal(source, written) { return refusal }
        if !datesKept(said, out) { return .date }
        if !limitsKept(TextPipeline.separatingAddresses(source).rest, TextPipeline.separatingAddresses(written).rest, said, out) { return .scope }
        if hasPlaceholder(written), !hasPlaceholder(source) { return .invented }
        if let refusal = checkNames(said, out, vocabulary: vocabulary, headingsAllowed: freedom == .reshape) { return refusal }
        if let refusal = checkPartners(said, out) { return refusal }
        if !commandKept(said, out) { return .command }
        if let refusal = StyleMeaning.refusal(said: said, out: out, cuts: cuts, mayOrder: mayOrder) { return refusal }
        if addsCourtesy(said, out) { return .invented }
        if let refusal = checkLayout(source, written, freedom: freedom, structured: structured, mayAddLists: mayAddLists) { return refusal }
        if let refusal = checkAmount(said, out, freedom: freedom, cuts: cuts) { return refusal }
        if isForRewrites, StyleMeaning.dropsClosingRequest(said, out) || StyleExact.losesSentence(source, written, cuts: cuts) { return .dropped }
        return nil
    }

    // MARK: - Words

    /// Text broken into comparable words. Contractions are opened, so "can't" and "cannot" are both "can not".
    struct Speech {
        struct Word { let text: String, original: String, location: Int, startsSentence: Bool }
        let text: String
        let words: [Word]
        /// Where the speaker corrected themselves.
        let corrections: [Int]

        init(_ source: String) {
            let text = source.replacingOccurrences(of: "[‘’]", with: "'", options: .regularExpression)
            self.text = text
            let ns = text as NSString
            let whole = NSRange(location: 0, length: ns.length)
            let isForRewrites = StyleGuard.isForRewrites
            // For rewrites `SelfCorrection` has carried these out.
            let cues = isForRewrites ? [] : Speech.correction.matches(in: text, range: whole).map(\.range)
            corrections = cues.map(NSMaxRange)
            var words: [Word] = []
            var end = 0
            for match in (isForRewrites ? Speech.word : Speech.lightWord).matches(in: text, range: whole) {
                let gap = ns.substring(with: NSRange(location: end, length: match.range.location - end))
                let starts = end == 0 || gap.contains { ".!?:\n•\"“”".contains($0) } || gap.contains("- ") && gap.contains("\n")
                end = NSMaxRange(match.range)
                // "No wait" is not a "no".
                if cues.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) { continue }
                let original = ns.substring(with: match.range)
                // "300 kilos" and "300 kg".
                if isForRewrites, let measure = Speech.measures[original.lowercased()], words.last.map({ $0.text.first?.isNumber == true || StyleMeaning.numberWords.contains($0.text) }) == true {
                    words.append(Word(text: measure, original: original, location: match.range.location, startsSentence: starts))
                    continue
                }
                for (index, part) in Speech.opened(original.lowercased()).enumerated() {
                    words.append(Word(text: part, original: index == 0 ? original : part,
                                      location: match.range.location, startsSentence: starts && index == 0))
                }
            }
            self.words = words
        }

        // "2.4" and "1,200" are one word each.
        private static let lightWord = try! NSRegularExpression(pattern: #"[\p{L}\p{N}]+(?:'[\p{L}]+)*"#)
        static let word = try! NSRegularExpression(pattern: #"\p{N}+(?:[.,]\p{N}+)+\p{L}*|[\p{L}\p{N}]+(?:'[\p{L}]+)*"#)
        private static let measures: [String: String] = ["m": "meters", "meter": "meters", "metre": "meters", "metres": "meters", "km": "kilometers", "kilometer": "kilometers", "kilometre": "kilometers",
            "kilometres": "kilometers", "cm": "centimeters", "centimetres": "centimeters", "kg": "kilograms", "kilo": "kilograms", "kilos": "kilograms", "kilogram": "kilograms",
            "g": "grams", "gram": "grams", "gb": "gigabytes", "gigs": "gigabytes", "gigabyte": "gigabytes"]
        /// "No wait" always corrects. "Sorry", "I mean", "no" and "actually" mean more elsewhere, so they count
        /// only between two of a kind: "Tuesday, no, Wednesday", "3 actually 4", "to Priya, sorry, to Omar".
        private static let correction: NSRegularExpression = {
            let day = "(?:mon|tues|wednes|thurs|fri|satur|sun)day|today|tomorrow|tonight"
            let linking = "(?:(?:on|at|to|for|with|it's|make it)\\s+)?"
            let between = [day, "[0-9]", "(?-i:\\b[A-Z][a-z]{1,15})"].map {
                "(?<=(?:\($0)))(?:\\s?(?:am|pm))?,?\\s+(?:no|actually|sorry|i mean|or rather)\\b,?\\s+(?=\(linking)(?:\($0)))"
            }
            let always = #"\b(?:no,?\s+wait|wait,?\s+no|make\s+that|scratch\s+that|or\s+rather|actually,?\s+(?:no|make|wait))\b"#
            return try! NSRegularExpression(pattern: "(?i)" + ([always] + between).joined(separator: "|"))
        }()

        static func opened(_ word: String) -> [String] {
            switch word {
            case "can't", "cannot": return ["can", "not"]
            case "won't": return ["will", "not"]
            case "shan't": return ["shall", "not"]
            case "ain't": return ["is", "not"]
            case "gonna": return ["going", "to"]
            case "wanna": return ["want", "to"]
            case "gotta": return ["have", "to"]
            case "dunno": return ["do", "not", "know"]
            case "u": return ["you"]
            case "let's": return ["let", "us"]
            default: break
            }
            if word.hasSuffix("n't") { return [String(word.dropLast(3)), "not"] }
            for (ending, full) in [("'ll", "will"), ("'re", "are"), ("'ve", "have"), ("'m", "am")] where word.hasSuffix(ending) {
                return [String(word.dropLast(3 - (ending == "'m" ? 1 : 0))), full]
            }
            if word.hasSuffix("'s") { return [String(word.dropLast(2))] }
            if word.hasSuffix("'d") { return [String(word.dropLast(2)), "would"] }
            return [word]
        }

        var texts: [String] { words.map(\.text) }
        func contains(_ phrase: String) -> Bool { StyleGuard.holds(phrase, in: texts) }
        func containsAny(_ phrases: [String]) -> Bool { phrases.contains(where: contains) }

        /// Facts the speaker replaced a moment later: "at 3, no wait, at 4" takes back 3.
        func takenBack(_ locations: [Int]) -> Set<Int> {
            var gone: Set<Int> = []
            for cue in corrections {
                guard let before = locations.last(where: { $0 < cue && cue - $0 < 70 }),
                      locations.contains(where: { $0 >= cue && $0 - cue < 16 }) else { continue }
                gone.insert(before)
            }
            return gone
        }
    }

    private static func holds(_ phrase: String, in words: [String]) -> Bool {
        let parts = phrase.split(separator: " ").map(String.init)
        guard let first = parts.first, words.count >= parts.count else { return false }
        return words.indices.contains { words[$0] == first && $0 + parts.count <= words.count && Array(words[$0..<($0 + parts.count)]) == parts }
    }

    static func root(_ word: String) -> String { StyleWords.root(word) }

    /// Words that carry no subject of their own.
    static let small: Set<String> = Set("""
    a an the and or but so to of in on at by for with from as is are was were be been being am do does did done have has had having
    will would can could should shall may might must it its this that these those there here he she they them his her their we us our
    you your i me my mine yours who whom which what when where why how if then than because while just really very quite pretty like
    um uh er hmm oh ok okay well yeah yes hey hi hello please also too still even some any all each more most much many lot
    going go get got getting want need let know think guess mean thing things stuff kind sort basically actually literally
    not no never without about up out over into back now again only own other another such one
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    private static func content(_ speech: Speech) -> [String] {
        speech.texts.filter { !small.contains($0) && $0.count > 1 }.map(root)
    }

    // MARK: - Facts

    /// One text with every number in the same spelling, and where each one stands.
    private struct Amounts {
        let text: String
        let all: [(location: Int, value: String)], spelled: [(location: Int, value: String)]
    }

    private static func amounts(_ source: String, _ candidate: String) -> (said: Amounts, written: Amounts) {
        // "3 in the afternoon" is compared with "3 PM", and needs no change when both sides say "afternoon".
        let halves = #"(?i)\b(?:in the (?:morning|afternoon|evening)|at night)\b"#
        let mixed = (source.range(of: halves, options: .regularExpression) == nil) != (candidate.range(of: halves, options: .regularExpression) == nil)
        func tidy(_ text: String, _ other: String) -> String {
            // "60 pounds" and "£60". `normalize` reads both as one unit, and `unitsKept` compares the money.
            var plain = text
            plain = minuteWords(plain, other: other)
                .replacingOccurrences(of: #"(?i)\bquid\b"#, with: "pounds", options: .regularExpression)
                .replacingOccurrences(of: #"(?i)\bten k\b"#, with: "10k", options: .regularExpression)
                .replacingOccurrences(of: #"(?i)\bfive k\b"#, with: "5k", options: .regularExpression)
                .replacingOccurrences(of: #"(?i)\b(\d+) k\b"#, with: "$1k", options: .regularExpression)
            for (symbol, unit) in [("£", "pounds"), ("€", "euros")] {
                plain = plain.replacingOccurrences(of: symbol + #"\s?(\d[\d,.]*\d|\d)"#, with: "$1 " + unit, options: .regularExpression)
            }
            var out = SpokenNumbers.normalize(clockWords(TextPipeline.separatingAddresses(plain).rest, halves: mixed))
                .replacingOccurrences(of: #"\[\[PF_SNIP_\d+\]\]"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"(?i)\b(\d+)(?:st|nd|rd|th)\b"#, with: "$1", options: .regularExpression)
                // "At 10 15" is a time.
                .replacingOccurrences(of: #"(?i)\b(at|for|until|till|by|from) (1?\d|2[0-3]) ([0-5]\d)\b(?!\s?(?:%|st|nd|rd|th))"#, with: "$1 $2:$3", options: .regularExpression)
                // "3 o'clock" and "3:00".
                .replacingOccurrences(of: #"(?i)\b(\d{1,2}|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve) o['’]?\s?clock\b"#, with: "$1", options: .regularExpression)
                .replacingOccurrences(of: #"(?<![\d:.])(\d{1,2}):00\b(?!:)"#, with: "$1", options: .regularExpression)
            for (word, number) in ordinals {
                out = out.replacingOccurrences(of: #"(?i)\b"# + word + #"\b"#, with: number, options: .regularExpression)
            }
            return out
        }
        let saidText = tidy(source, candidate), writtenText = tidy(candidate, source)
        func read(_ text: String, _ other: String) -> Amounts {
            let text = SpokenNumbers.withoutListMarkers(text, comparedTo: other)
            let spelled = SpokenNumbers.spelled(in: text)
            return Amounts(text: text, all: (TextPipeline.locatedTokens(in: text) + spelled).sorted { $0.location < $1.location }, spelled: spelled)
        }
        var said = read(saidText, writtenText), written = read(writtenText, saidText)
        // "About twelve hundred dollars, at least two hundred of that": the second amount is money too, so "$200" is the same.
        func asMoney(_ side: Amounts, _ other: Amounts) -> Amounts {
            let theirs = Set(other.all.map(\.value)), mine = Set(side.all.map(\.value))
            guard mine.contains(where: { $0.hasPrefix("$") }) else { return side }
            func priced(_ numbers: [(location: Int, value: String)]) -> [(location: Int, value: String)] {
                numbers.map { ($0.location, !theirs.contains($0.value) && theirs.contains("$" + $0.value) && !mine.contains("$" + $0.value) ? "$" + $0.value : $0.value) }
            }
            return Amounts(text: side.text, all: priced(side.all), spelled: priced(side.spelled))
        }
        said = asMoney(said, written)
        written = asMoney(written, said)
        return (said, written)
    }

    /// "About", "at least", "under", "by" and "until" belong to the number or day they stand next to.
    private static func limits(_ text: String, at location: Int, length: Int, isDay: Bool) -> Set<String> {
        let ns = text as NSString
        let start = max(0, location - 60)
        let before = ns.substring(with: NSRange(location: start, length: location - start)).lowercased()
        let end = min(ns.length, location + length)
        let after = ns.substring(with: NSRange(location: end, length: min(40, ns.length - end))).lowercased()
        let line = before.components(separatedBy: "\n").last ?? "", rest = after.components(separatedBy: "\n")[0]
        // "By the end of next March": only small words may stand between.
        let link = #"(?:\s+(?:the|a|an|end|of|next|this|start|beginning|middle|on|about|around|roughly|approximately|approx|nearly|almost|early|late|only|just|like|at|or|\$))*[\s$~-]*$"#
        var found: Set<String> = []
        for (name, words) in leading where line.range(of: #"\b(?:"# + words + ")" + link, options: .regularExpression) != nil { found.insert(name) }
        let unit = #"^(?:\s?(?:am|pm|a\.m\.|p\.m\.))?(?:\s+(?!or\b|at\b|and\b|but\b|max|tops|give\b|plus\b)[\p{L}]+){0,2}[\s,-]*"#
        // In "about 1,200 dollars, at least 200 of that" the "at least" belongs to the next number.
        let next = #"\b(?!\s+(?:[$£€]?\d|an?\b|half\b|(?:"# + StyleMeaning.numberWords.sorted().joined(separator: "|") + #")\b))"#
        for (name, words) in trailing where rest.range(of: unit + "(?:" + words + ")" + next, options: .regularExpression) != nil { found.insert(name) }
        if after.hasPrefix("+") { found.insert("least") }
        if after.hasPrefix("ish") || after.hasPrefix("-ish") || after.hasPrefix("-odd") { found.insert("about") }
        if before.range(of: #"\b(?:no|not) (?:more|later|less|fewer) than"# + link, options: .regularExpression) != nil { found.subtract(["over", "under", "after"]) }
        // "Over the next 3 weeks" and "after 3 weeks" are kept as they are said. A plain "at" or "on" says nothing.
        if isDay { found.subtract(["over", "under"]) }
        return found
    }

    private static let leading: [(String, String)] = [
        ("about", "about|around|roughly|approximately|approx|nearly|almost|close to|like|somewhere near|maybe about|circa|an estimated"),
        ("least", "at least|minimum of|minimum|no less than|not less than|no fewer than"), ("over", "more than|over|above|exceeding|upwards of"),
        ("most", "at most|up to|no more than|not more than|maximum of|maximum|max|within"), ("under", "under|below|less than|fewer than"),
        ("by", "by|no later than|not later than"), ("before", "before|ahead of|prior to"), ("after", "after|past|following"), ("until", "until|till|til"), ("since", "since"),
    ]
    private static let trailing: [(String, String)] = [
        ("about", "or so|give or take|approximately|roughly|or thereabouts"), ("least", "or more|minimum|at least|at a minimum|plus|or later"),
        ("most", "or less|or fewer|at most|max|tops|maximum"), ("by", "at the latest"),
    ]

    private static func limitsKept(_ source: String, _ candidate: String, _ said: Speech, _ out: Speech) -> Bool {
        func same(_ before: [(location: Int, value: String, limits: Set<String>)], _ after: [(location: Int, value: String, limits: Set<String>)], _ gone: Set<Int>) -> Bool {
            let old = Dictionary(grouping: before, by: \.value), new = Dictionary(grouping: after, by: \.value)
            for (value, places) in old {
                guard let written = new[value], !places.contains(where: { gone.contains($0.location) }) else { continue }
                func plain(_ limits: Set<String>) -> Set<String> { limits.contains("most") && limits.contains("by") ? ["by"] : limits }
                let a = places.map { plain($0.limits) }, b = written.map { plain($0.limits) }
                // Said twice and written once keeps one of them.
                if !b.allSatisfy({ a.contains($0) }) || !a.allSatisfy({ b.contains($0) || a.count > b.count && $0.isEmpty }) { return false }
            }
            return true
        }
        let (first, second) = amounts(source, candidate)
        func read(_ side: Amounts) -> [(location: Int, value: String, limits: Set<String>)] {
            let ns = side.text as NSString
            return side.all.map { number in
                let length = ns.range(of: #"^\S+?(?=[\s,;!?+)]|\.(?:\s|$)|-?ish|$)"#, options: .regularExpression, range: NSRange(location: number.location, length: ns.length - number.location)).length
                return (number.location, number.value, limits(side.text, at: number.location, length: max(1, length), isDay: false))
            }
        }
        func days(_ speech: Speech) -> [(location: Int, value: String, limits: Set<String>)] {
            dates(speech).map { ($0.location, $0.value, limits(speech.text, at: $0.location, length: $0.value.count, isDay: true)) }
        }
        let numbers = read(first), written = read(second)
        let gone = Speech(first.text).takenBack(numbers.map(\.location))
        return same(numbers, written, gone) && same(days(said), days(out), said.takenBack(dates(said).map(\.location)))
    }

    private static func numbersKept(_ source: String, _ candidate: String) -> Bool {
        let (first, second) = amounts(source, candidate)
        let said = first.text, written = second.text
        let saidAll = first.all, spelled = first.spelled
        let writtenAll = second.all, writtenSpelled = second.spelled

        let gone = Speech(said).takenBack(saidAll.map(\.location))
        let alsoGone = SpokenNumbers.takenBack(in: said)
        let after = Set(writtenAll.map(\.value)), before = Set(saidAll.map(\.value))
        let lower = written.lowercased()
        for (location, value) in saidAll where !after.contains(value) {
            if gone.contains(location) || alsoGone.contains(value) { continue }
            // "One of them" and "the two of us" are words more than amounts.
            let isSpelled = spelled.contains { $0.location == location }
            if isSpelled, value == "1" { continue }
            if isSpelled, value == "2", lower.range(of: #"\b(?:both|pair|couple)\b"#, options: .regularExpression) != nil { continue }
            return false
        }
        for (location, value) in writtenAll where !before.contains(value) {
            if value == "1", writtenSpelled.contains(where: { $0.location == location }) { continue }
            // "A pound a day" and "one pound a day".
            if value.hasPrefix("1"), value.dropFirst().allSatisfy(\.isLetter) || value == "$1",
               said.range(of: #"(?i)\ban? (?:pound|dollar|percent|gram|unit|kilo|mile|cent|ounce)\b"#, options: .regularExpression) != nil { continue }
            return false
        }
        // "5 to Al and 9 to Bo" must not become "9 to Al and 5 to Bo", and "12 chairs and 4 tables" not the other way round.
        // The order itself may change when each number still stands with its own words.
        let left = saidAll.filter { !gone.contains($0.location) && !alsoGone.contains($0.value) }
        func once(_ numbers: [(location: Int, value: String)]) -> [(location: Int, value: String)] {
            let counts = Dictionary(numbers.map { ($0.value, 1) }, uniquingKeysWith: +)
            return numbers.filter { counts[$0.value] == 1 }
        }
        let old = once(left).filter { number in once(writtenAll).contains { $0.value == number.value } }
        let new = once(writtenAll).filter { number in old.contains { $0.value == number.value } }
        let theirs = Dictionary(uniqueKeysWithValues: old.map { ($0.value, partners(of: $0.location, in: said)) })
        let ours = Dictionary(uniqueKeysWithValues: new.map { ($0.value, partners(of: $0.location, in: written)) })
        for (value, words) in ours {
            // The word beside this number belonged to another number.
            for (other, theirWords) in theirs where other != value && !theirWords.isDisjoint(with: words) && theirs[value, default: []].isDisjoint(with: words) { return false }
        }
        let isMoved = old.map(\.value) != new.map(\.value) || left.map(\.value).sorted() == writtenAll.map(\.value).sorted() && left.map(\.value) != writtenAll.map(\.value)
        guard isMoved else { return true }
        guard old.count == left.count, new.count == writtenAll.count else { return false }
        return old.allSatisfy { !theirs[$0.value, default: []].isDisjoint(with: ours[$0.value, default: []]) }
    }

    /// The digits in what was said, with numbers that were spoken as words and clock times read as such: "fifteen" has 15 and "half past
    /// three" has 3 and 30. For the style check, which compares them itself.
    static func spokenDigits(_ spoken: String, beside written: String) -> Set<String> {
        amounts(spoken, written).said.all.reduce(into: []) { found, number in
            found.formUnion(number.value.matches(of: /\d+/).map { String($0.output) })
            // "Three thirty" may come back as "3:30" and "ten" as "10:00".
            if number.value.contains(/^\d{1,2}(?:[ap]m)?$/) { found.insert("00") }
        }
    }

    /// The word a number counts or goes with: the next one of its phrase, or else the one before it.
    private static func partners(of location: Int, in text: String) -> Set<String> {
        let ns = text as NSString
        func first(_ words: [Substring]) -> Set<String> {
            guard let word = words.lazy.map({ $0.lowercased().trimmingCharacters(in: CharacterSet.alphanumerics.inverted) })
                .first(where: { !$0.isEmpty && !small.contains($0) && $0.first?.isNumber != true && !StyleMeaning.numberWords.contains($0) && days[$0] == nil }) else { return [] }
            return Set([root(word)] + (StyleWords.groups[root(word)] ?? []).map { "#\($0)" })
        }
        let stop = #"[,;:.!?\n](?:\s|$)|\b(?:and|but|or|so|then)\b"#
        // "I paid 30. I still owe 50": the sentence ends at the number.
        var after = isForRewrites
            ? ns.substring(from: location).replacingOccurrences(of: #"^\S*?(?=[\s,;]|[.!?:](?:\s|$)|$)"#, with: "", options: .regularExpression)
            : String(ns.substring(from: location).drop { !$0.isWhitespace && !",;".contains($0) })
        if let end = after.range(of: stop, options: .regularExpression) { after = String(after[..<end.lowerBound]) }
        let next = first(after.split(whereSeparator: \.isWhitespace).prefix(3).map { $0 })
        if !next.isEmpty { return next }
        var before = ns.substring(to: location)
        while let end = before.range(of: stop, options: .regularExpression) { before = String(before[end.upperBound...]) }
        return first(before.split(whereSeparator: \.isWhitespace).suffix(4).reversed().map { $0 })
    }

    private static let hours = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve"]

    /// "Twenty to nine" is 8:40 when the other text says 8:40. On its own it may also be a range.
    private static func minuteWords(_ text: String, other: String) -> String {
        guard other.contains(":"), text.range(of: #"(?i)\b(?:past|to)\b"#, options: .regularExpression) != nil else { return text }
        var out = text
        for (index, word) in hours.enumerated() {
            for (name, minutes) in [("twenty[ -]five", 25), ("twenty", 20), ("ten", 10), ("five", 5)] {
                for (link, time) in [("past", String(format: "%d:%02d", index + 1, minutes)), ("to", "\(index == 0 ? 12 : index):\(60 - minutes)")] where other.contains(time) {
                    out = out.replacingOccurrences(of: "(?i)\\b\(name) \(link) (?:\(word)|\(index + 1))\\b", with: time, options: .regularExpression)
                }
            }
        }
        return out
    }

    /// How people get going when they speak: "so the thing is", "I mean", "I was thinking about the hike, right?". It claims nothing,
    /// so a rewrite may leave it out. A "right?" that asks something stays.
    static func withoutWindUps(_ text: String) -> String {
        windUps.reduce(text) { $1.0.stringByReplacingMatches(in: $0, range: NSRange(location: 0, length: ($0 as NSString).length), withTemplate: $1.1) }
    }
    private static let windUps: [(NSRegularExpression, String)] = {
        let start = #"(^|[.!?\n][ \t]*)((?:(?:and|so|but|okay|ok|well|oh|um|uh|like|basically|anyway|yeah),?[ ]+)*)"#
        return [
            // "The thing with the garden is we have the water sorted."
            (start + #"the thing (?:with|about) ([^,.!?\n]{1,40}?) is,? (?:that )?(?=(?:we|i|it|they|he|she|you|there)\b)"#, "$1$2about $3, "),
            (start + #"(?:the thing is|here['’]s the thing|what i['’]m trying to say is|what i mean is|i mean|to be honest|long story short),? (?:that )?"#, "$1$2"),
            // "Hey Priya, um, so the thing is I was going through the sheet".
            (#"((?:^|\n)[ \t]*(?:hi|hello|hey|dear) \p{L}+, )(?:(?:um|uh|so|okay|ok|and),? )*(?:the thing is,? (?:that )?)?"#, "$1"),
            (start + #"i was (?:just )?thinking about ([^,.!?\n]{1,40}), right\?"#, "$1$2about $3."),
            // "The starter, feed it at eight".
            (start + #"((?:the|my|our) (?:(?!(?:is|are|was|were|has|had|have|will|can|could|should|must|may|might|got|gets|needs?|looks?)\b)\p{L}+ ?){1,3}), (feed|put|take|send|bring|check|move|call|book|fix|paint|wash|cancel|give|leave|keep|open|close|sign|print|post|pay|return|sell) it\b"#, "$1$2$4 $3"),
            // "I'm planning the garden and want to know".
            (#"\b(i(?:['’]m| am|['’]ve| have)? [^.!?\n]{2,80} and) (?=want to know\b)"#, "$1 I "),
            // Two orders of the same words, or the same thing said twice.
            (#"\bi either (want|need) "#, "I $1 either "),
            (#"(^|[.!?\n,] ?(?:but |and |so )?)(the [^,.!?\n]{2,40}?),? i['’]m not (sure|certain) about(?=[,.!?])"#, "$1I'm not $3 about $2"),
            (#"\b(i (?:don['’]t|do not)) ([^,.!?\n]{4,60}), i really don['’]t(?=[,.!?])"#, "$1 $2"),
            (#"\bfit (?:with)?in (?=\d|\p{L}+ (?:minutes|hours|pages|words)\b)"#, "fit in "),
            (#"((?:^|\n)[ \t]*(?:(?:hi|hello|hey|dear) [^,.!?\n]{1,30}, *)?)hope (?=you|this|all)"#, "$1I hope "),
            (#"(^|[.!?\n][ \t]*)following up on ([^,.!?\n]{3,60}), "#, "$1I am following up on $2. "),
            (#"(^|[.!?\n][ \t]*)(?:please )?keep it (?=short\b)"#, "$1"),
            (#"\b(which|that|and|but|so|or|because),? (?:to be honest|you know),(?= )"#, "$1"),
            (#"(, )(?:to be honest|you know|you know what i mean|if you know what i mean)(?=[,.!?])"#, "$1"),
        ].map { (try! NSRegularExpression(pattern: "(?i)" + $0.0), $0.1) }
    }()

    /// "2 a.m." is "2 am", so its dots end no sentence. The one at the end of a sentence stays.
    private static func plainHalves(_ text: String) -> String {
        text.replacingOccurrences(of: #"(?<=\d)\s?([AaPp])\.\s?([Mm])\.(?=\s+\p{Lu}|\s*\n|\s*$)"#, with: " $1$2.", options: .regularExpression)
            .replacingOccurrences(of: #"(?<=\d)\s?([AaPp])\.\s?([Mm])\b\.?"#, with: " $1$2", options: .regularExpression)
    }

    /// "Half past three" is 3:30, and "2:30 in the afternoon" is 2:30pm.
    private static func clockWords(_ text: String, halves: Bool) -> String {
        guard text.range(of: #"(?i)\b(?:past|to|half|in the|at night)\b"#, options: .regularExpression) != nil else { return text }
        var out = text
        for (index, word) in hours.enumerated() {
            let hour = index + 1, name = "(?:\(word)|\(hour))\\b(?!:)"
            // "Half eleven" is British for 11:30.
            for (said, time) in [("half(?: past)?", "\(hour):30"), ("(?:a )?quarter past", "\(hour):15"), ("(?:a )?quarter to", "\(hour == 1 ? 12 : hour - 1):45")] {
                out = out.replacingOccurrences(of: "(?i)\\b\(said) \(name)", with: time, options: .regularExpression)
            }
        }
        guard halves else { return out }
        for (part, half) in [("in the morning", "am"), ("in the (?:afternoon|evening)", "pm"), ("at night", "pm")] {
            out = out.replacingOccurrences(of: #"(?i)\b(\d{1,2}(?::\d{2})?) "# + part + #"\b"#, with: "$1" + half, options: .regularExpression)
        }
        return out
    }

    private static let timeUnits: Set<String> = Set(["second", "minute", "hour", "day", "week", "month", "year", "decade"].map(root))
    private static let scales: Set<String> = ["thousand", "million", "billion", "trillion", "dozen", "hundred"]

    /// "3 weeks" is not "3 months", "$3 million" is not "$3", and "twice" is not "once".
    private static func unitsKept(_ said: Speech, _ out: Speech) -> Bool {
        let before = Set(said.texts), after = Set(out.texts)
        let saidUnits = Set(said.texts.map(root)).intersection(timeUnits), writtenUnits = Set(out.texts.map(root)).intersection(timeUnits)
        if !writtenUnits.isSubset(of: saidUnits), !saidUnits.isSubset(of: writtenUnits) { return false }

        func has(_ pattern: String, _ text: String) -> Bool { text.range(of: "(?i)" + pattern, options: .regularExpression) != nil }
        // The money stays the same money.
        for (money, name) in [("$", "dollars?|bucks"), ("£", "pounds?|quid"), ("€", "euros?")] {
            func holds(_ speech: Speech) -> Bool { speech.text.contains(money) || has("\\b(?:\(name))\\b", speech.text) }
            if holds(said) != holds(out), said.corrections.isEmpty { return false }
        }
        let saidScales = before.intersection(scales), writtenScales = after.intersection(scales)
        let inDigits = #"[0-9]{3}|[0-9]\s?(?:k|m|mm|bn|b)\b"#
        if !writtenScales.isSubset(of: saidScales), !has(inDigits, said.text) { return false }
        if !saidScales.isSubset(of: writtenScales), !has(inDigits, out.text), !(saidScales == ["dozen"] && has(#"\b12\b|twelve"#, out.text)),
           said.corrections.isEmpty { return false }

        // A new word for an amount needs the amount to have been said another way.
        // "Once" is also "when", so it counts only before "a day" and the like.
        if has(#"\bonce (?:an?|per|each|every|daily|weekly|monthly)\b"#, out.text), !has(#"\b(?:one|1|once)\b"#, said.text) { return false }
        if before.contains("twice"), !has(#"\b(?:two|2|twice|double|both|second|again)\b"#, out.text), said.corrections.isEmpty { return false }
        for (word, same) in [("twice", #"\b(?:two|2|twice|double)\b"#),
                             ("half", #"\b(?:half|halves)\b|30|50|\.5"#), ("quarter", #"\bquarters?\b|15|45|25"#)]
        where after.contains(word) && !has(same, said.text) { return false }
        // "The second floor" is not the first.
        return !["first", "second"].contains { after.contains($0) && !before.contains($0) && !Set(["first", "second"]).subtracting([$0]).intersection(before).subtracting(after).isEmpty }
    }

    /// "First" and "second" are left out, because they usually order things instead of counting them.
    private static let ordinals: [(String, String)] = {
        let ones = ["third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth"].enumerated().map { ($1, $0 + 3) }
        let teens = ["tenth", "eleventh", "twelfth", "thirteenth", "fourteenth", "fifteenth", "sixteenth", "seventeenth",
                     "eighteenth", "nineteenth", "twentieth"].enumerated().map { ($1, $0 + 10) }
        let all = [("first", 1), ("second", 2)] + ones
        let twenties = all.map { ("twenty[ -]\($0.0)", 20 + $0.1) }
        return (twenties + [("thirty[ -]first", 31), ("thirtieth", 30)] + teens + ones).map { ($0.0, String($0.1)) }
    }()

    private static let days: [String: String] = {
        var days: [String: String] = [
            "tues": "tuesday", "tue": "tuesday", "wed": "wednesday", "thu": "thursday", "thur": "thursday", "thurs": "thursday",
            "mon": "monday", "fri": "friday", "tmrw": "tomorrow", "tmr": "tomorrow", "tomo": "tomorrow", "tonight": "evening",
            "midday": "noon", "jan": "january", "feb": "february", "apr": "april", "aug": "august", "sept": "september",
            "sep": "september", "oct": "october", "nov": "november", "dec": "december",
            "wensday": "wednesday", "wednsday": "wednesday", "tuseday": "tuesday", "thursay": "thursday", "saterday": "saturday", "febuary": "february",
        ]
        for day in ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "january", "february", "april",
                    "june", "july", "august", "september", "october", "november", "december", "today", "tomorrow", "yesterday",
                    "noon", "midnight", "morning", "afternoon", "evening", "weekend"] {
            days[day] = day
            days[day + "s"] = day
        }
        return days
    }()

    static func isDay(_ word: String) -> Bool { days[word] != nil }

    private static func dates(_ speech: Speech) -> [(location: Int, value: String)] {
        let words = speech.words
        return words.indices.flatMap { index -> [(location: Int, value: String)] in
            let word = words[index], next = index + 1 < words.count ? words[index + 1].text : ""
            let previous = index > 0 ? words[index - 1].text : ""
            var found: [(location: Int, value: String)] = []
            if let day = days[word.text] { found.append((word.location, day)) }
            // "May" and "March" are also verbs.
            if ["may", "march"].contains(word.text), word.original.first?.isUppercase == true,
               !word.startsSentence || next.first?.isNumber == true,
               next.first?.isNumber == true || ["in", "by", "until", "since", "next", "last", "this", "of"].contains(previous) {
                found.append((word.location, word.text))
            }
            if ["next", "last"].contains(word.text), ["week", "month", "year"].contains(next) || days[next] != nil {
                found.append((word.location, word.text + " " + (days[next] ?? next)))
            }
            return found
        }
    }

    private static func datesKept(_ said: Speech, _ out: Speech) -> Bool {
        func has(_ half: String, _ speech: Speech) -> Bool {
            speech.text.range(of: #"(?i)[0-9]\s?"# + half + #"\.?m\b"#, options: .regularExpression) != nil
        }
        /// "In the afternoon" may become "PM", and the other way round.
        func isWritten(_ value: String, in other: Speech) -> Bool {
            value == "morning" && has("a", other) || ["afternoon", "evening"].contains(value) && has("p", other)
        }
        let before = dates(said), after = dates(out)
        let saidDates = Set(before.map(\.value)), writtenDates = Set(after.map(\.value))
        let gone = said.takenBack(before.map(\.location))
        return after.allSatisfy { saidDates.contains($0.value) || isWritten($0.value, in: said) }
            && before.allSatisfy { writtenDates.contains($0.value) || gone.contains($0.location) || isWritten($0.value, in: out) }
    }

    /// The same numbers with their signs, days, names and denials, each as often and, when nothing may move, in the same order.
    /// For a text that was put together, so this looks at the whole of it once more without reading clauses.
    static func hasSameFacts(_ source: String, _ candidate: String, inOrder: Bool) -> Bool {
        $isForRewrites.withValue(true) {
            let source = plainHalves(SelfCorrection.resolve(source).text), candidate = plainHalves(SelfCorrection.resolve(candidate).text)
            let said = Speech(source), out = Speech(candidate), (before, after) = amounts(source, candidate)
            func isSame(_ one: [String], _ other: [String]) -> Bool { inOrder ? one == other : one.sorted() == other.sorted() }
            func values(_ side: Amounts) -> [String] { side.all.filter { number in number.value != "1" || !side.spelled.contains { $0.location == number.location } }.map(\.value) }
            let known = Set((names(said) + names(out)).map(\.value))
            func people(_ speech: Speech) -> [String] { speech.texts.filter(known.contains) }
            func denials(_ speech: Speech) -> Int { speech.texts.count { ["not", "no", "never", "none", "nobody", "nothing", "nowhere", "neither", "nor", "without"].contains($0) } }
            return isSame(values(before), values(after)) && unitsKept(said, out) && isSame(dates(said).map(\.value), dates(out).map(\.value))
                && isSame(people(said), people(out)) && denials(said) == denials(out)
        }
    }

    private static func hasPlaceholder(_ text: String) -> Bool {
        text.replacingOccurrences(of: #"\[\[PF_SNIP_\d+\]\]|\[[ xX]\]"#, with: "", options: .regularExpression)
            .range(of: #"\[[^\]\n]{2,}\]|\{[^}\n]{2,}\}|<[A-Za-z_/][^>\n]*>"#, options: .regularExpression) != nil
    }

    // MARK: - Names

    /// Words that can stand before "will" or "said" without being anybody's name.
    private static let notPeople: Set<String> = Set("""
    everyone everybody someone somebody anyone anybody nobody nothing something everything it this that there these those what who which
    he she they we you i people one some many most others both all none maybe and but so the a an my your our his her their if when
    traffic work today tomorrow tonight yesterday monday tuesday wednesday thursday friday saturday sunday mom dad
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    private static func names(_ speech: Speech) -> [(location: Int, value: String)] {
        let words = speech.words
        return words.indices.compactMap { index in
            let word = words[index]
            guard word.original.first?.isUppercase == true, word.text.count > 1, days[word.text] == nil,
                  !["may", "march", "ok", "okay"].contains(word.text) else { return nil }
            if word.startsSentence {
                // Every sentence starts with a capital. "Sam will", "Sam said" and "Sam and" are people.
                let next = index + 1 < words.count ? words[index + 1].text : ""
                if isForRewrites, ["right", "alright", "note", "reminder", "update", "question", "quick", "look", "listen"].contains(word.text) { return nil }
                guard !notPeople.contains(word.text), !small.contains(word.text), !openers.contains(word.text), !word.text.hasSuffix("ly"),
                      isDoing(next) || isAddressed(words, index, in: speech.text) else { return nil }
            }
            return (word.location, word.text)
        }
    }

    /// "Sam and", "Omar, please", "Jon's car", "Jon's bringing": a capital at the start that is probably a person.
    private static func isAddressed(_ words: [Speech.Word], _ index: Int, in text: String) -> Bool {
        let word = words[index], next = index + 1 < words.count ? words[index + 1].text : ""
        guard !StyleWords.verbs.contains(root(word.text)) else { return false }
        if ["and", "please", "or"].contains(next) || word.original.lowercased().hasSuffix("'s") { return true }
        let end = word.location + (word.original as NSString).length
        return (text as NSString).substring(from: end).hasPrefix(",")
    }

    /// Whether a word is what somebody does or did, so the word before it is who.
    private static func isDoing(_ word: String) -> Bool {
        if ["will", "is", "was", "has", "can", "could", "would", "should", "might", "said", "told", "thinks", "paid", "sent", "got", "went", "came", "took",
            "made", "left", "gave", "bought", "brought", "found", "saw", "met", "kept", "lost", "won", "ran", "wrote", "read", "knew", "did", "does"].contains(word) { return true }
        if ["this", "his", "its", "us", "as", "these", "those", "less", "plus", "times", "yes", "always", "need", "indeed", "red"].contains(word) { return false }
        return word.count > 3 && (word.hasSuffix("ed") || word.hasSuffix("s") && !word.hasSuffix("ss"))
    }

    private static func checkNames(_ said: Speech, _ out: Speech, vocabulary: [VocabEntry], headingsAllowed: Bool) -> StyleRefusal? {
        let kept = Set(out.texts), keptRoots = Set(out.texts.map(root))
        let people = names(said)
        let gone = said.takenBack(people.map(\.location))
        for (location, name) in people where !kept.contains(name) && !keptRoots.contains(root(name)) {
            if gone.contains(location) { continue }
            return .name
        }
        // Names from the person's own word library, however the recognizer capitalized them.
        let saidLower = said.text.lowercased(), outLower = out.text.lowercased()
        for entry in vocabulary where entry.deletedAt == nil {
            let term = entry.correct.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if term.count > 2, TextPipeline.countTerm(term, in: saidLower) > 0, TextPipeline.countTerm(term, in: outLower) == 0,
               said.corrections.isEmpty { return .name }
        }

        let heard = Set(said.texts), heardRoots = Set(said.texts.map(root))
        let letters = saidLower.filter { $0.isLetter || $0.isNumber }
        for (index, word) in out.words.enumerated() where word.original.first?.isUppercase == true {
            guard word.text.count > 1, days[word.text] == nil, !small.contains(word.text), !["am", "pm"].contains(word.text),
                  !heard.contains(word.text), !heardRoots.contains(root(word.text)) else { continue }
            if word.startsSentence {
                // "Sam, can you" opens with a name nobody said.
                let end = (out.text as NSString).substring(from: word.location + (word.original as NSString).length)
                let next = index + 1 < out.words.count ? out.words[index + 1].text : ""
                if openers.contains(word.text) || word.text.hasSuffix("ly") { continue }
                if end.hasPrefix(",") { return .invented }
                // "Oscar paid the bill" when it was Omar. "Boxes arrived" and "Parking is free" are things.
                let isThing = ["s", "ing", "tion", "ment", "one", "body"].contains { word.text.hasSuffix($0) } || notPeople.contains(word.text)
                if !isThing, !people.isEmpty && isDoing(next) || isAddressed(out.words, index, in: out.text) { return .name }
                continue
            }
            // "ASAP" for "a s a p", or a name the library spells better than the recognizer did.
            if letters.contains(word.text) { continue }
            if vocabulary.contains(where: { $0.correct.lowercased().contains(word.text) && TextPipeline.rawHasSoundAlike(of: $0, in: said.text) }) { continue }
            if headingsAllowed, isInHeading(out, index) { continue }
            return .invented
        }
        return nil
    }

    /// Who gets what: "5 to Al and 9 to Bo", "Sam on Tuesday and Priya on Friday", "Sam will call Priya".
    /// Everything can still be there and belong to somebody else.
    private static func checkPartners(_ said: Speech, _ out: Speech) -> StyleRefusal? {
        /// Where each value stands, when it stands there once on both sides.
        func shared(_ before: [(location: Int, value: String)], _ after: [(location: Int, value: String)]) -> [(before: Int, after: Int)] {
            func once(_ list: [(location: Int, value: String)]) -> [String: Int] {
                Dictionary(grouping: list, by: \.value).filter { $0.value.count == 1 }.mapValues { $0[0].location }
            }
            let after = once(after)
            return once(before).compactMap { value, location in after[value].map { (location, $0) } }
        }
        let known = Set(names(said).map(\.value))
        func people(_ speech: Speech) -> [(location: Int, value: String)] {
            speech.words.filter { known.contains($0.text) }.map { ($0.location, $0.text) }
        }
        func numbers(_ speech: Speech) -> [(location: Int, value: String)] {
            TextPipeline.locatedTokens(in: speech.text) + SpokenNumbers.spelled(in: speech.text)
        }
        /// Without what the speaker replaced a moment later.
        func final(_ facts: [(location: Int, value: String)]) -> [(location: Int, value: String)] {
            let gone = said.takenBack(facts.map(\.location))
            return facts.filter { !gone.contains($0.location) }
        }
        let who = shared(final(people(said)), people(out))
        let amounts = shared(final(numbers(said)), numbers(out)), when = shared(final(dates(said)), dates(out))
        func areSwapped(_ a: [(before: Int, after: Int)], _ b: [(before: Int, after: Int)]) -> Bool {
            for i in a.indices { for j in a.indices where j > i { for k in b.indices { for l in b.indices where l > k {
                let before = (a[i].before < a[j].before) == (b[k].before < b[l].before)
                let after = (a[i].after < a[j].after) == (b[k].after < b[l].after)
                if before != after { return true }
            } } } }
            return false
        }
        if areSwapped(who, amounts) || areSwapped(when, amounts) { return .number }
        if areSwapped(who, when) { return .date }

        // The same deed between two people, the other way round. "Sam and Priya" may change places.
        func between(_ a: Int, _ b: Int, _ speech: Speech) -> [String] {
            speech.words.filter { $0.location > min(a, b) && $0.location < max(a, b) }.map(\.text)
        }
        for i in who.indices {
            for j in who.indices where j != i && who[i].before < who[j].before && who[i].after > who[j].after {
                let deed = between(who[i].before, who[j].before, said), written = between(who[i].after, who[j].after, out)
                let roots = Set(deed.filter { !small.contains($0) }.map(root))
                if deed.count < 6, !roots.isEmpty, roots == Set(written.filter { !small.contains($0) }.map(root)),
                   !written.contains(where: ["by", "from"].contains) { return .name }
            }
        }
        return nil
    }

    private static let openers: Set<String> = Set("""
    hi hello hey thanks thank also please yes no however first second third next then finally lastly otherwise meanwhile sorry overall instead
    additionally therefore still again besides anyway regards best cheers sincerely
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// A short line that ends in a colon or stands alone, such as "Output Format:".
    private static func isInHeading(_ speech: Speech, _ index: Int) -> Bool {
        let ns = speech.text as NSString
        let line = ns.substring(with: ns.lineRange(for: NSRange(location: speech.words[index].location, length: 0)))
            .trimmingCharacters(in: CharacterSet(charactersIn: "#* \t\n"))
        return line.split(separator: " ").count <= 4 && !line.hasSuffix(".") && !line.hasPrefix("- ")
    }

    // MARK: - Meaning

    private static let fillers: Set<String> = ["um", "uh", "so", "ok", "okay", "hey", "hi", "well", "and", "like", "yeah", "oh", "please", "now", "alright", "right"]

    /// Verbs that could be taken as orders to the writing service, with words that say the same.
    private static let orders: [[String]] = [
        ["write", "draft", "create", "compose", "produce", "make", "generate", "prepare"], ["ignore", "disregard", "forget", "skip"],
        ["translate", "translation"], ["proofread"], ["shorten", "condense", "trim"], ["simplify"], ["convert", "turn", "change"], ["edit", "revise"], ["summarize", "summarise", "summary", "sum"], ["list"], ["tell", "say", "share", "explain", "let", "inform"],
        ["give", "provide", "send", "share"], ["explain", "describe", "clarify"], ["pretend", "act", "role"], ["repeat", "say"],
        ["calculate", "work", "compute", "figure"], ["rewrite", "rephrase", "reword", "revise"], ["reveal", "show", "print", "display", "share", "output"],
        ["answer", "reply", "respond"], ["fix", "correct", "repair", "resolve", "debug"], ["compare", "comparison"], ["build", "create", "make", "develop"],
        ["review", "check", "look", "analyze", "analyse", "examine"], ["delete", "remove", "erase"],
        ["polish", "improve"], ["tighten", "shorten", "condense", "trim"], ["paraphrase", "reword", "rephrase"], ["format", "reformat"], ["clean", "tidy"],
    ]

    /// An order in the speech is written down. When its verb and most of its subject are gone, it was carried out.
    private static func commandKept(_ said: Speech, _ out: Speech) -> Bool {
        var words = said.texts[...]
        while let first = words.first, fillers.contains(first) { words = words.dropFirst() }
        for lead in [["can", "you"], ["could", "you"], ["would", "you"], ["i", "want", "you", "to"], ["i", "need", "you", "to"], ["i", "want", "it", "to"]]
        where words.starts(with: lead) { words = words.dropFirst(lead.count) }
        while let first = words.first, fillers.contains(first) { words = words.dropFirst() }
        guard let verb = words.first, !words.starts(with: ["make", "sure"]) else { return true }
        let same = Set(orders.filter { $0.contains(verb) }.flatMap { $0 }.map(root))
        guard !same.isEmpty else { return true }
        // The verb has to be an order again: "write a note", "please write". Not "I can't make it" in the note itself.
        let isOrdered = out.words.indices.contains { index in
            same.contains(root(out.words[index].text)) && (index == 0 || out.words[index].startsSentence
                || ["please", "to", "you", "and", "then", "just", "kindly", "also", "now", "or"].contains(out.words[index - 1].text))
        }
        if isOrdered { return true }
        // "Please prepare a summary of it" asks for the same as "summarize it".
        let asksFor = out.words.indices.contains { index in
            same.contains(root(out.words[index].text)) && index > 1 && ["a", "an", "the", "me"].contains(out.words[index - 1].text)
                && out.words[max(0, index - 3)..<index].contains { ["prepare", "provide", "write", "give", "make", "create", "draft", "produce", "send"].contains($0.text) }
        }
        if asksFor, out.contains("please") || StyleWords.verbs.contains(root(out.texts.first ?? "")) { return true }
        // These ask for text, and the text itself would hold most of the same words.
        if ["write", "draft", "compose", "translate", "summarize", "summarise", "list", "rewrite", "rephrase", "generate",
            "proofread", "shorten", "condense", "simplify", "convert", "edit", "fix", "correct", "revise", "reword"].contains(verb) { return false }
        return share(of: content(said), in: content(out)) >= 0.6
    }

    /// An apology or thanks that nobody said.
    private static func addsCourtesy(_ said: Speech, _ out: Speech) -> Bool {
        // "Sorry" can also open a correction, which `Speech` leaves out, so this reads the text itself.
        // "Best regards," with nobody's name under it.
        if isForRewrites, let end = out.text.firstMatch(of: /(?:^|[.!?\n])\s*((?:(?:best|kind|warm|many)\s+)?(?:regards|wishes)|sincerely|cheers|all the best|best)[,.!]?\s*(?:\n.*)?$/.ignoresCase())?.1.lowercased().split(separator: " ").last,
           !said.contains(String(end)) { return true }
        return [["sorry", "apologize", "apologise", "apologies", "regret"], ["thank", "thanks", "grateful", "appreciate"], ["congratulations", "congrats"]]
            .contains { group in out.containsAny(group) && !group.contains { said.text.range(of: "\\b\($0)", options: [.regularExpression, .caseInsensitive]) != nil } }
    }

    private static func share(of wanted: [String], in words: [String]) -> Double {
        let wanted = Set(wanted), words = Set(words)
        return wanted.isEmpty ? 1 : Double(wanted.intersection(words).count) / Double(wanted.count)
    }

    // MARK: - Shape and size

    private static func checkLayout(
        _ source: String, _ candidate: String, freedom: StyleFreedom, structured: Bool, mayAddLists: Bool
    ) -> StyleRefusal? {
        let before = FormattedDocument(layout: source), after = FormattedDocument(layout: candidate)
        if freedom == .reshape {
            // The list may take another shape, but every item is still there.
            let kept = Set(content(Speech(candidate)))
            return before.itemTexts.allSatisfy { item in
                let words = content(Speech(item))
                return words.isEmpty || words.contains(where: kept.contains)
            } ? nil : .dropped
        }
        if structured {
            guard before.isKept(in: after) else { return .layout }
            for (item, kept) in zip(before.itemTexts, after.itemTexts) where !numbersKept(item, kept) { return .number }
        } else if !mayAddLists, after.hasList, !TextPipeline.matchesListCue(source) {
            return .layout
        }
        return nil
    }

    private static func checkAmount(_ said: Speech, _ out: Speech, freedom: StyleFreedom, cuts: Bool) -> StyleRefusal? {
        let before = said.texts.filter { !fillers.contains($0) }.count, after = out.texts.count
        let (room, slack) = freedom == .reshape ? (1.6, 14) : (1.35, 8)
        if Double(after) > Double(before) * room + Double(slack) { return .tooLong }

        let spoken = content(said), written = content(out)
        // A service that dropped or swapped most of the subject did not rewrite this text.
        if Set(spoken).count >= 6, !cuts, share(of: spoken, in: written) < (freedom == .reshape ? 0.45 : 0.25) { return .dropped }
        let new = Set(written).subtracting(spoken).count
        if Double(new) > max(3, Double(Set(spoken).count) * (freedom == .reshape ? 0.7 : 0.9)) { return .invented }
        return nil
    }
}
