import Foundation

/// Spoken editing ("scratch that") and spoken punctuation ("question mark"). Layout words such as
/// "bullet point" and "new paragraph" belong to `SmartFormatting`.
enum SpokenCommands {
    /// Words that make the next word a noun: "our new line", "each checkbox". Words that can also end
    /// a phrase ("the red one", "call her", "do that") are left out, so a cue after them still works.
    static let determiners = "a|an|the|my|your|our|their|each|every|another"

    // MARK: - Scratch that

    private static let scratch = try! NSRegularExpression(
        // "Never mind that it is raining" and "scratch that spot" are ordinary speech, so the cue must
        // close its own clause.
        pattern: #"[ \t]*\b(?i:scratch that|never\s*mind that)\b(?=\s*$|\s*[.,;!?\n]|\s+[A-Z][a-z]|\s+(?:meet|let|actually|make|no|send|call|write|wait)\b|\s+(?i:"#
            + SmartFormatting.itemCue + #")\b)[.,;!?]*[ \t]*"#)

    /// Drops what came just before "scratch that": the unfinished clause, or the sentence that just
    /// ended. It never reaches past the current list item, so the items before it stay.
    static func applyBacktracking(_ text: String) -> String {
        var out = text
        while true {
            let ns = out as NSString
            guard let cue = scratch.firstMatch(in: out, range: NSRange(location: 0, length: ns.length)) else { return out }
            let before = ns.substring(to: cue.range.location)
            let after = ns.substring(from: NSMaxRange(cue.range))
            let kept = droppingLastThought(before, itemFollows: after.isEmpty || SmartFormatting.startsWithItemCue(after))
            let gap = kept.isEmpty || kept.last?.isWhitespace == true ? "" : " "
            out = kept + gap + after
        }
    }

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

    /// A named mark is a command only where it can stand, and never as a noun ("the question mark").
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
        for (name, mark) in [(#"question\s+mark"#, "?"), (#"exclamation\s+(?:point|mark)"#, "!"), (#"full\s+stop"#, ".")] {
            rules.append((#"(?<!\b(?i:a|an|the|this|that|my|your|one|no|big|another))\s+(?i:"# + name
                + #")\b(?=\s*$|\s*[.,;!?\n]|\s+[A-Z]|\s+(?i:"# + layout + #")\b)[.,;!?]*"#,
                NSRegularExpression.escapedTemplate(for: mark)))
        }
        rules.append((#"(?i)(\d)[ \t]+colon[ \t]+(\d\d)\b"#, "$1:$2"))
        for (name, mark) in [("comma", ","), ("semicolon", ";"), ("colon", ":")] {
            rules.append((#"(?i)(?<!\b(?:"# + determiners + #"|word|type|say|use|add|remove))[ \t]+\b"# + name
                + #"\b(?![ \t]+(?:is|means|before|after|mark|key|sign|separated|delimited|splices?|cancer|surgery|cleanse|health|screening|polyps?)\b)[,.:;]?(?=[ \t]|$)"#, mark))
        }
        rules.append((#"(?i)(?<!\b(?:"# + determiners + #"|trial|waiting|time|grace|notice|cooling|billing|pay|rest|recovery|review|holding|transition|probation|probationary|first|second|third|last|next|same|long|short|brief|entire|whole|class|free|busy))[ \t]+\bperiod\b[.]?(?=$|[ \t]+(?:"#
            + layout + #"|next|then)\b)"#, "."))
        return rules.map { (try! NSRegularExpression(pattern: $0.0), $0.1) }
    }()

    /// Layout words end the sentence before them.
    private static let layout = "new line|new paragraph|end list|end of list|" + SmartFormatting.itemCue
}
