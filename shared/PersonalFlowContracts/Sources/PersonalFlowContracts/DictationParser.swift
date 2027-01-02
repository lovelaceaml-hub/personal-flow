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
            blocks = joiningCountedLines(blocks)
            blocks = blocks.enumerated().flatMap { index, block -> [Block] in
                guard case .text(let text) = block.content else { return [block] }
                // The line that introduces a spoken list is not a list of its own.
                if index + 1 < blocks.count, !blocks[index + 1].isSeparate, case .list = blocks[index + 1].content { return [block] }
                var found = impliedBlocks(in: text, using: impliedLists[...])
                found[0].isSeparate = block.isSeparate
                return found
            }
        }
        return finished(blocks)
    }

    /// "First, …", "Second, …" on lines of their own are one list. Each line must open with its marker
    /// and become exactly one item. Otherwise the lines stay as they were.
    private func joiningCountedLines(_ blocks: [Block]) -> [Block] {
        func line(_ index: Int) -> String? {
            guard blocks.indices.contains(index), case .text(let text) = blocks[index].content else { return nil }
            return text
        }
        func opens(_ regex: NSRegularExpression, _ text: String) -> Bool {
            regex.firstMatch(in: text, options: .anchored, range: NSRange(location: 0, length: (text as NSString).length)) != nil
        }
        func isMarked(_ text: String) -> Bool {
            [Self.ordinalMarker, Self.cardinalMarker, Self.firstStep, Self.laterStep, Self.lastStep].contains { opens($0, text) }
        }
        var out: [Block] = []
        var index = 0
        while index < blocks.count {
            var end = index
            // Another "First" starts the next list.
            while let text = line(end), isMarked(text), end == index || !opens(Self.firstMarker, text) { end += 1 }
            guard end - index >= 2 else {
                out.append(blocks[index])
                index += 1
                continue
            }
            let lines = (index..<end).compactMap(line).map { $0.last.map(Self.isWordCharacter) == true ? $0 + "." : $0 }
            // The line before may announce the list: "Here are the updates."
            var introduction: String?
            if !blocks[index].isSeparate, case .text(let text)? = out.last?.content { introduction = text }
            let found = impliedBlocks(in: ([introduction].compactMap { $0 } + lines).joined(separator: " "), using: impliedLists[...])
            let position = introduction == nil ? 0 : 1
            if found.indices.contains(position), case .list(let items) = found[position].content, items.count == lines.count,
               position == 0 || found[0].content == .text(introduction ?? "") {
                for (offset, item) in items.enumerated() {
                    // A new paragraph keeps its blank line. The numbers carry on after it.
                    let isSeparate = blocks[index + offset].isSeparate
                    if offset > 0, !isSeparate, case .list(let earlier)? = out.last?.content {
                        out[out.count - 1].content = .list(earlier + [item])
                    } else {
                        out.append(Block(content: .list([item]), isSeparate: isSeparate))
                    }
                }
                out += found[(position + 1)...]
            } else {
                out += blocks[index..<end]
            }
            index = end
        }
        return out
    }

    /// Repair items run together on one line, leaving other lines as given.
    func separatingNumberedItems(in text: String) -> String {
        text.components(separatedBy: "\n").map { line in
            guard line.first?.isNumber == true, case let found = document(from: line), found.blocks.count == 1,
                  case .list(let items)? = found.blocks.first?.content, items.count > 1 else { return line }
            return found.text()
        }.joined(separator: "\n")
    }

    /// A person choosing a list format already supplied the intent. Only here can
    /// the sentences after a list title stand for items with no markers at all.
    func selectedList(from text: String) -> FormattedDocument? {
        let existing = FormattedDocument(layout: text)
        if existing.itemTexts.count >= 2 { return FormattedDocument(layout: separatingNumberedItems(in: text)) }
        let parsed = document(from: text)
        if parsed.itemTexts.count >= 2 { return parsed }
        let ns = text as NSString
        guard let match = Self.titleWithPause.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let title = ns.substring(with: match.range).trimmingCharacters(in: .whitespacesAndNewlines)
        let rest = ns.substring(from: NSMaxRange(match.range))
        var parts = FormattedDocument(layout: rest).blocks.flatMap { block -> [String] in
            switch block.content {
            case .list(let items): items.map(\.text)
            case .text(let line), .heading(let line): Self.sentences(in: line)
            }
        }
        if parts.count == 1, title.hasSuffix(":"),
           let separated = listParts(in: ns, from: NSMaxRange(match.range)), separated.end == ns.length,
           separated.parts.count >= 3 || separated.hasSemicolons {
            parts = separated.parts
        }
        guard parts.count >= 2 else { return existing }
        let items = parts.map { Item(marker: .bullet, text: $0) }
        return FormattedDocument(blocks: finished([Block(content: .text(title)), Block(content: .list(items))]))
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
        /// A new paragraph between two items keeps its blank line.
        var continuesList: Bool { inList && gap < 2 }

        func add(_ content: FormattedDocument.Content) {
            blocks.append(Block(content: content, isSeparate: !blocks.isEmpty && gap > 1))
            gap = 0
        }
        func append(_ item: Item) {
            if continuesList, case .list(var items)? = blocks.last?.content {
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
                if continuesList, marker == .bullet, case .list(let items)? = blocks.last?.content,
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
        var ended = 0
        for match in Self.endList.matches(in: text, range: all) {
            let since = NSRange(location: ended, length: match.range.location - ended)
            guard match.range.location > firstItem || options.infersStructure && isList(ns.substring(with: since)) else { continue }
            hits.append(Hit(range: match.range, cue: .endList))
            ended = NSMaxRange(match.range)
        }

        var kept: [Hit] = []
        for var hit in hits.sorted(by: { $0.range.location < $1.range.location }) {
            let taken = kept.last.map { NSMaxRange($0.range) } ?? 0
            if hit.range.location < taken {
                // Two cues in a row may share the space between them. Sharing a word is an overlap.
                let shared = NSRange(location: hit.range.location, length: min(taken, NSMaxRange(hit.range)) - hit.range.location)
                guard NSMaxRange(hit.range) > taken, ns.substring(with: shared).allSatisfy(\.isWhitespace) else { continue }
                hit.range = NSRange(location: taken, length: NSMaxRange(hit.range) - taken)
            }
            kept.append(hit)
        }
        return kept
    }

    private func isList(_ text: String) -> Bool {
        impliedLists.contains { !$0(text).isEmpty }
    }

    private static let determiners = SpokenCommands.determiners
    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    }

    private static let newline = regex(#"[ \t]*\n[ \t\n]*"#)
    // Common uses of the words as ordinary prose are skipped: "a new line of credit", "new line cooks".
    private static let notMentioned = #"(?:^|(?<!\b(?:"# + determiners + #"|this|his|her|its|brand|word|words|phrase|type|say|says|insert|press|called))[ \t]+|(?<=\n))"#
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
        let before = Self.words(before: match.range.location, in: ns)
        let next = Self.lowercasedWords(Self.words(after: match.range, in: ns)).first ?? ""
        if ["is", "are", "was", "were", "of", "means", "works"].contains(next) { return false }
        if ns.substring(with: match.range(at: 1)).lowercased() == "check box", Self.number(next) != nil { return false }

        guard let closed = before.last, !".!?:;,\n".contains(closed) else { return true }
        let words = Self.lowercasedWords(before)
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
            let before = Self.words(before: match.range.location, in: ns)
            let next = Self.lowercasedWords(Self.words(after: match.range, in: ns)).first ?? ""
            if match.range(at: 3).length == 0, Self.notAfterNumber.contains(next) { return false }
            guard let last = before.last, !".!?:;,\n".contains(last) else { return true }
            return Self.lowercasedWords(before).last.map { !Self.numberMentions.contains($0) } ?? true
        }
        guard let first = hits.first else { return [] }
        // "I have number one hits and number two pencils" opens no list.
        let before = Self.words(before: first.range.location, in: ns), after = Self.words(after: first.range, in: ns)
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

    private struct FoundList {
        /// From the first word of its title or first item to the end of its last item.
        var range: NSRange
        var title: String?
        var items: [Item]
    }

    /// The kinds of implied list, surest first. Each reads the text once, from left to right, and the
    /// next kind reads only what is left between the lists already found.
    private var impliedLists: [(String) -> [FoundList]] {
        // "List: first, pack, second, call, third, go" has three items, not six.
        [{ counted($0, by: Self.ordinalMarker, isOrdinal: true) },
         { counted($0, by: Self.cardinalMarker, isOrdinal: false) }, commaLists, steps]
    }

    private func impliedBlocks(in text: String, using kinds: ArraySlice<(String) -> [FoundList]>) -> [Block] {
        guard let lists = kinds.first else { return topics(in: text) }
        let ns = text as NSString
        var blocks: [Block] = []
        var position = 0
        func addProse(to end: Int) {
            let words = ns.substring(with: NSRange(location: position, length: end - position)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !words.isEmpty else { return }
            var prose = impliedBlocks(in: words, using: kinds.dropFirst())
            if !blocks.isEmpty { prose[0].isSeparate = true }
            blocks += prose
        }
        for list in lists(text) {
            addProse(to: list.range.location)
            // A list with its own title starts a new paragraph. A list after its introduction does not.
            var followsList = false
            if case .list? = blocks.last?.content { followsList = true }
            if let title = list.title { blocks.append(Block(content: .text(Self.capitalized(title)), isSeparate: !blocks.isEmpty)) }
            blocks.append(Block(content: .list(list.items), isSeparate: list.title == nil && followsList))
            position = NSMaxRange(list.range)
        }
        addProse(to: ns.length)
        return blocks
    }

    // MARK: "Shopping list: apples, pears and milk"

    private static let opener = regex(
        #"(?:^|(?<=[.!?]\s))(?:please )?(?:(?:make|create|start|begin|write|add) (?:a |an |me a )?(numbered list|bulleted list|bullet list|bullet point list|checklist(?: list)?|check list|to-?do list)|(numbered list|bulleted list|bullet list))(?:[ \t]+(?:for|called|titled)[ \t]+([^:.,;\n]{1,60})(?=:))?(?:[ \t]*([:.,])|[ \t]+(?:of|with|containing)\b[,:]?|(?=[^:.,\n]*;))[ \t]+"#)
    /// "Make a list: milk, eggs, bread". The pause is what shows that the items follow. "Make a list of
    /// milk, eggs and bread" may be a request to somebody else, and formatting it would delete the request.
    private static let plainOpener = regex(
        #"(?:^|(?<=[.!?]\s))(?:make|create|start|begin|write) (?:a |me a )(?:new )?((?:"# + namedLists + #") )?list(?:[ \t]+(?:of|for)[ \t]+([^:.,;\n]{1,60})(?=:))?[ \t]*([:.])[ \t]+"#)
    private static let namedLists = "shopping|grocery|groceries|packing|guest|reading|wish|supply|invite"
    private static let label = regex(
        #"(?:^|(?<=[.!?]\s))((?:(?:here is|here are|here's|this is|these are) )?(?:(?:my|our|your|the|a|today's|tomorrow's|this week's|next week's|weekly) )?(?:(?:(?:"#
            + namedLists + #"|to-?do|punch|task) )list|checklist|list|ingredients|supplies|((?:(?:main|top|key|open|new|other) )?(?:action items|to-?dos?|to dos?|tasks|next steps|follow[- ]?ups|reminders|goals|priorities|decisions|deliverables|assignments|takeaways|announcements|updates|highlights|questions|issues|talking points|agenda(?: items)?))|things to (?:do|buy|bring|pack|get|fix|discuss)(?: [\w']+){0,3}|(two|three|four|five|six|seven|eight|nine|ten|[2-9]|10) (?:things|items|steps|reasons|points|questions|tasks|options|goals|ideas))(?:[ \t]+(?:for|from|this|before|after)[ \t]+[^:.,;\n]{1,40}(?=[ \t]*:))?)[ \t]*([:.,])[ \t]+"#)
    /// "Here are the verses: …". Anything can be announced this way, so the items must be short.
    private static let announcement = regex(
        #"(?:^|(?<=[.!?]\s))(here are (?:the|my|our|your|his|her|their|some|a few|today's) [^:.,;!?\n]{1,60}?)[ \t]*:[ \t]+"#)

    private func commaLists(in text: String) -> [FoundList] {
        let ns = text as NSString
        let all = NSRange(location: 0, length: ns.length)
        // At the same place the more exact reading comes first.
        let readings: [(NSRegularExpression, (NSTextCheckingResult, NSString) -> FoundList?)] = [
            (Self.opener, openedList), (Self.plainOpener, plainlyOpenedList), (Self.label, labelledList), (Self.announcement, announcedList),
        ]
        let starts = readings.enumerated().flatMap { order, reading in
            reading.0.matches(in: text, range: all).map { (match: $0, order: order) }
        }.sorted { ($0.match.range.location, $0.order) < ($1.match.range.location, $1.order) }
        var lists: [FoundList] = []
        for start in starts where start.match.range.location >= (lists.last.map { NSMaxRange($0.range) } ?? 0) {
            if let list = readings[start.order].1(start.match, ns) { lists.append(list) }
        }
        return lists
    }

    private static func group(_ index: Int, of match: NSTextCheckingResult, in ns: NSString) -> String? {
        match.range(at: index).location == NSNotFound ? nil : ns.substring(with: match.range(at: index))
    }

    private func openedList(_ match: NSTextCheckingResult, in ns: NSString) -> FoundList? {
        let kind = (Self.group(1, of: match, in: ns) ?? Self.group(2, of: match, in: ns) ?? "").lowercased()
        let isPlainlyOpened = Self.group(4, of: match, in: ns) != nil
        guard let found = listParts(in: ns, from: NSMaxRange(match.range), bySentence: isPlainlyOpened),
              found.parts.count >= (isPlainlyOpened || found.hasSemicolons ? 2 : 3) else { return nil }
        // "Create a checklist with your team, review it and send it" gives instructions, not items.
        guard isPlainlyOpened || Self.startsWithVerb(found.parts[0]) || !found.parts.contains(where: Self.startsWithVerb) else { return nil }
        let name = kind.hasPrefix("check") ? "Checklist" : kind.hasPrefix("to") ? "To-do list" : "List"
        return FoundList(range: NSRange(location: match.range.location, length: found.end - match.range.location),
                         title: Self.group(3, of: match, in: ns).map { "\(name) for \($0):" },
                         items: found.parts.enumerated().map { index, part in
                             Item(marker: kind.hasPrefix("num") ? .number(index + 1) : kind.hasPrefix("bullet") ? .bullet : .checkbox(done: false), text: part)
                         })
    }

    private func plainlyOpenedList(_ match: NSTextCheckingResult, in ns: NSString) -> FoundList? {
        let hasColon = Self.group(3, of: match, in: ns) == ":"
        guard let found = listParts(in: ns, from: NSMaxRange(match.range)), found.parts.count >= (hasColon ? 2 : 3),
              !found.parts.contains(where: Self.startsWithClause),
              // "Make a list. Check it twice, call Sam and go." is three instructions.
              hasColon || found.parts.allSatisfy({ Self.shape($0) == .noun }) else { return nil }
        let title = Self.group(1, of: match, in: ns).map { Self.capitalized($0) + "list:" }
            ?? Self.group(2, of: match, in: ns).map { Self.capitalized($0) + ":" }
        return FoundList(range: NSRange(location: match.range.location, length: found.end - match.range.location),
                         title: title, items: found.parts.map { Item(marker: .bullet, text: $0) })
    }

    private func labelledList(_ match: NSTextCheckingResult, in ns: NSString) -> FoundList? {
        let title = ns.substring(with: match.range(at: 1)), name = title.lowercased()
        let isWork = Self.group(2, of: match, in: ns) != nil
        let announced = Self.group(3, of: match, in: ns).flatMap(Self.number)
        let hasColon = Self.group(4, of: match, in: ns) == ":"
        // Without a colon, only a named list that opens the dictation is certain.
        let isNamed = name.hasSuffix(" list") && !["the list", "my list", "our list", "a list", "is list"].contains { name.hasSuffix($0) }
        guard hasColon || (match.range.location == 0 && isNamed),
              let found = listParts(in: ns, from: NSMaxRange(match.range), dropsOr: name.contains("option")) else { return nil }
        let parts = found.parts
        // Work can be told in full sentences: "Action items: Rosa will call the venue, Omar will …".
        if isWork || announced != nil {
            guard found.hasSemicolons || (parts.count >= 3 ? Self.areWholeItems(parts) : isWork && Self.areTwoWholeItems(parts)
                || announced == 2 && !parts.contains(where: Self.startsWithClause)) else { return nil }
        } else {
            guard parts.count >= 3, !parts.contains(where: Self.startsWithClause) else { return nil }
        }
        guard announced == nil || announced == parts.count,
              hasColon || parts.allSatisfy({ $0.split(separator: " ").count <= 5 }) else { return nil }
        let isTask = ["checklist", "to-do list", "todo list", "task list", "punch list", "to-do", "todo", "to do", "to-dos", "todos", "to dos"].contains { name.hasSuffix($0) }
        return FoundList(range: NSRange(location: match.range.location, length: found.end - match.range.location), title: title + ":",
                         items: parts.enumerated().map {
                             Item(marker: announced != nil ? .number($0 + 1) : isTask ? .checkbox(done: false) : .bullet, text: $1)
                         })
    }

    private func announcedList(_ match: NSTextCheckingResult, in ns: NSString) -> FoundList? {
        let title = ns.substring(with: match.range(at: 1)), name = title.lowercased()
        guard let found = listParts(in: ns, from: NSMaxRange(match.range), dropsOr: name.contains("option") || name.contains("choice")),
              found.parts.count >= 3, found.parts.allSatisfy({ $0.split(separator: " ").count <= 8 && Self.shape($0) != .clause }),
              Self.areWholeItems(found.parts) else { return nil }
        return FoundList(range: NSRange(location: match.range.location, length: found.end - match.range.location),
                         title: title + ":", items: found.parts.map { Item(marker: .bullet, text: $0) })
    }

    /// The items in one sentence, and where that sentence ends. Quantities, dates and pairs such as
    /// "salt and pepper" stay whole.
    private func listParts(
        in text: NSString, from start: Int, bySentence: Bool = false, dropsOr: Bool = false
    ) -> (parts: [String], end: Int, hasSemicolons: Bool)? {
        guard start < text.length else { return nil }
        let sentence = Self.sentence(in: text, from: start)
        let body = text.substring(with: sentence).trimmingCharacters(in: .whitespacesAndNewlines)
        let hasSemicolons = body.contains(";")
        let ns = body as NSString
        // "Buy milk (whole, not skim)" is one item.
        guard let asides = Self.parentheses(in: ns) else { return nil }
        func isAside(_ match: NSTextCheckingResult, from offset: Int = 0) -> Bool {
            asides.contains { NSLocationInRange(match.range.location + offset, $0) }
        }
        var parts: [String] = []
        var position = 0
        for comma in (hasSemicolons ? Self.semicolon : Self.itemComma).matches(in: body, range: NSRange(location: 0, length: ns.length))
        where !isAside(comma) {
            parts.append(ns.substring(with: NSRange(location: position, length: comma.range.location - position)))
            position = NSMaxRange(comma.range)
        }
        parts.append(ns.substring(from: position))
        parts = parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let last = parts[parts.count - 1]
        if last.lowercased().hasPrefix("and ") {
            parts[parts.count - 1] = String(last.dropFirst(4))
        } else if last.lowercased().hasPrefix("or ") {
            // "Monday, Tuesday or Friday" asks for one of them. Only a list of options says so in its title.
            guard dropsOr else { return nil }
            parts[parts.count - 1] = String(last.dropFirst(3))
        } else if !hasSemicolons, let and = Self.itemAnd.matches(in: last, range: NSRange(location: 0, length: (last as NSString).length))
            .last(where: { !isAside($0, from: ns.length - (last as NSString).length) }) {
            parts[parts.count - 1] = (last as NSString).substring(to: and.range.location)
            parts.append((last as NSString).substring(from: NSMaxRange(and.range)))
        }
        // "Start a checklist. Call Sam. Email Bob." has one item in each sentence.
        if parts.count == 1, bySentence {
            let sentences = Self.sentences(in: text.substring(from: start))
            if sentences.count >= 2 { return (sentences, text.length, false) }
        }
        guard (2...30).contains(parts.count), parts.allSatisfy({ $0.count <= 100 && $0.contains(where: Self.isWordCharacter) }) else { return nil }
        return (parts, NSMaxRange(sentence), hasSemicolons)
    }

    /// The text in parentheses, or nil when they do not pair up.
    private static func parentheses(in ns: NSString) -> [NSRange]? {
        var ranges: [NSRange] = [], open: [Int] = []
        for index in 0..<ns.length {
            switch ns.character(at: index) {
            case 0x28: open.append(index)
            case 0x29:
                guard let start = open.popLast() else { return nil }
                ranges.append(NSRange(location: start, length: index - start))
            default: break
            }
        }
        return open.isEmpty ? ranges : nil
    }

    private static let semicolon = regex(#";[ \t]*"#)
    private static let itemComma = regex(#",[ \t]+(?!\d{4}\b(?=[ \t,.]|$))"#)
    private static let itemAnd = regex(
        #"(?<!\b(?:mac|macaroni|salt|fish|rice|half|pros|terms|arts|bed|black|peanut butter))[ \t]+and[ \t]+"#)

    // MARK: "First, … Second, …" and "one … two …"

    private static let ordinals = ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth"]
    private static let ordinalMarker = regex(#"(?:^|(?<=\s))(?:and then |and |then )?("# + ordinals.joined(separator: "|")
        + #")(?:ly| of all)?([.,:]?)(?:[ \t]+|$)"#)
    // A recognizer can switch from "1. ... 2. ..." to "Third," in the same list.
    private static let cardinalMarker = regex(#"(?:^|(?<=\s))("# + SmartFormatting.numberWords.joined(separator: "|")
        + #"|\d{1,2}|(?:"# + ordinals.dropFirst().joined(separator: "|") + #")(?=[,:]))([.,:)]?)(?:[ \t]+|$)"#)
    private static let firstMarker = regex(#"^(?:first|one|1)\b"#)
    private static let numberedReferences: Set<String> = [
        "chapter", "section", "page", "paragraph", "line", "row", "column", "room", "version", "figure", "table", "slide",
    ]
    private static let introduces = regex(#"\b(?:list|things|steps|items|reasons|points|tasks|questions|options|goals|ideas|updates|following|things to \w+)[ \t]*[:.,]?$"#)
    // A descriptive title need not end in the word "list".
    private static let listTitle = #"(?:(?:here is|here['’]s|this is) )?(?:(?:a|the|my|our|your) )?(?:numbered )?list(?: (?:of|for) [^.,:;!?\n]{1,120})?"#
    private static let titleBeforeCount = regex(#"^"# + listTitle + #"[:.,]?$"#)
    private static let titleWithPause = regex(#"^"# + listTitle + #"[:.]\s+"#)
    private static let quantityTitle = regex(#"\b(?:(?:shopping|grocery|packing|supply) list|list of (?:supplies|ingredients|groceries|equipment|materials|quantities))[:.,]?$"#)
    private static let listRequest = regex(#"^(?:please )?(?:(?:make|create|start|begin|write) (?:a |me a )?(?:numbered )?list|numbered list)[:.,]?$"#)
    private static let lastly = regex(#"(?<=[.!?]\s)(?:and )?(?:finally|lastly|last)\b,?[ \t]+"#)
    /// Markers further apart than this do not count the same list.
    private static let longestItem = 2000

    private struct Count {
        var markers: [NSRange] = []
        var isIntroduced = false
        var firstNumber = 1
        var unmarked = 0
    }

    /// A transcript may retain only "Third," after the opening statement and two sentences.
    /// Recover those boundaries only under an explicit list title, never from an ordinal in prose.
    private func openingItems(in ns: NSString, before marker: NSRange, number: Int, first: NSRange?) -> Count? {
        guard (2...3).contains(number), marker.location < Self.longestItem * number,
              let title = Self.titleWithPause.firstMatch(in: ns as String, range: NSRange(location: 0, length: marker.location)) else { return nil }
        let start = NSMaxRange(first ?? title.range)
        let body = ns.substring(with: NSRange(location: start, length: marker.location - start))
        guard !Self.matches(Self.ordinalMarker, body), !Self.matches(Self.firstMarker, body) else { return nil }
        let sentences = Self.sentenceRanges(in: body as NSString)
        guard !sentences.isEmpty, sentences.count < number else { return nil }
        var markers = sentences.map { NSRange(location: start + $0.location, length: 0) }
        if let first {
            guard markers.count == number - 1 else { return nil }
            markers[0] = first
        }
        return Count(markers: markers, isIntroduced: true, firstNumber: number - markers.count)
    }

    private func counted(_ text: String, by regex: NSRegularExpression, isOrdinal: Bool) -> [FoundList] {
        let ns = text as NSString
        guard ns.length <= 100_000 else { return [] }
        var lists: [FoundList] = []
        var count = Count()
        func markerValue(_ word: String) -> Int? {
            Self.number(word) ?? Self.ordinals.firstIndex(of: word).map { $0 + 1 }
        }
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        for (index, match) in matches.enumerated() {
            let word = ns.substring(with: match.range(at: 1)).lowercased()
            if let last = count.markers.last, match.range.location - NSMaxRange(last) > Self.longestItem {
                countedList(count, to: match.range.location, in: ns, isOrdinal: isOrdinal).map { lists.append($0) }
                count = Count()
            }
            guard let value = markerValue(word) else { continue }
            let mark = ns.substring(with: match.range(at: 2))
            let before = Self.words(before: match.range.location, in: ns), after = Self.words(after: match.range, in: ns)
            if let previous = Self.lowercasedWords(before).last, before.last?.isLetter == true {
                if Self.determinerSet.contains(previous) { continue }
                if !isOrdinal, mark == ".", Self.numberedReferences.contains(previous) { continue }
            }
            let startsSentence = before.last.map { ".!?:;\n".contains($0) } ?? true
            // In "read page 2. 2. Print copies", the first 2 finishes the
            // instruction. Prefer the same marker at the start of the next sentence.
            if !isOrdinal, !startsSentence, mark == ".", matches.indices.contains(index + 1) {
                let next = matches[index + 1]
                if NSMaxRange(match.range) == next.range.location, next.range(at: 2).length > 0,
                   markerValue(ns.substring(with: next.range(at: 1)).lowercased()) == value { continue }
            }
            // In running prose "we finished third, so..." is not a cue.
            if isOrdinal, count.markers.isEmpty || (count.markers.count == 1 && count.isIntroduced && value == 3),
               mark == "," || mark == ":",
               startsSentence || ns.substring(with: match.range(at: 1)).first?.isUppercase == true,
               let opening = openingItems(in: ns, before: match.range, number: value, first: count.markers.first) {
                count = opening
            }
            // "First" may also start the next list.
            guard value == 1 || value == count.firstNumber + count.markers.count else { continue }
            let isIntroduced = value == 1 ? Self.matches(Self.introduces, before) || Self.matches(Self.titleBeforeCount, before) : count.isIntroduced
            guard value != 1 || startsSentence || isIntroduced else { continue }
            // "2. Call Sam" is a marker wherever it stands. Without punctuation,
            // look for actions or an announced list, and keep quantities and ranks.
            if !isOrdinal, value == 1, mark.isEmpty, Self.matches(Self.quantityTitle, before) { continue }
            if isOrdinal, mark.isEmpty, let noun = Self.lowercasedWords(after).first,
               ["grade", "graders", "place", "day", "street", "quarter", "shift", "floor"].contains(noun) { continue }
            let isWritten = [".", ")"].contains(mark) && Int(word) != nil && after.first.map { Self.isWordCharacter($0) && !$0.isNumber } == true
            let isPaused = !mark.isEmpty && (startsSentence || isIntroduced || (before.last == "," && isOrdinal))
            let isLed = (isOrdinal || isIntroduced) && (Self.startsWithVerb(after) || Self.startsWithDeterminer(after))
                || (isIntroduced && Self.startsCountedTask(after, ordinal: isOrdinal, continuing: count.markers.count >= 2 && value > 2))
            guard isWritten || isPaused || isLed else { continue }
            if value == 1 {
                countedList(count, to: match.range.location, in: ns, isOrdinal: isOrdinal).map { lists.append($0) }
                count = Count(isIntroduced: isIntroduced)
            }
            if mark.isEmpty, !startsSentence { count.unmarked += 1 }
            count.markers.append(match.range)
        }
        countedList(count, to: ns.length, in: ns, isOrdinal: isOrdinal).map { lists.append($0) }
        return lists
    }

    /// "Clearing the desk" is an action. An -ing ending alone can also
    /// belong to a quantity ("one cutting board"), so never start a list on it.
    private static func startsCountedTask(_ text: String, ordinal: Bool, continuing: Bool) -> Bool {
        let words = lowercasedWords(text)
        guard let first = words.first, !notAfterNumber.contains(first) else { return false }
        if startsWithClause(text) { return true }
        guard words.count >= 2 else { return false }
        if ordinal && (auxiliaries.contains(words[1]) || hasPresentVerb(text)) { return true }
        if ["the", "a", "an", "my", "our", "your", "their"].contains(words[1]) { return true }
        guard continuing else { return false }
        return ["up", "down", "out", "off"].contains(words[1]) || (first.count > 4 && first.hasSuffix("ing") && first != "thing")
    }

    private func countedList(_ count: Count, to limit: Int, in ns: NSString, isOrdinal: Bool) -> FoundList? {
        let markers = count.markers
        guard markers.count >= 2, count.unmarked == 0 || markers.count >= 3 else { return nil }
        func text(_ start: Int, _ end: Int) -> String {
            ns.substring(with: NSRange(location: start, length: max(0, end - start))).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var items = zip(markers, markers.dropFirst()).map { text(NSMaxRange($0), $1.location) }
        var start = NSMaxRange(markers[markers.count - 1])
        if isOrdinal, let match = Self.lastly.firstMatch(in: ns as String, range: NSRange(location: start, length: limit - start)),
           Self.sentences(in: text(start, match.range.location)).count <= 2 {
            items.append(text(start, match.range.location))
            start = NSMaxRange(match.range)
        }
        // When every item is one sentence, what follows the last one is not part of it.
        var end = limit
        if items.allSatisfy({ Self.sentences(in: $0).count == 1 }), start < limit { end = min(limit, NSMaxRange(Self.sentence(in: ns, from: start))) }
        guard items.allSatisfy({ Self.sentences(in: $0).count <= 2 }) else { return nil }
        items.append(text(start, end))
        // An argument told in full sentences ("First, I want to thank…") reads better as prose, unless
        // the speaker announced a list: "Here are the updates. First, we hired Ann."
        if isOrdinal, !count.isIntroduced, items.contains(where: Self.startsWithClause) { return nil }
        guard items.allSatisfy({ $0.contains(where: Self.isWordCharacter) }) else { return nil }
        let before = Self.words(before: markers[0].location, in: ns)
        let from = markers[0].location <= 80 && Self.matches(Self.listRequest, before) ? 0 : markers[0].location
        return FoundList(range: NSRange(location: from, length: end - from),
                         items: items.enumerated().map { Item(marker: .number($0 + count.firstNumber), text: $1) })
    }

    // MARK: "First, … Then, … Finally, …"

    private static let firstStep = regex(#"^(?:first|first of all|to start)\b,?[ \t]+"#)
    private static let laterStep = regex(#"^(?:and then|and next|second|third|fourth|fifth|then|next|after that)\b,?[ \t]+"#)
    private static let lastStep = regex(#"^(?:and )?(?:finally|lastly|last)\b,?[ \t]+"#)

    /// Instructions only: every sentence opens with its cue and then a verb.
    private func steps(in text: String) -> [FoundList] {
        let ns = text as NSString
        let ranges = Self.sentenceRanges(in: ns)
        func dropping(_ regex: NSRegularExpression, _ index: Int) -> String? {
            let sentence = ns.substring(with: ranges[index]).trimmingCharacters(in: .whitespacesAndNewlines) as NSString
            guard let match = regex.firstMatch(in: sentence as String, range: NSRange(location: 0, length: sentence.length)) else { return nil }
            let rest = sentence.substring(from: NSMaxRange(match.range))
            return Self.startsWithVerb(rest) ? rest : nil
        }
        var lists: [FoundList] = []
        var start = 0
        while start < ranges.count {
            guard let first = dropping(Self.firstStep, start) else { start += 1; continue }
            var items = [first]
            var index = start + 1
            while index < ranges.count {
                if let last = dropping(Self.lastStep, index) {
                    items.append(last)
                    index += 1
                    if items.count >= 3 {
                        let from = ranges[start].location
                        lists.append(FoundList(range: NSRange(location: from, length: NSMaxRange(ranges[index - 1]) - from),
                                               items: items.enumerated().map { Item(marker: .number($0 + 1), text: $1) }))
                    }
                    break
                }
                guard let step = dropping(Self.laterStep, index) else { break }
                items.append(step)
                index += 1
            }
            start = index
        }
        return lists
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

    /// Tidies items, moves what was said after the last one out of it, and punctuates the introduction.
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
        if last == "," || (last == "." && (matches(introduces, text) || matches(titleBeforeCount, text))) { return text.dropLast() + ":" }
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
            // Every item is one sentence, so the sentences after the last one are not part of it.
            let sentences = Self.sentences(in: items[items.count - 1].text)
            items[items.count - 1].text = sentences.first ?? ""
            after = sentences.dropFirst().joined(separator: " ")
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

    /// The few words around a cue that decide what it means. Reading only these keeps long dictations fast.
    private static func words(before location: Int, in ns: NSString) -> String {
        let start = max(0, location - 80)
        return ns.substring(with: NSRange(location: start, length: location - start)).trimmingCharacters(in: .whitespaces)
    }
    private static func words(after range: NSRange, in ns: NSString) -> String {
        ns.substring(with: NSRange(location: NSMaxRange(range), length: min(80, ns.length - NSMaxRange(range))))
    }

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
        return sentenceRanges(in: ns).map { ns.substring(with: $0).trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    private static func sentenceRanges(in ns: NSString) -> [NSRange] {
        var ranges: [NSRange] = []
        var start = 0
        while start < ns.length {
            let range = sentence(in: ns, from: start)
            if !ns.substring(with: range).allSatisfy(\.isWhitespace) { ranges.append(range) }
            start = NSMaxRange(range)
        }
        return ranges
    }

    /// The sentence that starts at `start`, with the space after it.
    private static func sentence(in ns: NSString, from start: Int) -> NSRange {
        var search = start
        while let match = sentenceEnd.firstMatch(in: ns as String, range: NSRange(location: search, length: ns.length - search)) {
            let end = NSMaxRange(match.range)
            let words = ns.substring(with: NSRange(location: start, length: end - start)).trimmingCharacters(in: .whitespaces)
            let continues = end == ns.length || !CharacterSet.uppercaseLetters.contains(UnicodeScalar(ns.character(at: end)) ?? " ")
            // "8 a.m. tomorrow" goes on. "Ends at 8 a.m. Bring water." does not.
            if !matches(abbreviation, words) || (words.lowercased().hasSuffix(".m.") && !continues) {
                return NSRange(location: start, length: end - start)
            }
            search = end
        }
        return NSRange(location: start, length: ns.length - start)
    }

    private static let clauseStarts: Set<String> = [
        "i", "i'm", "i'll", "i've", "i'd", "we", "we're", "we'll", "we've", "he", "she", "they", "you", "you're", "it", "it's", "there",
        "there's", "this", "that", "that's", "did", "does", "is", "are", "was", "were", "can", "could", "will", "would", "should", "have", "has",
        "what", "when", "where", "why", "how", "who", "because", "if", "he's", "she's", "they're",
    ]
    private static func startsWithClause(_ text: String) -> Bool {
        lowercasedWords(String(text.prefix(40))).first.map { clauseStarts.contains($0.replacingOccurrences(of: "’", with: "'")) } ?? false
    }

    // MARK: What a list item is

    /// "Call Sam" is an action, "Rosa will call" is a clause, and "red shirts" is neither.
    private enum Shape { case action, clause, noun }

    private static let modals: Set<String> = [
        "will", "won't", "would", "can", "can't", "could", "should", "must", "need", "needs", "may", "might",
    ]
    private static let auxiliaries = modals.union([
        "is", "are", "was", "were", "isn't", "aren't", "wasn't", "weren't", "has", "have", "had", "gets", "got", "wants", "want",
    ])
    /// Words that carry on the sentence before the comma: "call Sam, who knows, and then wait".
    private static let continuations: Set<String> = [
        "who", "whose", "whom", "which", "that", "that's", "this", "what", "when", "where", "why", "how", "because", "since", "if",
        "unless", "although", "though", "while", "but", "so", "or", "yet", "nor", "as", "then", "including", "especially", "such",
        "is", "are", "was", "were", "will", "would", "can", "could", "should", "have", "has", "had", "did", "does", "do",
    ]

    private static func shape(_ text: String) -> Shape {
        if startsWithVerb(text) { return .action }
        if startsWithClause(text) { return .clause }
        let words = lowercasedWords(text).map { $0.replacingOccurrences(of: "’", with: "'") }
        return words.dropFirst().prefix(5).contains { auxiliaries.contains($0) || $0.hasSuffix("'ll") } ? .clause : .noun
    }

    /// "Ann calls the vendor" beside "Sam will drive": a verb in the present, which alone could be a plural.
    private static func hasPresentVerb(_ text: String) -> Bool {
        text.split(separator: " ").dropFirst().prefix(3).contains { word in
            word.first?.isLowercase == true && word.hasSuffix("s") && !word.hasSuffix("ss")
                && [1, 2].contains { presentVerbs.contains(String(word.dropLast($0))) }
        }
    }

    private static let presentVerbs = verbs.union(["bring", "close", "cover", "drive", "handle", "lead", "need", "own", "rest", "run", "speak", "teach", "work"])

    private static func sharesModal(_ text: String) -> Bool {
        lowercasedWords(text).prefix(6).contains { modals.contains($0) || $0.replacingOccurrences(of: "’", with: "'").hasSuffix("'ll") }
    }

    /// Whether commas separate whole items. "Sam will call, text, and email Ann" and "bring a coat, a hat
    /// and gloves" are one item each, so they stay a sentence.
    private static func areWholeItems(_ parts: [String]) -> Bool {
        let first = parts.map { lowercasedWords($0).first ?? "" }
        // "Who is driving, what time do we leave" are items when every one of them asks something.
        let asks = first.allSatisfy { ["who", "what", "when", "where", "why", "how", "which", "is", "are", "do", "does", "did", "can", "will", "should"].contains($0) }
        if asks { return true }
        guard !zip(first, parts).contains(where: { continuations.contains($0) && !startsWithVerb($1) }) else { return false }
        let shapes = parts.map(shape)
        if shapes.contains(.clause) {
            guard zip(shapes, parts).allSatisfy({ $0 != .noun || hasPresentVerb($1) }) else { return false }
            return !shapes.contains(.action) || !zip(shapes, parts).contains { $0 == .clause && sharesModal($1) }
        }
        return shapes[0] != .action || !parts.dropFirst().allSatisfy(isNounPhrase)
    }

    /// Two items need more proof than three: "call and text Ann" is one step.
    private static func areTwoWholeItems(_ parts: [String]) -> Bool {
        let shapes = parts.map(shape)
        guard parts.count == 2, shapes[0] == shapes[1], shapes[0] != .noun, areWholeItems(parts) else { return false }
        return parts.allSatisfy { $0.split(separator: " ").count >= 2 }
            && !lowercasedWords(parts[1]).contains { ["it", "them", "him", "her"].contains($0) }
    }

    private static func isNounPhrase(_ text: String) -> Bool {
        guard let first = text.split(separator: " ").first, !startsWithVerb(text) else { return false }
        return first.count == text.count || startsWithDeterminer(text) || first.first?.isUppercase == true || first.first?.isNumber == true
            || SmartFormatting.numberWords.contains(first.lowercased())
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
        "was", "is", "were", "are", "went", "will", "has", "had", "of", "comes", "came", "due", "goes", "takes", "starts", "ends", "at", "on", "in", "per",
    ]
    private static func startsWithVerb(_ text: String) -> Bool {
        let words = lowercasedWords(String(text.prefix(80)))
        guard let first = words.first, verbs.contains(first) else { return false }
        return words.count == 1 || !(afterNoun.contains(words[1]) || words[1].hasSuffix("ed"))
    }
}
