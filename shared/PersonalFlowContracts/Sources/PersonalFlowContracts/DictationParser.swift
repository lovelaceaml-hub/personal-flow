import Foundation

/// Reads spoken layout into a `FormattedDocument`: first the cues the speaker said on purpose, then,
/// in what is left, the few kinds of implied structure that cannot be mistaken for prose.
struct DictationParser {
    let options: SmartFormatting.Options

    typealias Block = FormattedDocument.Block
    typealias Item = FormattedDocument.Item
    typealias Marker = FormattedDocument.Marker

    func document(from text: String) -> FormattedDocument {
        guard options.isEmail else { return FormattedDocument(blocks: blocks(in: text)) }
        let (greeting, body, signOff) = emailParts(of: text)
        var blocks = blocks(in: body)
        if let greeting {
            if case .text(let opening)? = blocks.first?.content { blocks[0].content = .text(Self.capitalized(opening)) }
            if !blocks.isEmpty { blocks[0].isSeparate = true }
            blocks.insert(Block(content: .text(greeting)), at: 0)
        }
        for (index, line) in signOff.enumerated() { blocks.append(Block(content: .text(line), isSeparate: index == 0 && !blocks.isEmpty)) }
        return FormattedDocument(blocks: blocks)
    }

    private func blocks(in text: String) -> [Block] {
        var blocks = blocksFromCues(in: text)
        if options.infersStructure {
            blocks = blocks.enumerated().flatMap { index, block -> [Block] in
                guard case .text(let text) = block.content else { return [block] }
                // The line that introduces a spoken list is not a list of its own.
                if index + 1 < blocks.count, !blocks[index + 1].isSeparate, case .list = blocks[index + 1].content { return [block] }
                var found = impliedBlocks(in: text)
                found[0].isSeparate = block.isSeparate
                return found
            }
        }
        return finished(blocks)
    }

    // MARK: - Spoken cues

    private enum Cue {
        case line, paragraph, endList, nextItem
        case item(Marker, level: Int)
        case heading(String)
    }

    private struct Hit {
        var range: NSRange
        var cue: Cue
    }

    private func blocksFromCues(in text: String) -> [Block] {
        let ns = text as NSString
        var blocks: [Block] = []
        var gap = 0 // Line breaks waiting before the next block.
        var inList = false

        func add(_ content: FormattedDocument.Content) {
            blocks.append(Block(content: content, isSeparate: !blocks.isEmpty && gap > 1))
            gap = 0
        }
        func append(_ item: Item) {
            if inList, case .list(var items)? = blocks.last?.content {
                items.append(item)
                blocks[blocks.count - 1].content = .list(items)
            } else {
                add(.list([item]))
            }
            gap = 0
            inList = true
        }
        func write(_ words: String) {
            let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !words.isEmpty else { return }
            add(.text(words))
            inList = false
        }

        let hits = cues(in: ns)
        write(ns.substring(to: hits.first?.range.location ?? ns.length))
        for (index, hit) in hits.enumerated() {
            let start = NSMaxRange(hit.range)
            let end = index + 1 < hits.count ? hits[index + 1].range.location : ns.length
            let words = ns.substring(with: NSRange(location: start, length: end - start))
            switch hit.cue {
            case .line: gap += 1; write(words)
            case .paragraph: gap += 2; write(words)
            case .endList: gap = 2; inList = false; write(words)
            case .heading(let title):
                gap = 2
                add(.heading(title))
                gap = 2
                inList = false
                write(words)
            case .item(let marker, var level):
                // Bullets said under "number one" are its sub-items.
                if inList, marker == .bullet, case .list(let items)? = blocks.last?.content,
                   let parent = items.last(where: { $0.level == 0 }), case .number = parent.marker { level = 1 }
                append(Item(marker: marker, level: level, text: words))
            case .nextItem:
                guard case .list(let items)? = blocks.last(where: { if case .list = $0.content { true } else { false } })?.content,
                      let last = items.last else { continue }
                let marker: Marker = if case .number(let number) = last.marker { .number(number + 1) } else { last.marker }
                append(Item(marker: marker, level: last.level, text: words))
            }
        }
        return blocks
    }

