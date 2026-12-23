import Foundation

/// Local formatting of spoken layout cues.
public enum SmartFormatting {
    private static let literal = try! NSRegularExpression(
        // Case matters: "SELECT name" is code, "please select the red one" is speech.
        pattern: #"\b(?:(?:let|var|const)\s+\w+\s*=|(?:func|def)\s+\w+\(|(?:SELECT|curl|sudo)\s+)|https?://|\b\S+@\S+|[\x60“”"{}]|\b\w+_\w+"#)

    /// Words that make the next word a noun: "our new line", "each checkbox". Words that can also end
    /// a phrase ("the red one", "call her", "do that") are left out, so a cue after them still works.
    private static let determiners = "a|an|the|my|your|our|their|each|every|another"
    private static let determinerSet = Set(determiners.split(separator: "|").map(String.init) + ["this", "that", "his", "her", "its"])

    static func containsLiteral(_ text: String) -> Bool {
        let inspected = text.replacingOccurrences(of: #"\[\[PF_SNIP_\d+\]\]"#, with: "", options: .regularExpression)
        let range = NSRange(inspected.startIndex..<inspected.endIndex, in: inspected)
        return literal.firstMatch(in: inspected, range: range) != nil
    }

    public static func format(_ text: String) -> String {
        guard !text.isEmpty, !containsLiteral(text) else { return text }
        // Repair inline numbered lists only when consecutive markers start a line.
        let text = inlineNumbers(text)
        // Existing lists are already formatted.
        if text.range(of: #"(?m)^\s*(?:[-•*] |\d+[.)] |\[[ xX]\] )"#, options: .regularExpression) != nil { return text }
        var result = text
        func replace(_ pattern: String, _ replacement: String) {
            result = result.replacingOccurrences(of: pattern, with: replacement,
                                                  options: [.regularExpression, .caseInsensitive])
        }
        // Explicit spoken punctuation. Keep mentions of a punctuation mark
        // intact when it is the subject or object of the sentence.
        for (name, mark) in [("comma", ","), ("semicolon", ";"), ("colon", ":")] {
            let cue = #"(?i)(?<!\b(?:"# + determiners + #"|word|type|say|use|add|remove))[ \t]+\b"# +
                name + #"\b(?![ \t]+(?:is|means|before|after|mark|key|sign|separated|delimited|splices?|cancer|surgery|cleanse|health|screening|polyps?)\b)[,.:;]?(?=[ \t]|$)"#
            replace(cue, mark)
        }
        replace(#"(?i)(?<!\b(?:"# + determiners + #"|trial|waiting|time|grace|notice|cooling|billing|pay|rest|recovery|review|holding|transition|probation|probationary|first|second|third|last|next|same|long|short|brief|entire|whole|class|free|busy))[ \t]+\bperiod\b[.]?(?=$|[ \t]+(?:new line|new paragraph|next|then)\b)"#, ".")
        // Split only clear topic transitions in longer passages.
        if result.count >= 180 {
            replace(#"([.!?])[ \t]+(?=(?:on another note|moving on to|separately,|in summary,|as for the|next topic))"#, "$1\n\n")
        }
        // Skip common uses of the words as ordinary prose.
        replace(#"(?i)(?:^|(?<!\b(?:"# + determiners + #"))[ \t]+)(?:new paragraph|paragraph break)\b(?!\s+of\b)[,.]?[ \t]*"#, "\n\n")
        replace(#"(?i)(?:^|(?<!\b(?:"# + determiners + #"))[ \t]+)(?:new line|line break)\b(?!\s+(?:of|items?|cooks?)\b)[,.]?[ \t]*"#, "\n")
        if result != text { result = result.trimmingCharacters(in: .whitespacesAndNewlines) }
        func convertMarkers(_ pattern: String, marker: (Int) -> String) {
            let re = try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
            let ns = result as NSString
            let hits = re.matches(in: result, range: NSRange(location: 0, length: ns.length))
            guard hits.count <= 100 else { return }
            for (i, hit) in hits.enumerated().reversed() {
                let length = min(32, hit.range.location)
                let prior = ns.substring(with: NSRange(location: hit.range.location - length, length: length))
                let end = NSMaxRange(hit.range)
                let tail = ns.substring(with: NSRange(location: end, length: min(12, ns.length - end))).lowercased()
                let previous = prior.lowercased().split(whereSeparator: \.isWhitespace).last.map(String.init) ?? ""
                if determinerSet.contains(previous) ||
                    ["is ", "are ", "of ", "means "].contains(where: { tail.hasPrefix($0) }) { continue }
                let boundary = ns.substring(with: hit.range(at: 1)).trimmingCharacters(in: .whitespaces)
                let separator = prior.isEmpty || prior.hasSuffix("\n") ? "" : "\n"
                result = (result as NSString).replacingCharacters(in: hit.range, with: boundary + separator + marker(i))
            }
        }
        convertMarkers(#"(^|[.!?][ \t]+|[ \t]+)(?:checklist item|check box|checkbox)[ \t]*[:,-]?[ \t]+"#) { _ in "- [ ] " }
        convertMarkers(#"(^|[.!?][ \t]+|[ \t]+)(?:bullet point|new bullet|bullet item)[ \t]*[:,-]?[ \t]+"#) { _ in "- " }

        // Explicit heading cues introduce a standalone line.
        replace(#"(?i)(^|[.!?][ \t]+)(?:heading|section title)[ \t]*:[ \t]+([^\n.!?]+)[.!?][ \t]+"#, "$1$2\n\n")
        result = numberedSteps(result)
        let label = try! NSRegularExpression(
            pattern: #"^(?:(?:make|create|start) (?:a|an) (numbered list|bulleted list|bullet list|checklist(?: list)?|to-do list)(?: of| with| containing)?[,:]?[ \t]+|(shopping list|grocery list|packing list|to-do list|todo list|ingredients|three things|two things):[ \t]+)(.+)$"#,
            options: .caseInsensitive)
        let current = result as NSString
        if let hit = label.firstMatch(in: result, range: NSRange(location: 0, length: current.length)) {
            let title = hit.range(at: 2).location == NSNotFound ? nil : current.substring(with: hit.range(at: 2))
            let mode = hit.range(at: 1).location == NSNotFound ? "" : current.substring(with: hit.range(at: 1)).lowercased()
            let body = current.substring(with: hit.range(at: 3))
            let semicolons = body.contains(";")
            // Keep quantities, grouped digits and compound items intact.
            let separator = semicolons ? ";" : ", "
            var items = body.components(separatedBy: separator).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            if let last = items.last, last.lowercased().hasPrefix("and ") {
                items[items.count - 1] = String(last.dropFirst(4))
            } else if !semicolons, items.count <= 2, let last = items.last,
                      let conjunction = last.range(of: " and ", options: [.caseInsensitive, .backwards]) {
                items.removeLast()
                items.append(String(last[..<conjunction.lowerBound]))
                items.append(String(last[conjunction.upperBound...]))
            }
            let numberLabel = title?.lowercased()
            let expected = numberLabel == "two things" ? 2 : (numberLabel == "three things" ? 3 : nil)
            if items.count >= (mode.isEmpty ? (expected ?? 3) : 2), items.count <= 20,
               expected == nil || expected == items.count,
               items.allSatisfy({ !$0.isEmpty && $0.count <= 100 && !$0.contains("\n") }) {
                let lines = items.enumerated().map { i, item in
                    let marker = mode.hasPrefix("numbered") || expected != nil ? "\(i + 1). " :
                        (mode.hasPrefix("checklist") || mode == "to-do list" ? "- [ ] " : "- ")
                    return marker + item
                }
                result = (title.map { $0 + ":\n" } ?? "") + lines.joined(separator: "\n")
            }
        }
        return result
    }

    private static let inlineMarker = try! NSRegularExpression(
        pattern: #"(?<!\S)([1-9][0-9]{0,2})[.)][ \t]+(?=\p{L})"#)

    private static func inlineNumbers(_ text: String) -> String {
        let ns = text as NSString
        guard ns.length <= 100_000 else { return text }
        let hits = inlineMarker.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard (2...100).contains(hits.count), let first = hits.first,
              first.range.location == 0 || ns.substring(with: NSRange(location: 0, length: first.range.location)).trimmingCharacters(in: .whitespaces).hasSuffix(":")
        else { return text }
        for (i, hit) in hits.enumerated() {
            guard Int(ns.substring(with: hit.range(at: 1))) == i + 1 else { return text }
            if i > 0 {
                let preceding = ns.substring(with: NSRange(location: hit.range.location - 1, length: 1))
                guard preceding != "\n" else { return text }
            }
        }
        let result = NSMutableString(string: text)
        for hit in hits.dropFirst().reversed() {
            var start = hit.range.location
            while start > 0 && ns.character(at: start - 1) == 32 { start -= 1 }
            result.replaceCharacters(in: NSRange(location: start, length: hit.range.location - start), with: "\n")
        }
        return result as String
    }

    private static let ordinal = ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth"]
    private static let cardinal = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]

    /// Require consecutive markers. Two ordinary numbers or dates in prose
    /// must never turn into a list merely because they occur in order.
    private static func numberedSteps(_ text: String) -> String {
        for terms in [ordinal, cardinal] {
            let pattern = #"(?im)(^|[.!?:][ \t]+|[ \t]+)(number[ \t]+)?("# +
                terms.joined(separator: "|") + #")([,.:)]?)[ \t]+"#
            guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
            let ns = text as NSString
            let hits = re.matches(in: text, range: NSRange(location: 0, length: ns.length))
            guard (2...terms.count).contains(hits.count), let first = hits.first,
                  hits.enumerated().allSatisfy({ index, hit in
                    ns.substring(with: hit.range(at: 3)).lowercased() == terms[index]
                  }) else { continue }
            let title = ns.substring(to: first.range.location).trimmingCharacters(in: .whitespacesAndNewlines)
            let header = ns.substring(with: first.range(at: 1)).trimmingCharacters(in: .whitespaces)
            let lead = title.lowercased()
            let introduced = lead.hasSuffix("list") || lead.hasSuffix("things") || lead.hasSuffix("steps")
            let explicit = hits.allSatisfy { $0.range(at: 2).location != NSNotFound }
            let marked = hits.allSatisfy { $0.range(at: 4).length > 0 }
            guard title.isEmpty || !header.isEmpty || introduced || explicit else { continue }
            // "Back in a second" is not step two. Two steps without "number" must each start a sentence.
            guard hits.dropFirst().allSatisfy({ hit in
                let before = ns.substring(to: hit.range.location).split(whereSeparator: \.isWhitespace).last
                return !determinerSet.contains(before.map { $0.lowercased() } ?? "")
            }) else { continue }
            guard explicit || hits.count > 2 || hits.dropFirst().allSatisfy({
                !ns.substring(with: $0.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }) else { continue }
            guard marked || explicit || (hits.count >= 3 && (terms == ordinal || introduced || header == ":")) else { continue }
            // Refuse empty steps and numeric series such as “one, two, three”.
            var items = [String]()
            for (index, hit) in hits.enumerated() {
                let end = index == hits.count - 1 ? ns.length : hits[index + 1].range.location
                guard end > NSMaxRange(hit.range) else { return text }
                var item = ns.substring(with: NSRange(location: NSMaxRange(hit.range), length: end - NSMaxRange(hit.range)))
                if index + 1 < hits.count {
                    item += ns.substring(with: hits[index + 1].range(at: 1)).trimmingCharacters(in: .whitespaces)
                }
                guard item.contains(where: \.isLetter) else { return text }
                items.append("\(index + 1). " + item)
            }
            let prefix = title.isEmpty ? "" : title + header + "\n"
            return prefix + items.joined(separator: "\n")
        }
        return text
    }

    public static func emptyListMarker(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if ["-", "•", "*", "[ ]", "[x]", "[X]", "- [ ]", "- [x]", "- [X]"].contains(trimmed) { return true }
        return trimmed.range(of: #"^\d{1,3}[.)]$"#, options: .regularExpression) != nil
    }

    /// Continue an existing list on Return. An empty list item ends the list.
    public static func nextListPrefix(for line: String) -> String? {
        guard !emptyListMarker(line) else { return nil }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ") { return "- [ ] " }
        if trimmed.hasPrefix("[ ] ") || trimmed.hasPrefix("[x] ") || trimmed.hasPrefix("[X] ") { return "[ ] " }
        for marker in ["- ", "• ", "* "] where trimmed.hasPrefix(marker) { return marker }
        let re = try! NSRegularExpression(pattern: #"^(\d{1,3})([.)])\s+\S"#)
        let ns = trimmed as NSString
        guard let hit = re.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)),
              let n = Int(ns.substring(with: hit.range(at: 1))), n < 999 else { return nil }
        return "\(n + 1)\(ns.substring(with: hit.range(at: 2))) "
    }
}
