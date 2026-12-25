import Foundation

/// Spoken editing ("scratch that") and spoken punctuation ("question mark"). Layout words such as
/// "bullet point" and "new paragraph" belong to `SmartFormatting`.
enum SpokenCommands {
    /// Words that make the next word a noun: "our new line", "each checkbox". Words that can also end
    /// a phrase ("the red one", "call her", "do that") are left out, so a cue after them still works.
    static let determiners = "a|an|the|my|your|our|their|each|every|another"

    // MARK: - Scratch that

    private static let scratch = try! NSRegularExpression(
        // "Scratch that spot" is ordinary speech, so the cue must close its own clause. "Never mind that" is no command:
        // "I know it is late, but never mind that." takes nothing back.
        pattern: #"[ \t]*\b(?i:scratch that)\b(?=\s*$|\s*[.,;!?\n]|\s+[A-Z][a-z]|\s+(?:meet|let|actually|make|no|send|call|write|wait)\b|\s+(?i:"#
            + SmartFormatting.itemCue + #")\b)[.,;!?]*[ \t]*"#)

    /// Drops what came just before "scratch that": the unfinished clause, or the sentence that just
    /// ended. It never reaches past the current list item, so the items before it stay.
    /// How much of "Order two lamps, scratch that, three." was taken back is a question of meaning. With `onlyWhenSure` such a
    /// cue stays in the text for the writing service, and only a list item, or what the dictation ends on, is dropped here.
    static func applyBacktracking(_ text: String, onlyWhenSure: Bool = false) -> String {
        var out = text, from = 0
        while true {
            let ns = out as NSString
            guard let cue = scratch.firstMatch(in: out, range: NSRange(location: from, length: ns.length - from)) else { return out }
            let before = ns.substring(to: cue.range.location)
            let after = ns.substring(from: NSMaxRange(cue.range))
            if onlyWhenSure, !before.isBlank, !after.isBlank, !SmartFormatting.startsWithItemCue(after), !endsInItem(before) {
                from = NSMaxRange(cue.range)
                continue
            }
            let kept = droppingLastThought(before, itemFollows: after.isEmpty || SmartFormatting.startsWithItemCue(after))
            let gap = kept.isEmpty || kept.last?.isWhitespace == true ? "" : " "
            out = kept + gap + after
        }
    }

    /// Whether the thought before the cue is an item of a list, said or laid out.
    private static func endsInItem(_ text: String) -> Bool {
        let line = text.components(separatedBy: "\n").last { !$0.isBlank } ?? text
        let ns = line.trimmingCharacters(in: CharacterSet(charactersIn: " \t.!?,;")) as NSString
        let whole = NSRange(location: 0, length: ns.length)
        let start = boundary.matches(in: ns as String, range: whole).last.map { NSMaxRange($0.range) } ?? 0
        if let item = SmartFormatting.lastItemCue(in: ns as String, range: whole), NSMaxRange(item) >= start { return true }
        let clause = NSRange(location: start, length: ns.length - start)
        return labelColon.firstMatch(in: ns as String, range: clause) != nil || itemStart.firstMatch(in: ns as String, range: clause) != nil
    }

    private static let itemStart = try! NSRegularExpression(
        pattern: #"\A\s*(?:[-•*]\s|\d+[.)]\s|(?i:first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|tenth|last|finally)\b,)"#)

    private static func droppingLastThought(_ text: String, itemFollows: Bool) -> String {
        let ns = text as NSString
        var end = ns.length
        func character(_ index: Int) -> String { ns.substring(with: NSRange(location: index, length: 1)) }
        // Step over the punctuation that closed the thought being dropped.
        while end > 0, " \t.!?,;".contains(character(end - 1)) { end -= 1 }
        guard end > 0 else { return "" }
        let thought = NSRange(location: 0, length: end)
        var start = 0
        for match in boundary.matches(in: text, range: thought) { start = max(start, NSMaxRange(match.range)) }
        if let item = SmartFormatting.lastItemCue(in: text, range: thought), NSMaxRange(item) >= start {
            // With another item next, the dropped one takes its marker with it.
            return ns.substring(to: itemFollows ? item.location : NSMaxRange(item))
        }
        // "Shopping list: apples, pears, scratch that, plums" drops only the pears.
        let clause = NSRange(location: start, length: end - start)
        if let label = labelColon.firstMatch(in: text, range: clause) {
            start = NSMaxRange(label.range)
            let items = NSRange(location: start, length: end - start)
            if let comma = comma.matches(in: text, range: items).last { start = NSMaxRange(comma.range) }
        }
        return ns.substring(to: start)
    }

    // A point inside a number ("$3.50") does not end a sentence.
    private static let boundary = try! NSRegularExpression(pattern: #"[.!?](?=\s)[ \t]*|\n[ \t]*"#)
    private static let labelColon = try! NSRegularExpression(pattern: #":[ \t]+"#)
    private static let comma = try! NSRegularExpression(pattern: #",[ \t]+"#)

    // MARK: - Quotations

    // Only a matching pair is a quotation: "a quote for the roof" has no "unquote", and "my quote
    // unquote friend" has nothing between the two.
    private static let quotation = try! NSRegularExpression(
        pattern: #"(?i)(?<!\b(?:"# + determiners + #"|this|that|one|no|to|please))(^|[ \t]+)(?:open |begin |start )?quote\b[,:]?[ \t]+(?!(?:un|end |close )quote)([^"“”\n]{1,300}?)[ \t]*,?[ \t]+(?:unquote|(?:end|close)[ \t]+quote)\b(?! marks?\b)"#)

    static func applyQuotations(_ text: String) -> String {
        let ns = text as NSString
        let out = NSMutableString(string: text)
        for match in quotation.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            let words = applyPunctuation(ns.substring(with: match.range(at: 2)))
            out.replaceCharacters(in: match.range, with: ns.substring(with: match.range(at: 1)) + "\"" + words + "\"")
        }
        return out as String
    }

    // MARK: - Punctuation

    /// A named mark is a command only where it can stand, and never as a noun ("the question mark"). In doubt the word stays, and
    /// the writing service decides: a mark too few is easy to add, and a lost word is not noticed.
    static func applyPunctuation(_ text: String) -> String {
        var out = text
        for (regex, template) in punctuation {
            out = regex.stringByReplacingMatches(in: out, range: NSRange(location: 0, length: (out as NSString).length), withTemplate: template)
        }
        return out
    }

    private static let punctuation: [(NSRegularExpression, String)] = {
        var rules: [(String, String)] = [
            (#"(?i)[ \t]+open paren(?:thes[ie]s)?\b[,]?[ \t]+([^()\n]{1,200}?)[,]?[ \t]+close paren(?:thes[ie]s)?\b"#, " ($1)"),
        ]
        // Each of these looks for its words first. Looking back from every place in a long dictation took five times as long.
        // "A huge question mark" is a noun, unless the sentence asks: "do you have a car question mark".
        let isAsked = #"(?<=(?:^|[.!?\n]\s?)(?i:who|what|when|where|why|how|which|whose|is|are|am|was|were|do|does|did|can|could|will|would|should|shall|may|has|have|had)\b[^.!?\n]{1,300})"#
        rules.append((#"(?=\s+(?i:question\s+mark)\b)"# + isAsked + #"(?<!\b(?i:a|an|the|this|that|my|your|one|no|big|huge|giant|large|another))\s+(?i:question\s+mark)\b(?=\s*$|\s*[.,;!?\n]|\s+[A-Z])[.,;!?]*"#, "?"))
        for (name, mark) in [(#"question\s+mark"#, "?"), (#"exclamation\s+(?:point|mark)"#, "!"), (#"full\s+stop"#, ".")] {
            rules.append((#"(?=\s+(?i:"# + name + #")\b)(?<!\b(?i:a|an|the|this|that|his|her|its|our|their|my|your|one|no|big|another))(?<!\b(?i:a|an|another|one|no)\s\p{L}{1,20})\s+(?i:"# + name
                + #")\b(?=\s*$|\s*[.,;!?\n]|\s+[A-Z]|\s+(?i:"# + layout + #")\b)[.,;!?]*"#,
                NSRegularExpression.escapedTemplate(for: mark)))
        }
        rules.append((#"(?i)(\d)[ \t]+colon[ \t]+(\d\d)\b"#, "$1:$2"))
        for (name, mark) in [("comma", ","), ("semicolon", ";"), ("colon", ":")] {
            // "I told her comma then we left" is a command, and "her colon" is not.
            let nouns = mark == ":" ? "|his|her|its|this|that" : "|his|its"
            rules.append((#"(?i)(?=[ \t]+"# + name + #"\b)(?<!\b(?:"# + determiners + nouns + #"|word|type|say|use|add|remove))(?<!\b(?:"# + determiners
                + #"|this|that)\s(?:first|second|third|last|next|single|extra|missing|misplaced|oxford|serial|whole|entire|healthy))[ \t]+\b"# + name
                + #"\b(?![ \t]+(?:is|was|means|before|after|mark|key|sign|separated|delimited|splices?|cancer|surgery|cleanse|health|screening|exams?|tests?|biopsy|problems?|issues?|trouble|pain|disease|infection|inflammation|polyps?)\b)[,.:;]?(?=[ \t]|$)"#, mark))
        }
        // The recognizer writes the last period by itself, so "period." is a word: "She missed her period." After a word that
        // no noun follows it is still a command.
        rules.append((#"(?i)(?=[ \t]+period\.)(?<=\b(?:tomorrow|today|tonight|yesterday|now|soon|later|here|there|it|me|you|him|them|us|done|please|again|too))[ \t]+period\.(?=\s*$)"#, "."))
        let noun = #"(?i)(?=[ \t]+period\b)(?<!\b(?:"# + determiners + #"|his|her|its|this|that|what|which|trial|waiting|time|grace|notice|cooling|billing|pay|rest|recovery|review|holding|transition|probation|probationary|first|second|third|last|next|same|long|short|brief|entire|whole|class|free|busy))"#
        // "The house is from the Victorian period"
        let described = #"(?<!\b(?:"# + determiners + #"|this|that|these|those)\s\p{L}{1,20})"#
        rules.append((noun + #"[ \t]+period\b(?=[ \t]+(?:"# + layout + #")\b)"#, "."))
        rules.append((noun + described + #"[ \t]+period\b(?:(?=$|[ \t]+(?:next|then)\b)|\.(?=[ \t]+(?:"# + layout + #")\b))"#, "."))
        return rules.map { (try! NSRegularExpression(pattern: $0.0), $0.1) }
    }()

    /// Layout words end the sentence before them.
    private static let layout = "new line|new paragraph|end list|end of list|" + SmartFormatting.itemCue
}

private extension String {
    var isBlank: Bool { allSatisfy(\.isWhitespace) }
}
