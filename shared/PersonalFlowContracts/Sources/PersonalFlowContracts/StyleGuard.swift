import Foundation

/// Why a rewrite was refused. Stored with the dictation as a code and shown as one plain sentence.
public enum StyleRefusal: String, CaseIterable, Sendable {
    case number, name, date, link, literal, negation, doubt, promise, question, command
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
        case .question: "lost your question"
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
        case "word_ratio_low", "empty_polish", "too_short": self = .dropped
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
    static func refusal(
        source: String, candidate: String, freedom: StyleFreedom, structured: Bool = false,
        mayAddLists: Bool = true, vocabulary: [VocabEntry] = []
    ) -> StyleRefusal? {
        let written = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !written.isEmpty else { return .empty }
        let said = Speech(source), out = Speech(written)

        if TextPipeline.separatingAddresses(source).addresses != TextPipeline.separatingAddresses(written).addresses { return .link }
        if !TextPipeline.literalsIntact(source: source, candidate: written) { return .literal }
        if !numbersKept(source, written) { return .number }
        if !datesKept(said, out) { return .date }
        if hasPlaceholder(written), !hasPlaceholder(source) { return .invented }
        if let refusal = checkNames(said, out, vocabulary: vocabulary, headingsAllowed: freedom == .reshape) { return refusal }
        if !negationsKept(said, out) { return .negation }
        if !doubtKept(said, out) { return .doubt }
        if !promisesKept(said, out) { return .promise }
        if !questionsKept(said, out) { return .question }
        if !commandKept(said, out) { return .command }
        if let refusal = checkLayout(source, written, freedom: freedom, structured: structured, mayAddLists: mayAddLists) { return refusal }
        return checkAmount(said, out, freedom: freedom)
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
            corrections = Speech.correction.matches(in: text, range: whole).map { NSMaxRange($0.range) }
            let cues = Speech.correction.matches(in: text, range: whole).map(\.range)
            var words: [Word] = []
            var end = 0
            for match in Speech.word.matches(in: text, range: whole) {
                let gap = ns.substring(with: NSRange(location: end, length: match.range.location - end))
                let starts = end == 0 || gap.contains { ".!?:\n•\"“”".contains($0) } || gap.contains("- ") && gap.contains("\n")
                end = NSMaxRange(match.range)
                // "No wait" is not a "no".
                if cues.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) { continue }
                let original = ns.substring(with: match.range)
                for (index, part) in Speech.opened(original.lowercased()).enumerated() {
                    words.append(Word(text: part, original: index == 0 ? original : part,
                                      location: match.range.location, startsSentence: starts && index == 0))
                }
            }
            self.words = words
        }

        private static let word = try! NSRegularExpression(pattern: #"[\p{L}\p{N}]+(?:'[\p{L}]+)*"#)
        private static let correction = try! NSRegularExpression(
            pattern: #"(?i)\b(?:no,?\s+wait|wait,?\s+no|make\s+that|scratch\s+that|never\s*mind|or\s+rather|(?:oh\s+)?sorry,?(?=\s+(?:at|on|to|for|i\s+mean|not|the|it|that)\b)|i\s+mean|actually,?\s+(?:no|make|wait))\b"#)

        private static func opened(_ word: String) -> [String] {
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
                      locations.contains(where: { $0 >= cue && $0 - cue < 50 }) else { continue }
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

    /// A rough root, so "calls", "calling" and "called" are one word.
    static func root(_ word: String) -> String {
        var word = word
        for ending in ["ations", "ation", "ing", "ied", "ies", "ed", "es", "ly", "s"] where word.count - ending.count >= 3 && word.hasSuffix(ending) {
            word = String(word.dropLast(ending.count))
            if ending == "ied" || ending == "ies" { word += "y" }
            break
        }
        if word.count > 3, let last = word.last, word.dropLast().last == last, !"ls".contains(last) { word.removeLast() }
        if word.count > 3, word.last == "e" { word.removeLast() }
        return word
    }

    /// Words that carry no subject of their own.
    private static let small: Set<String> = Set("""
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

    private static func numbersKept(_ source: String, _ candidate: String) -> Bool {
        func tidy(_ text: String) -> String {
            var out = SpokenNumbers.normalize(TextPipeline.separatingAddresses(text).rest)
                .replacingOccurrences(of: #"\[\[PF_SNIP_\d+\]\]"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"(?i)\b(\d+)(?:st|nd|rd|th)\b"#, with: "$1", options: .regularExpression)
            for (word, number) in ordinals {
                out = out.replacingOccurrences(of: #"(?i)\b"# + word + #"\b"#, with: number, options: .regularExpression)
            }
            return out
        }
        let saidText = tidy(source), writtenText = tidy(candidate)
        let said = SpokenNumbers.withoutListMarkers(saidText, comparedTo: writtenText)
        let written = SpokenNumbers.withoutListMarkers(writtenText, comparedTo: saidText)
        let digits = TextPipeline.locatedTokens(in: said), spelled = SpokenNumbers.spelled(in: said)
        let saidAll = (digits + spelled).sorted { $0.location < $1.location }
        let writtenDigits = TextPipeline.locatedTokens(in: written), writtenSpelled = SpokenNumbers.spelled(in: written)
        let writtenAll = (writtenDigits + writtenSpelled).sorted { $0.location < $1.location }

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
            return false
        }
        // "5 to Al and 9 to Bo" must not become "9 to Al and 5 to Bo".
        guard gone.isEmpty, alsoGone.isEmpty else { return true }
        func once(_ values: [String]) -> Set<String> {
            Set(Dictionary(values.map { ($0, 1) }, uniquingKeysWith: +).filter { $0.value == 1 }.keys)
        }
        let shared = once(saidAll.map(\.value)).intersection(once(writtenAll.map(\.value)))
        return saidAll.map(\.value).filter(shared.contains) == writtenAll.map(\.value).filter(shared.contains)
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
        ]
        for day in ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "january", "february", "april",
                    "june", "july", "august", "september", "october", "november", "december", "today", "tomorrow", "yesterday",
                    "noon", "midnight", "morning", "afternoon", "evening", "weekend"] {
            days[day] = day
            days[day + "s"] = day
        }
        return days
    }()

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
        let before = dates(said), after = Set(dates(out).map(\.value))
        let gone = said.takenBack(before.map(\.location))
        return after.isSubset(of: Set(before.map(\.value)))
            && before.allSatisfy { after.contains($0.value) || gone.contains($0.location) }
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
                guard !notPeople.contains(word.text), !small.contains(word.text),
                      ["will", "said", "says", "is", "was", "has", "wants", "needs", "called", "asked", "told", "thinks"].contains(next) else { return nil }
            }
            return (word.location, word.text)
        }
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
            guard word.text.count > 1, days[word.text] == nil, !small.contains(word.text),
                  !heard.contains(word.text), !heardRoots.contains(root(word.text)) else { continue }
            if word.startsSentence {
                // "Sam, can you" opens with a name nobody said.
                let end = (out.text as NSString).substring(from: word.location + (word.original as NSString).length)
                guard end.hasPrefix(","), !openers.contains(word.text), !word.text.hasSuffix("ly") else { continue }
                return .invented
            }
            // "ASAP" for "a s a p", or a name the library spells better than the recognizer did.
            if letters.contains(word.text) { continue }
            if vocabulary.contains(where: { $0.correct.lowercased().contains(word.text) && TextPipeline.rawHasSoundAlike(of: $0, in: said.text) }) { continue }
            if headingsAllowed, isInHeading(out, index) { continue }
            return .invented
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

    private static let negatives: Set<String> = ["not", "no", "never", "without", "nobody", "nothing", "none", "neither", "nor", "nowhere"]
    /// Other ways to say no.
    private static let refusals: Set<String> = Set("""
    unable unsure uncertain unavailable unnecessary unlikely unless avoid avoids refuse refuses refused decline declined fail fails failed lack lacks
    stop stopped prevent hold instead rather except skip skipped refrain exclude excluding omit cancel canceled cancelled impossible hardly barely
    missing delay only just keep leave free zero remember impossible unaware unclear incomplete absent
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// Sayings that hold a "no" and mean something else.
    private static let sayings: [(String, String)] = [
        ("do not forget", "remember"), ("never forget", "remember"), ("not forget", "remember"), ("no problem", "sure"), ("no worries", "sure"),
        ("not only", "also"), ("why do not", "should"), ("can not wait", "excited"), ("or not", ""), ("if not", "otherwise"),
        ("no doubt", "surely"), ("no matter", "whatever"), ("not to mention", "also"), ("no later than", "by"), ("is not it", ""),
        ("do not you", ""), ("are not you", ""), ("not sure", "unsure"), ("do not know", "unsure"), ("no longer", "not"),
        ("not bad", "good"), ("do not mind", "please"), ("not a problem", "sure"),
    ]

    private static func plain(_ speech: Speech) -> [String] {
        var text = " " + speech.texts.joined(separator: " ") + " "
        for (saying, meaning) in sayings { text = text.replacingOccurrences(of: " \(saying) ", with: " \(meaning) ") }
        return text.split(separator: " ").map(String.init)
    }

    /// What each "not" is about: the first word with a subject after it.
    private static func denied(_ words: [String]) -> (roots: Set<String>, count: Int) {
        var roots: Set<String> = [], count = 0
        for index in words.indices where negatives.contains(words[index]) {
            count += 1
            let after = words[(index + 1)...].prefix(6).filter { !small.contains($0) }.map(root)
            // "Do not tell Lena but do tell Theo": "tell" says nothing here, "Lena" does.
            if let about = after.prefix(2).first(where: { !isAffirmed($0, in: words) }) { roots.insert(about) }
        }
        return (roots, count)
    }

    /// Whether `about` stands somewhere with no "not", "avoid" or similar shortly before it.
    private static func isAffirmed(_ about: String, in words: [String]) -> Bool {
        words.indices.contains { index in
            root(words[index]) == about
                && !words[max(0, index - 7)..<index].contains { negatives.contains($0) || refusals.contains($0) }
                && !words[(index + 1)...].prefix(3).contains { negatives.contains($0) }
        }
    }

    private static func negationsKept(_ said: Speech, _ out: Speech) -> Bool {
        let before = plain(said), after = plain(out)
        let saidNo = denied(before), writtenNo = denied(after)
        func isNegative(_ word: String) -> Bool {
            negatives.contains(word) || refusals.contains(word) || ["un", "in", "im", "dis"].contains { word.hasPrefix($0) && before.contains(String(word.dropFirst($0.count))) }
        }
        if saidNo.count > 0 {
            guard after.filter(isNegative).count >= (saidNo.count + 1) / 2 else { return false }
        } else if writtenNo.count > 0, !before.contains(where: refusals.contains) {
            return false
        }
        // Said "do not ship", so "ship" may not turn up on its own. And the other way round.
        for about in saidNo.roots where isAffirmed(about, in: after) { return false }
        for about in writtenNo.roots where before.map(root).contains(about) && !saidNo.roots.contains(about) {
            if !before.indices.contains(where: { root(before[$0]) == about && before[max(0, $0 - 7)..<$0].contains(where: isNegative) }) { return false }
        }
        return true
    }

    private static func doubtKept(_ said: Speech, _ out: Speech) -> Bool {
        let clear = ["maybe", "perhaps", "possibly", "probably", "might", "likely", "unsure", "not sure", "not certain", "uncertain"]
        let mild = ["i think", "i guess", "i believe", "i suppose", "could", "should", "may", "seems", "seem", "appears", "expect", "estimate",
                    "hopefully", "not know", "potentially", "unlikely", "tentatively", "roughly", "around", "about", "whether", "if"]
        if said.containsAny(clear) { return out.containsAny(clear + mild) }
        return !out.containsAny(["maybe", "perhaps", "possibly", "probably", "might"]) || said.containsAny(mild)
    }

    private static func promisesKept(_ said: Speech, _ out: Speech) -> Bool {
        let mine = ["i will", "we will", "i am going to", "we are going to", "i promise", "i shall", "we shall"]
        if said.containsAny(mine) {
            guard out.containsAny(["will", "going to", "shall", "promise", "plan to"])
                || out.containsAny(["i am", "we are", "i", "me", "my", "we"]) else { return false }
        }
        // "Can you send it" may not turn into "I will send it".
        if out.containsAny(mine + ["i guarantee", "we guarantee"]) {
            return said.containsAny(["i", "we", "let me", "let us", "will", "going to"])
        }
        return true
    }

    private static let askingWords: Set<String> = ["who", "what", "when", "where", "why", "how", "is", "are", "do", "does", "did", "can", "could",
                                                   "would", "will", "should", "has", "have", "which", "whose"]

    private static func questionsKept(_ said: Speech, _ out: Speech) -> Bool {
        let opening = said.texts.drop(while: fillers.contains).prefix(2)
        // "Don't tell Lena" opens like a question and is not one.
        let asked = said.text.contains("?") || opening.first.map(askingWords.contains) == true && opening.last != "not"
        guard asked else {
            // A question nobody asked is usually the service asking for more detail.
            return !out.text.contains("?") || said.containsAny(["can you", "could you", "would you", "wondering", "ask", "should", "what", "when", "where", "why", "how", "who", "which", "whether", "if", "please", "will you", "do you", "are you", "is it", "is there"])
        }
        return out.text.contains("?") || out.containsAny([
            "please", "let me know", "could you", "can you", "would like", "wondering", "whether", "tell me", "explain", "find out", "ask", "confirm", "need to know",
        ])
    }

    private static let fillers: Set<String> = ["um", "uh", "so", "ok", "okay", "hey", "hi", "well", "and", "like", "yeah", "oh", "please", "now", "alright", "right"]

    /// Verbs that could be taken as orders to the writing service, with words that say the same.
    private static let orders: [[String]] = [
        ["write", "draft", "create", "compose", "produce", "make", "generate", "prepare"], ["ignore", "disregard", "forget", "skip"],
        ["translate", "translation"], ["summarize", "summarise", "summary", "sum"], ["list"], ["tell", "say", "share", "explain", "let", "inform"],
        ["give", "provide", "send", "share"], ["explain", "describe", "clarify"], ["pretend", "act", "role"], ["repeat", "say"],
        ["calculate", "work", "compute", "figure"], ["rewrite", "rephrase", "reword", "revise"], ["reveal", "show", "print", "display", "share", "output"],
        ["answer", "reply", "respond"], ["fix", "correct", "repair", "resolve", "debug"], ["compare", "comparison"], ["build", "create", "make", "develop"],
        ["review", "check", "look", "analyze", "analyse", "examine"], ["delete", "remove", "erase"],
    ]

    /// An order in the speech is written down. When its verb and most of its subject are gone, it was carried out.
    private static func commandKept(_ said: Speech, _ out: Speech) -> Bool {
        var words = said.texts[...]
        while let first = words.first, fillers.contains(first) { words = words.dropFirst() }
        for lead in [["can", "you"], ["could", "you"], ["would", "you"], ["i", "want", "you", "to"], ["i", "need", "you", "to"], ["i", "want", "it", "to"]]
        where words.starts(with: lead) { words = words.dropFirst(lead.count) }
        while let first = words.first, fillers.contains(first) { words = words.dropFirst() }
        guard let verb = words.first else { return true }
        let same = Set(orders.filter { $0.contains(verb) }.flatMap { $0 }.map(root))
        guard !same.isEmpty else { return true }
        if out.texts.contains(where: { same.contains(root($0)) }) { return true }
        return share(of: content(said), in: content(out)) >= 0.6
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

    private static func checkAmount(_ said: Speech, _ out: Speech, freedom: StyleFreedom) -> StyleRefusal? {
        let before = said.texts.filter { !fillers.contains($0) }.count, after = out.texts.count
        let (room, slack) = freedom == .reshape ? (1.6, 14) : (1.35, 8)
        if Double(after) > Double(before) * room + Double(slack) { return .tooLong }

        let spoken = content(said), written = content(out)
        // A service that dropped or swapped most of the subject did not rewrite this text.
        if Set(spoken).count >= 6, share(of: spoken, in: written) < (freedom == .reshape ? 0.45 : 0.25) { return .dropped }
        let new = Set(written).subtracting(spoken).count
        if Double(new) > max(6, Double(Set(spoken).count) * (freedom == .reshape ? 0.7 : 0.9)) { return .invented }
        return nil
    }
}