    /// Every cue that is really a cue, in order, without overlaps.
    private func cues(in ns: NSString) -> [Hit] {
        let text = ns as String
        let all = NSRange(location: 0, length: ns.length)
        guard ns.length <= 100_000 else { return [] }
        var hits: [Hit] = []

        for match in Self.newline.matches(in: text, range: all) {
            let isParagraph = ns.substring(with: match.range).filter { $0 == "\n" }.count > 1
            hits.append(Hit(range: match.range, cue: isParagraph ? .paragraph : .line))
        }
        for (regex, cue) in [(Self.lineBreak, Cue.line), (Self.paragraphBreak, .paragraph)] {
            hits += regex.matches(in: text, range: all).map { Hit(range: $0.range, cue: cue) }
        }

        let bullets = Self.bulletCues.matches(in: text, range: all).filter { isBulletCue($0, in: ns, isOnly: false) }
        for match in bullets.count > 1 ? bullets : bullets.filter({ isBulletCue($0, in: ns, isOnly: true) }) {
            let name = ns.substring(with: match.range(at: 1)).lowercased()
            let isNested = ["sub", "nested", "indented"].contains { name.hasPrefix($0) }
            let isTask = name.contains("check") || name.hasPrefix("to")
            hits.append(Hit(range: match.range, cue: .item(isTask ? .checkbox(done: false) : .bullet, level: isNested ? 1 : 0)))
        }
        if options.infersStructure { hits += numberCues(in: ns) + headingCues(in: ns) }

        // "Next item" and "end list" only mean something once a list has started.
        let firstItem = hits.compactMap { hit in if case .item = hit.cue { hit.range.location } else { nil } }.min() ?? ns.length
        for match in Self.nextItem.matches(in: text, range: all) where match.range.location > firstItem {
            hits.append(Hit(range: match.range, cue: .nextItem))
        }
        for match in Self.endList.matches(in: text, range: all)
        where match.range.location > firstItem || options.infersStructure && isList(ns.substring(to: match.range.location)) {
            hits.append(Hit(range: match.range, cue: .endList))
        }

        var kept: [Hit] = []
        for hit in hits.sorted(by: { $0.range.location < $1.range.location })
        where hit.range.location >= (kept.last.map { NSMaxRange($0.range) } ?? 0) { kept.append(hit) }
        return kept
    }

    private func isList(_ text: String) -> Bool {
        commaList(in: text) != nil || countedList(in: text) != nil || steps(in: text) != nil
    }

    private static let determiners = SpokenCommands.determiners
    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    }

    private static let newline = regex(#"[ \t]*\n[ \t\n]*"#)
    // Common uses of the words as ordinary prose are skipped: "a new line of credit", "new line cooks".
    private static let notMentioned = #"(?:^|(?<!\b(?:"# + determiners + #"|this|word|words|phrase|type|say|says|insert|press|called))[ \t]+|(?<=\n))"#
    private static let lineBreak = regex(notMentioned + #"(?:new line|line break)\b(?!\s+(?:of|items?|cooks?)\b)[,.]?[ \t]*"#)
    private static let paragraphBreak = regex(notMentioned + #"(?:new paragraph|paragraph break)\b(?!\s+of\b)[,.]?[ \t]*"#)
    private static let nextItem = regex(#"(?:^|(?<!\b(?:"# + determiners + #"|this|that))[ \t]+)(?:and )?next (?:item|one|point)\b(?!\s+(?:is|was|of|on|in|will|to)\b)[ \t]*[:,.-]?[ \t]*"#)
    private static let endList = regex(#"(?:^|(?<!\b(?:"# + determiners + #"|to|at|this|that))[ \t]+)(?:end (?:of )?(?:the )?list|stop (?:the )?list|(?:that's|that is) the (?:whole |full )?list)\b(?!\s+(?:of|by|on|at|with|when|whenever|before|after|if)\b)[ \t]*[.,;!]?[ \t]*"#)

    // MARK: Bullets and checkboxes

    private static let bulletCues = regex(#"(?:^|(?<=\s))("# + SmartFormatting.bulletCue + #")\b[ \t]*[:,.;-]?(?:[ \t]+|$)"#)

    private static let determinerSet = Set(determiners.split(separator: "|").map(String.init) + ["this", "that", "his", "her", "its"])
    /// Words before a cue that make it something being talked about.
    private static let mentions = determinerSet.union([
        "first", "second", "third", "last", "one", "two", "with", "use", "using", "add", "type", "say", "of", "as", "in", "to", "from",
        "remove", "delete", "no", "single", "extra", "main", "final", "only", "same", "both", "any", "some", "which", "what", "check",
        "click", "tick", "uncheck", "tap", "select", "press", "hit", "for", "on", "or", "like", "next", "previous",
    ])
    private static func lowercasedWords(_ text: String) -> [String] {
        text.lowercased().split { $0.isWhitespace || ",.!?:;".contains($0) }.map(String.init)
    }

    /// "A bullet point is useful", "click each checkbox" and "check box three" are prose.
    private func isBulletCue(_ match: NSTextCheckingResult, in ns: NSString, isOnly: Bool) -> Bool {
        let before = ns.substring(to: match.range.location)
        let next = Self.lowercasedWords(String(ns.substring(from: NSMaxRange(match.range)).prefix(40))).first ?? ""
        if ["is", "are", "was", "were", "of", "means", "works"].contains(next) { return false }
        if ns.substring(with: match.range(at: 1)).lowercased() == "check box", Self.number(next) != nil { return false }

        guard let closed = before.trimmingCharacters(in: .whitespaces).last, !".!?:;,\n".contains(closed) else { return true }
        let words = Self.lowercasedWords(String(before.suffix(80)))
        if let previous = words.last, Self.mentions.contains(previous) { return false }
        if ["in", "on", "that", "about", "for", "and", "or", "at", "has", "with", "should", "could", "would", "will", "can",
            "list", "lists", "style", "format", "formatting", "notes", "slides", "form", "field"].contains(next) { return false }
        // One lone cue in the middle of a sentence needs more care: "a useful bullet point Sam made".
        return !isOnly || words.suffix(2).allSatisfy { !Self.determinerSet.contains($0) }
    }

    // MARK: "Number one", "step two"

    private static let spokenNumber = regex(#"(?:^|(?<=\s))(?:and then |and |then )?(number|step|item|point|task)[ \t]+("#
        + SmartFormatting.numberWords.joined(separator: "|") + #"|\d{1,2})\b([.,:)]?)(?:[ \t]+|$)"#)
    /// "Press number one", "he ranked number two" and "finish step three" are prose.
    private static let numberMentions = mentions.subtracting(["first", "second", "third", "last", "one", "two"]).union([
        "is", "was", "are", "were", "be", "at", "dial", "ranked", "see", "finish", "finished", "complete", "completed", "after",
        "before", "take", "skip", "call", "until", "than", "about", "phone", "room", "gate", "flight",
    ])
    private static let notAfterNumber: Set<String> = [
        "is", "was", "are", "were", "of", "for", "on", "in", "and", "or", "at", "to", "with", "because", "priority", "choice",
        "fan", "reason", "rule", "seed", "spot", "position", "by", "will", "has",
        "foot", "feet",
    ]

    private func numberCues(in ns: NSString) -> [Hit] {
        let hits = Self.spokenNumber.matches(in: ns as String, range: NSRange(location: 0, length: ns.length)).filter { match in
            let before = ns.substring(to: match.range.location)
            let next = Self.lowercasedWords(String(ns.substring(from: NSMaxRange(match.range)).prefix(40))).first ?? ""
            if match.range(at: 3).length == 0, Self.notAfterNumber.contains(next) { return false }
            guard let last = before.trimmingCharacters(in: .whitespaces).last, !".!?:;,\n".contains(last) else { return true }
            return Self.lowercasedWords(String(before.suffix(40))).last.map { !Self.numberMentions.contains($0) } ?? true
        }
        guard let first = hits.first else { return [] }
        // "I have number one hits and number two pencils" opens no list.
        let before = ns.substring(to: first.range.location).trimmingCharacters(in: .whitespaces)
        let after = String(ns.substring(from: NSMaxRange(first.range)).prefix(80))
        guard first.range(at: 3).length > 0 || before.last.map({ ".!?:;,\n".contains($0) }) ?? true || Self.matches(Self.introduces, before)
            || Self.startsWithVerb(after) || Self.startsWithDeterminer(after) else { return [] }
        let noun = ns.substring(with: first.range(at: 1)).lowercased()
        let steps = hits.filter { ns.substring(with: $0.range(at: 1)).lowercased() == noun }
        guard steps.count >= 2, steps.enumerated().allSatisfy({ index, match in
            Self.number(ns.substring(with: match.range(at: 2))) == index + 1
        }) else { return [] }
        return steps.enumerated().map { Hit(range: $1.range, cue: .item(.number($0 + 1), level: 0)) }
    }

    private static func number(_ word: String) -> Int? {
        Int(word) ?? SmartFormatting.numberWords.firstIndex(of: word.lowercased()).map { $0 + 1 }
    }

    // MARK: Headings

    private static let headingCue = regex(#"(?:^|(?<=[.!?:]\s)|(?<=\n))(new heading|section heading|section title|new section|heading)\b[ \t]*([:.,-]?)[ \t]*"#)
    private static let headingEnd = regex(#"[ \t]*(?:[.!?:](?=\s|$)|$|\n|\b(?:new line|new paragraph|line break|paragraph break|"# + SmartFormatting.itemCue + #")\b)"#)
    private static let headingMark = regex(#"[ \t]*[.!?:]+[ \t]*"#)
    private static let directions: Set<String> = [
        "to", "home", "out", "back", "over", "up", "down", "into", "for", "towards", "toward", "off", "there", "straight", "in", "on",
        "north", "south", "east", "west", "downtown",
    ]

    private func headingCues(in ns: NSString) -> [Hit] {
        Self.headingCue.matches(in: ns as String, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            let start = NSMaxRange(match.range)
            guard let end = Self.headingEnd.firstMatch(in: ns as String, range: NSRange(location: start, length: ns.length - start)) else { return nil }
            let title = ns.substring(with: NSRange(location: start, length: end.range.location - start)).trimmingCharacters(in: .whitespaces)
            let words = title.split(separator: " ")
            guard !words.isEmpty, words.count <= 10 else { return nil }
            if !ns.substring(with: match.range(at: 1)).lowercased().hasSuffix(" heading"), match.range(at: 2).length == 0 {
                // "Heading home now" and "new section managers" are not titles. Without a pause, only a
                // short capitalized name counts.
                guard words.count <= 5, words[0].first?.isUppercase == true, !Self.directions.contains(words[0].lowercased()) else { return nil }
            }
            // Take the mark that closed the title with it, but leave a following cue in place.
            let mark = Self.headingMark.firstMatch(in: ns as String, options: .anchored, range: NSRange(location: end.range.location, length: ns.length - end.range.location))
            let stop = mark.map { NSMaxRange($0.range) } ?? end.range.location
            return Hit(range: NSRange(location: match.range.location, length: stop - match.range.location), cue: .heading(Self.capitalized(title)))
        }
    }

    // MARK: - Implied structure

    private func impliedBlocks(in text: String) -> [Block] {
        guard let found = commaList(in: text) ?? countedList(in: text) ?? steps(in: text) else { return topics(in: text) }
        var blocks: [Block] = []
        let before = found.before.trimmingCharacters(in: .whitespacesAndNewlines)
        if !before.isEmpty { blocks += topics(in: before) }
        // A list with its own title starts a new paragraph. A list after its introduction does not.
        if let title = found.title { blocks.append(Block(content: .text(title), isSeparate: !blocks.isEmpty)) }
        blocks.append(Block(content: .list(found.items)))
        let after = found.after.trimmingCharacters(in: .whitespacesAndNewlines)
        if !after.isEmpty {
            var rest = impliedBlocks(in: after)
            rest[0].isSeparate = true
            blocks += rest
        }
        return blocks
    }

    private struct FoundList {
        var before = ""
        var title: String?
        var items: [Item]
        var after = ""
    }

    // MARK: "Shopping list: apples, pears and milk"

    private static let opener = regex(
        #"(?:^|(?<=[.!?]\s))(?:please )?(?:(?:make|create|start|begin|write|add) (?:a |an |me a )?(numbered list|bulleted list|bullet list|bullet point list|checklist(?: list)?|check list|to-?do list)|(numbered list|bulleted list|bullet list))(?:[ \t]+(?:for|called|titled)[ \t]+([^:.,;\n]{1,60})(?=:))?(?:[ \t]*([:.,])|[ \t]+(?:of|with|containing)\b[,:]?|(?=[^:.,\n]*;))[ \t]+"#)
    private static let label = regex(
        #"(?:^|(?<=[.!?]\s))((?:(?:here is|here's|this is) )?(?:(?:my|our|the|a|today's|this week's|weekly) )?(?:(?:(?:shopping|grocery|groceries|packing|to-?do|guest|reading|wish|punch|task|supply|invite) )list|checklist|list|ingredients|action items|next steps|agenda(?: items)?|supplies|things to (?:do|buy|bring|pack|get|fix|discuss)(?: [\w']+){0,3}|(two|three|four|five|six|seven|eight|nine|ten|[2-9]|10) (?:things|items|steps|reasons|points|questions|tasks|options|goals|ideas)))[ \t]*([:.,])[ \t]+"#)

    private func commaList(in text: String) -> FoundList? {
        let ns = text as NSString
        let all = NSRange(location: 0, length: ns.length)
        func group(_ match: NSTextCheckingResult, _ index: Int) -> String? {
            match.range(at: index).location == NSNotFound ? nil : ns.substring(with: match.range(at: index))
        }
        for match in Self.opener.matches(in: text, range: all) {
            let kind = (group(match, 1) ?? group(match, 2) ?? "").lowercased()
            let rest = ns.substring(from: NSMaxRange(match.range))
            let isPlainlyOpened = group(match, 4) != nil
            guard let (parts, after) = listParts(of: rest, bySentence: isPlainlyOpened),
                  parts.count >= (isPlainlyOpened || rest.contains(";") ? 2 : 3) else { continue }
            // "Create a checklist with your team, review it and send it" gives instructions, not items.
            guard isPlainlyOpened || Self.startsWithVerb(parts[0]) || !parts.contains(where: Self.startsWithVerb) else { continue }
            let name = kind.hasPrefix("check") ? "Checklist" : kind.hasPrefix("to") ? "To-do list" : "List"
            return FoundList(before: ns.substring(to: match.range.location), title: group(match, 3).map { "\(name) for \($0):" },
                             items: parts.enumerated().map { index, part in
                                 Item(marker: kind.hasPrefix("num") ? .number(index + 1) : kind.hasPrefix("bullet") ? .bullet : .checkbox(done: false), text: part)
                             }, after: after)
        }
        for match in Self.label.matches(in: text, range: all) {
            let title = ns.substring(with: match.range(at: 1)), name = title.lowercased()
            let hasColon = group(match, 3) == ":"
            // Without a colon, only a named list that opens the dictation is certain.
            let isNamed = name.hasSuffix(" list") && !["the list", "my list", "our list", "a list", "is list"].contains { name.hasSuffix($0) }
            guard hasColon || (match.range.location == 0 && isNamed) else { continue }
            guard let (parts, after) = listParts(of: ns.substring(from: NSMaxRange(match.range)), bySentence: false),
                  !parts.contains(where: Self.startsWithClause) else { continue }
            let announced = group(match, 2).flatMap(Self.number)
            guard parts.count >= (announced ?? 3), announced == nil || announced == parts.count,
                  hasColon || parts.allSatisfy({ $0.split(separator: " ").count <= 5 }) else { continue }
            let isTask = ["checklist", "to-do list", "todo list", "task list", "punch list"].contains { name.hasSuffix($0) }
            return FoundList(before: ns.substring(to: match.range.location), title: title + ":", items: parts.enumerated().map {
                Item(marker: announced != nil ? .number($0 + 1) : isTask ? .checkbox(done: false) : .bullet, text: $1)
            }, after: after)
        }
        return nil
    }

    /// The items in one sentence, and the sentences after it. Quantities, dates and pairs such as
    /// "salt and pepper" stay whole.
    private func listParts(of text: String, bySentence: Bool) -> (parts: [String], after: String)? {
        let sentences = Self.sentences(in: text)
        guard let body = sentences.first else { return nil }
        let after = sentences.dropFirst().joined(separator: " ")
        let hasSemicolons = body.contains(";")
        let ns = body as NSString
        var parts: [String] = []
        var start = 0
        for comma in (hasSemicolons ? Self.semicolon : Self.itemComma).matches(in: body, range: NSRange(location: 0, length: ns.length)) {
            parts.append(ns.substring(with: NSRange(location: start, length: comma.range.location - start)))
            start = NSMaxRange(comma.range)
        }
        parts.append(ns.substring(from: start))
        parts = parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let last = parts[parts.count - 1]
        if last.lowercased().hasPrefix("and ") {
            parts[parts.count - 1] = String(last.dropFirst(4))
        } else if !hasSemicolons, let and = Self.itemAnd.matches(in: last, range: NSRange(location: 0, length: (last as NSString).length)).last {
            parts[parts.count - 1] = (last as NSString).substring(to: and.range.location)
            parts.append((last as NSString).substring(from: NSMaxRange(and.range)))
        }
        // "Start a checklist. Call Sam. Email Bob." has one item in each sentence.
        if parts.count == 1, bySentence, sentences.count >= 2 { return (sentences, "") }
        guard (2...30).contains(parts.count), parts.allSatisfy({ $0.count <= 100 && $0.contains(where: Self.isWordCharacter) }) else { return nil }
        return (parts, after)
    }

    private static let semicolon = regex(#";[ \t]*"#)
    private static let itemComma = regex(#",[ \t]+(?!\d{4}\b(?=[ \t,.]|$))"#)
    private static let itemAnd = regex(
        #"(?<!\b(?:mac|macaroni|salt|fish|rice|half|pros|terms|arts|bed|black|peanut butter))[ \t]+and[ \t]+"#)

    // MARK: "First, … Second, …" and "one … two …"

    private static let ordinals = ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth"]
    private static let ordinalMarker = regex(#"(?:^|(?<=\s))(?:and then |and |then )?("# + ordinals.joined(separator: "|")
        + #")(?:ly| of all)?([.,:]?)(?:[ \t]+|$)"#)
    private static let cardinalMarker = regex(#"(?:^|(?<=\s))("# + SmartFormatting.numberWords.joined(separator: "|") + #"|\d{1,2})([.,:)]?)(?:[ \t]+|$)"#)
    private static let introduces = regex(#"\b(?:list|things|steps|items|reasons|points|tasks|questions|options|goals|ideas|updates|following|things to \w+)[ \t]*[:.,]?$"#)
    private static let lastly = regex(#"(?<=[.!?]\s)(?:and )?(?:finally|lastly|last)\b,?[ \t]+"#)

    private func countedList(in text: String) -> FoundList? {
        counted(text, by: Self.ordinalMarker, isOrdinal: true) ?? counted(text, by: Self.cardinalMarker, isOrdinal: false)
    }

    private func counted(_ text: String, by regex: NSRegularExpression, isOrdinal: Bool) -> FoundList? {
        let ns = text as NSString
        guard ns.length <= 100_000 else { return nil }
        var isIntroduced = false
        var markers: [NSTextCheckingResult] = []
        var unmarked = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let word = ns.substring(with: match.range(at: 1)).lowercased()
            let value = isOrdinal ? Self.ordinals.firstIndex(of: word).map { $0 + 1 } : Self.number(word)
            guard value == markers.count + 1 else { continue }
            let before = ns.substring(to: match.range.location).trimmingCharacters(in: .whitespaces)
            let mark = ns.substring(with: match.range(at: 2))
            let after = String(ns.substring(from: NSMaxRange(match.range)).prefix(80))
            if let previous = Self.lowercasedWords(String(before.suffix(40))).last, before.last?.isLetter == true,
               Self.determinerSet.contains(previous) { continue }
            let startsSentence = before.last.map { ".!?:;\n".contains($0) } ?? true
            if markers.isEmpty {
                isIntroduced = Self.matches(Self.introduces, before)
                guard startsSentence || isIntroduced else { continue }
            }
            // "2. Call Sam" is a marker wherever it stands. "Two" and "2" alone may be a quantity, so
            // they count only in an introduced list, before a word that cannot follow a quantity.
            let isWritten = [".", ")"].contains(mark) && Int(word) != nil && after.first.map { Self.isWordCharacter($0) && !$0.isNumber } == true
            let isPaused = !mark.isEmpty && (startsSentence || (before.last == "," && (isOrdinal || isIntroduced)))
            let isLed = (isOrdinal || isIntroduced) && (Self.startsWithDeterminer(after) || Self.startsWithVerb(after))
            guard isWritten || isPaused || isLed else { continue }
            if mark.isEmpty, !startsSentence { unmarked += 1 }
            markers.append(match)
        }
        guard markers.count >= 2, unmarked == 0 || markers.count >= 3 else { return nil }

        var items: [String] = []
        for (index, match) in markers.enumerated() {
            let start = NSMaxRange(match.range)
            let end = index + 1 < markers.count ? markers[index + 1].range.location : ns.length
            items.append(ns.substring(with: NSRange(location: start, length: max(0, end - start))).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let last = items[items.count - 1] as NSString
        if isOrdinal, let match = Self.lastly.firstMatch(in: last as String, range: NSRange(location: 0, length: last.length)) {
            items[items.count - 1] = last.substring(to: match.range.location).trimmingCharacters(in: .whitespaces)
            items.append(last.substring(from: NSMaxRange(match.range)))
        }
        // An argument told in full sentences ("First, I want to thank…") reads better as prose, unless
        // the speaker announced a list: "Here are the updates. First, we hired Ann."
        if isOrdinal, !isIntroduced, items.contains(where: Self.startsWithClause) { return nil }
        guard items.allSatisfy({ $0.contains(where: Self.isWordCharacter) }),
              items.dropLast().allSatisfy({ Self.sentences(in: $0).count <= 2 }) else { return nil }
        return FoundList(before: ns.substring(to: markers[0].range.location),
                         items: items.enumerated().map { Item(marker: .number($0 + 1), text: $1) })
    }

    // MARK: "First, … Then, … Finally, …"

    private static let firstStep = regex(#"^(?:first|first of all|to start)\b,?[ \t]+"#)
    private static let laterStep = regex(#"^(?:and then|and next|second|third|fourth|fifth|then|next|after that)\b,?[ \t]+"#)
    private static let lastStep = regex(#"^(?:and )?(?:finally|lastly|last)\b,?[ \t]+"#)

    /// Instructions only: every sentence opens with its cue and then a verb.
    private func steps(in text: String) -> FoundList? {
        let sentences = Self.sentences(in: text)
        func dropping(_ regex: NSRegularExpression, _ sentence: String) -> String? {
            let ns = sentence as NSString
            guard let match = regex.firstMatch(in: sentence, range: NSRange(location: 0, length: ns.length)) else { return nil }
            let rest = ns.substring(from: NSMaxRange(match.range))
            return Self.startsWithVerb(rest) ? rest : nil
        }
        guard let start = sentences.firstIndex(where: { dropping(Self.firstStep, $0) != nil }),
              let first = dropping(Self.firstStep, sentences[start]) else { return nil }
        var items = [first]
        for index in sentences.indices.dropFirst(start + 1) {
            if let last = dropping(Self.lastStep, sentences[index]) {
                items.append(last)
                guard items.count >= 3 else { return nil }
                return FoundList(before: sentences[..<start].joined(separator: " "),
                                 items: items.enumerated().map { Item(marker: .number($0 + 1), text: $1) },
                                 after: sentences[(index + 1)...].joined(separator: " "))
            }
            guard let step = dropping(Self.laterStep, sentences[index]) else { return nil }
            items.append(step)
        }
        return nil
    }

    // MARK: Topics

    private static let topicChange = regex(
        #"(?<=[.!?])[ \t]+(?=(?:on another note|on a different note|on a separate note|moving on to|moving on,|switching gears|changing the subject|changing topics|separately,|in summary,|to summarize,|in conclusion,|as for the|next topic|one more thing[,.:]|another thing[,.:]))"#)

    /// Longer passages break only where the speaker says the topic changes.
    private func topics(in text: String) -> [Block] {
        guard text.count >= 180 else { return [Block(content: .text(text))] }
        let ns = text as NSString
        var blocks: [Block] = []
        var start = 0
        for match in Self.topicChange.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            blocks.append(Block(content: .text(ns.substring(with: NSRange(location: start, length: match.range.location - start))), isSeparate: start > 0))
            start = NSMaxRange(match.range)
        }
        blocks.append(Block(content: .text(ns.substring(from: start)), isSeparate: start > 0))
        return blocks
    }

    // MARK: - Email

    private static let greeting = try! NSRegularExpression(
        pattern: #"^((?:Hi|Hello|Hey|Dear|Good (?:morning|afternoon|evening))((?: (?:\p{Lu}[\p{L}'’.-]*|and|all|team|everyone|there|folks|both|sir|madam)){0,4}))[,:.!][ \t]+(?=\S)(?!(?i:new (?:line|paragraph))\b)"#)
    private static let signOff = try! NSRegularExpression(
        pattern: #"(?<=[.!?])[ \t]+((?i:best|best regards|kind regards|warm regards|regards|sincerely|thanks|thank you|many thanks|thanks again|cheers|respectfully|all the best|blessings)),?[ \t]+(\p{Lu}[\p{L}'’-]+(?: \p{Lu}(?:\.|[\p{L}'’-]*)){0,2})[.]?$"#)

    private func emailParts(of text: String) -> (greeting: String?, body: String, signOff: [String]) {
        var body = text as NSString
        var greeting: String?
        var signOff: [String] = []
        if let match = Self.greeting.firstMatch(in: text, range: NSRange(location: 0, length: body.length)) {
            let opening = body.substring(with: match.range(at: 1))
            if match.range(at: 2).length > 0 || opening.hasPrefix("Good") {
                greeting = opening + ","
                body = body.substring(from: NSMaxRange(match.range)) as NSString
            }
        }
        if let match = Self.signOff.firstMatch(in: body as String, range: NSRange(location: 0, length: body.length)) {
            let name = body.substring(with: match.range(at: 2))
            // "Thanks, Sam." to the person being greeted is not a signature.
            let greeted = Self.lowercasedWords(greeting ?? "")
            if Self.lowercasedWords(name).allSatisfy({ !greeted.contains($0) }) {
                signOff = [body.substring(with: match.range(at: 1)) + ",", name]
                body = body.substring(to: match.range.location) as NSString
            }
        }
        return (greeting, body as String, signOff)
    }

    // MARK: - Finishing

    private static let closer = regex(
        #"^(?:thanks|thank you|let me know|please let|i|i'll|i'm|i've|we|we'll|that's|that is|those are|can you|could you|would you|call me|text me|see you|talk (?:to you )?soon|hope|sorry|does that|does this|sound good|anyway|okay|ok|cheers)\b"#)

    /// Tidies items, moves a closing sentence out of the last one, and punctuates the introduction.
    private func finished(_ blocks: [Block]) -> [Block] {
        var out: [Block] = []
        for block in blocks {
            switch block.content {
            case .heading:
                out.append(block)
            case .text(let text):
                // A spoken paragraph starts a sentence.
                out.append(Block(content: .text(block.isSeparate ? Self.capitalized(text) : text), isSeparate: block.isSeparate))
            case .list(let items):
                let (items, after) = tidied(items)
                guard !items.isEmpty else { continue }
                if case .text(let intro)? = out.last?.content, !block.isSeparate {
                    out[out.count - 1].content = .text(Self.introduction(intro))
                }
                out.append(Block(content: .list(items), isSeparate: block.isSeparate))
                if !after.isEmpty { out.append(Block(content: .text(after), isSeparate: true)) }
            }
        }
        return out
    }

    private static func introduction(_ text: String) -> String {
        guard let last = text.last else { return text }
        if last == "," || (last == "." && matches(introduces, text)) { return text.dropLast() + ":" }
        return last.isLetter || last.isNumber ? text + ":" : text
    }

    private static let connector = regex(#"(?:[ \t]*[,;]+|[,]?[ \t]+(?:and then|and|then))[ \t]*$"#)

    private func tidied(_ items: [Item]) -> ([Item], after: String) {
        var items = items
        for index in items.indices {
            var text = items[index].text.trimmingCharacters(in: .whitespacesAndNewlines)
            if index < items.count - 1 {
                text = Self.connector.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: "")
            }
            items[index].text = text
        }
        items.removeAll { $0.text.isEmpty }
        // Nothing can be nested under nothing.
        if let top = items.firstIndex(where: { $0.level == 0 }) ?? items.indices.last.map({ $0 + 1 }) {
            for index in items.indices.prefix(top) { items[index].level = 0 }
        }
        var after = ""
        if items.count >= 2, items.dropLast().allSatisfy({ Self.sentences(in: $0.text).count == 1 }) {
            let sentences = Self.sentences(in: items[items.count - 1].text)
            if let close = sentences.indices.dropFirst().first(where: { Self.matches(Self.closer, sentences[$0]) }) {
                items[items.count - 1].text = sentences[..<close].joined(separator: " ")
                after = sentences[close...].joined(separator: " ")
            }
        }
        // Short items read as a list, not as sentences.
        let isShort = items.allSatisfy { Self.sentences(in: $0.text).count == 1 && $0.text.split(separator: " ").count <= 14 }
        for index in items.indices {
            if isShort, items[index].text.hasSuffix("."), !Self.matches(Self.abbreviation, items[index].text) { items[index].text.removeLast() }
            items[index].text = Self.capitalized(items[index].text)
        }
        return (items, after)
    }

    // MARK: - Words

    private static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }

    /// Stand-ins for quotations, links and snippets (see `SmartFormatting.Masked`).
    static func isLiteral(_ scalar: UnicodeScalar) -> Bool { (0xE000...0xF8FF).contains(scalar.value) }

    /// Capitalizes an ordinary lowercase word. Names such as "iPhone", numbers and literals are left alone.
    static func capitalized(_ text: String) -> String {
        let word = text.prefix { !$0.isWhitespace }
        let letters = word.last.map { ",;:!?.".contains($0) } == true ? word.dropLast() : word
        guard let first = letters.first, letters.allSatisfy({ $0.isLowercase || "'’-".contains($0) }) else { return text }
        return first.uppercased() + text.dropFirst()
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character.unicodeScalars.contains(where: isLiteral)
    }

    private static let abbreviation = regex(#"(?:^|[\s(])(?:dr|mr|mrs|ms|st|jr|sr|prof|vs|e\.g|i\.e|a\.m|p\.m|approx|inc|no|[b-hj-z])\.$"#)
    private static let sentenceEnd = regex(#"[.!?]+["”)]?[ \t]+"#)

    static func sentences(in text: String) -> [String] {
        let ns = text as NSString
        var out: [String] = []
        var start = 0
        for match in sentenceEnd.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let sentence = ns.substring(with: NSRange(location: start, length: NSMaxRange(match.range) - start)).trimmingCharacters(in: .whitespaces)
            let next = ns.substring(from: NSMaxRange(match.range)).first
            // "8 a.m. tomorrow" goes on. "Ends at 8 a.m. Bring water." does not.
            if matches(abbreviation, sentence), !(sentence.lowercased().hasSuffix(".m.") && next?.isUppercase == true) { continue }
            if !sentence.isEmpty { out.append(sentence) }
            start = NSMaxRange(match.range)
        }
        let rest = ns.substring(from: start).trimmingCharacters(in: .whitespacesAndNewlines)
        return rest.isEmpty ? out : out + [rest]
    }

    private static let clauseStarts: Set<String> = [
        "i", "i'm", "i'll", "i've", "i'd", "we", "we're", "we'll", "we've", "he", "she", "they", "you", "you're", "it", "it's", "there",
        "there's", "this", "that", "that's", "did", "does", "is", "are", "was", "were", "can", "could", "will", "would", "should", "have", "has",
        "what", "when", "where", "why", "how", "who", "because", "if", "he's", "she's", "they're",
    ]
    private static func startsWithClause(_ text: String) -> Bool {
        lowercasedWords(String(text.prefix(40))).first.map { clauseStarts.contains($0.replacingOccurrences(of: "’", with: "'")) } ?? false
    }

    private static func startsWithDeterminer(_ text: String) -> Bool {
        if text.unicodeScalars.first.map(isLiteral) == true { return true }
        return ["the", "a", "an", "my", "your", "our", "their", "his", "her"].contains(lowercasedWords(String(text.prefix(40))).first ?? "")
    }

    /// Verbs that open an instruction. Several are nouns too, so the next word must not make them one:
    /// "second call was at ten".
    private static let verbs: Set<String> = [
        "add", "ask", "bake", "book", "bring", "build", "buy", "call", "cancel", "change", "charge", "check", "choose", "clean", "click", "close",
        "collect", "confirm", "connect", "cook", "copy", "create", "cut", "decide", "delete", "do", "download", "draft", "drain", "drop", "email", "fill",
        "find", "finish", "fix", "follow", "get", "give", "go", "grab", "heat", "install", "invite", "keep", "let", "lock", "log", "look",
        "make", "meet", "message", "mix", "move", "open", "order", "pack", "pay", "pick", "plan", "plug", "pour", "preheat", "prepare", "press",
        "print", "put", "read", "remove", "replace", "reply", "restart", "return", "review", "rinse", "run", "save", "schedule", "select", "send", "set",
        "share", "sign", "start", "stir", "stop", "submit", "take", "talk", "tell", "test", "text", "turn", "unplug", "update", "upload", "use", "verify",
        "visit", "wait", "wash", "write",
    ]
    private static let afterNoun: Set<String> = [
        "was", "is", "were", "are", "went", "will", "has", "had", "of", "comes", "came", "due", "goes", "takes", "starts", "ends", "at", "on", "in",
    ]
    private static func startsWithVerb(_ text: String) -> Bool {
        let words = lowercasedWords(String(text.prefix(80)))
        guard let first = words.first, verbs.contains(first) else { return false }
        return words.count == 1 || !(afterNoun.contains(words[1]) || words[1].hasSuffix("ed"))
    }
}
