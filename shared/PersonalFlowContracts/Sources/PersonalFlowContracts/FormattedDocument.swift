import Foundation

/// Where formatted text is going. The words are the same everywhere. Only the layout differs.
enum FormattingDestination: Sendable, Equatable {
    /// Line breaks, "- ", "1. " and "- [ ] ", which read well in any text field.
    case plain
    /// The same, with "## " headings, for editors that render Markdown.
    case markdown
    /// A search box or another field that cannot hold a line break.
    case singleLine

    init(_ context: FieldContext?) {
        let markdownEditors: Set<String> = [
            "md.obsidian", "net.shinyfrog.bear", "notion.id", "abnerworks.Typora", "pro.writer.mac",
        ]
        guard let context else { self = .plain; return }
        self = context.isSingleLine ? .singleLine : markdownEditors.contains(context.bundleID) ? .markdown : .plain
    }
}

/// Paragraphs, headings and lists. Spoken cues are read into this one model and written out from it,
/// and a finished text can be read back to check that cleanup kept its layout.
struct FormattedDocument: Equatable {
    enum Marker: Equatable {
        case bullet, checkbox(done: Bool), number(Int)
    }

    struct Item: Equatable {
        var marker: Marker
        var level = 0
        var text: String
    }

    enum Content: Equatable {
        case text(String)
        case heading(String)
        case list([Item])
    }

    struct Block: Equatable {
        var content: Content
        /// A blank line comes before this block.
        var isSeparate = false
    }

    var blocks: [Block] = []

    var hasList: Bool { blocks.contains { if case .list = $0.content { true } else { false } } }
    var hasLayout: Bool {
        blocks.count > 1 || blocks.contains { if case .text(let text) = $0.content { text.contains("\n") } else { true } }
    }

    // MARK: - Writing

    func text(for destination: FormattingDestination = .plain) -> String {
        guard destination != .singleLine else { return singleLine }
        var out = ""
        for block in blocks {
            if !out.isEmpty { out += block.isSeparate ? "\n\n" : "\n" }
            switch block.content {
            case .text(let text): out += text
            case .heading(let title): out += (destination == .markdown ? "## " : "") + title
            case .list(let items): out += Self.lines(items).joined(separator: "\n")
            }
        }
        return out
    }

    private var singleLine: String {
        blocks.map { block in
            switch block.content {
            case .text(let text): text.split(whereSeparator: \.isNewline).joined(separator: " ")
            case .heading(let title): title + ":"
            case .list(let items):
                items.map { item in
                    if case .number(let number) = item.marker { "\(number). \(item.text)" } else { item.text }
                }.joined(separator: "; ")
            }
        }.joined(separator: " ")
    }

    private static func lines(_ items: [Item]) -> [String] {
        // A nested item lines up under the text of the item it belongs to.
        var widths: [Int] = []
        return items.map { item in
            let marker = switch item.marker {
            case .bullet: "- "
            case .checkbox(let done): done ? "- [x] " : "- [ ] "
            case .number(let number): "\(number). "
            }
            widths = Array(widths.prefix(item.level))
            while widths.count < item.level { widths.append(2) }
            let indent = widths.reduce(0, +)
            if case .number = item.marker { widths.append(marker.count) } else { widths.append(2) }
            return String(repeating: " ", count: indent) + marker + item.text
        }
    }

    // MARK: - Reading a finished text

    private static let listLine = try! NSRegularExpression(
        pattern: #"^([ \t]*)(?:(?:[-•*][ \t]+)?\[([ xX])\][ \t]+|([-•*])[ \t]+|(\d{1,3})[.)][ \t]+)(.*)$"#)

    /// A list item and how far it is indented. The items around it decide its level.
    private static func item(fromLine line: String) -> (item: Item, indent: Int)? {
        let ns = line as NSString
        guard let match = listLine.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        func group(_ index: Int) -> String? {
            match.range(at: index).location == NSNotFound ? nil : ns.substring(with: match.range(at: index))
        }
        let marker: Marker = if let done = group(2) { .checkbox(done: done != " ") }
            else if let number = group(4).flatMap(Int.init) { .number(number) } else { .bullet }
        let indent = (group(1) ?? "").reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        return (Item(marker: marker, text: group(5) ?? ""), indent)
    }

    init(blocks: [Block] = []) { self.blocks = blocks }

    init(layout text: String) {
        var isSeparate = false
        var parents: [Int] = [] // Indents of the items the next one could belong to.
        for line in text.components(separatedBy: .newlines) {
            if line.allSatisfy(\.isWhitespace) { isSeparate = !blocks.isEmpty; continue }
            if let (parsed, indent) = Self.item(fromLine: line) {
                var item = parsed
                while let last = parents.last, last >= indent { parents.removeLast() }
                item.level = parents.count
                parents.append(indent)
                if case .list(var items)? = blocks.last?.content, !isSeparate {
                    items.append(item)
                    blocks[blocks.count - 1].content = .list(items)
                } else {
                    blocks.append(Block(content: .list([item]), isSeparate: isSeparate))
                }
            } else {
                blocks.append(Block(content: .text(line), isSeparate: isSeparate))
                // An indented line carries on the item above it, so the list goes on after it.
                if line.first?.isWhitespace != true { parents = [] }
            }
            isSeparate = false
        }
    }

    // MARK: - Comparing layout

    /// The words alone, one line per paragraph or item. Item numbers are layout and are left out.
    var words: String {
        blocks.map { block in
            switch block.content {
            case .text(let text), .heading(let text): text
            case .list(let items): items.map(\.text).joined(separator: "\n")
            }
        }.joined(separator: "\n")
    }

    var itemTexts: [String] {
        blocks.flatMap { block in if case .list(let items) = block.content { items.map(\.text) } else { [String]() } }
    }

    /// True when a word left one item, or the sentences around the list, and turned up in another.
    /// That is how swapped steps look. Articles and "and" come and go in ordinary cleanup.
    func hasMovedWords(in other: FormattedDocument) -> Bool {
        func parts(_ document: FormattedDocument) -> [[String: Int]] {
            let prose = document.blocks.compactMap { block in
                switch block.content {
                case .text(let text), .heading(let text): text
                case .list: nil
                }
            }.joined(separator: " ")
            return (document.itemTexts + [prose]).map { text in
                let words = text.lowercased().replacingOccurrences(of: "’", with: "'")
                    .split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
                return Dictionary(words.filter { !["a", "an", "the", "and"].contains($0) }.map { ($0, 1) }, uniquingKeysWith: +)
            }
        }
        var gained: Set<String> = [], lost: Set<String> = []
        for (said, kept) in zip(parts(self), parts(other)) {
            gained.formUnion(kept.filter { $0.value > said[$0.key, default: 0] }.keys)
            lost.formUnion(said.filter { $0.value > kept[$0.key, default: 0] }.keys)
        }
        return !gained.isDisjoint(with: lost)
    }

    /// True when `other` keeps every list, item and paragraph of this text. It may add paragraph
    /// breaks, but may not remove one, and a list item may not be merged, split, dropped, renumbered or re-nested.
    func isKept(in other: FormattedDocument) -> Bool {
        func markers(_ document: FormattedDocument) -> [[String]] {
            document.blocks.compactMap { block in
                guard case .list(let items) = block.content else { return nil }
                return items.map { "\($0.level) \($0.marker)" }
            }
        }
        /// Whether a blank line comes before each list.
        func breaks(_ document: FormattedDocument) -> [Bool] {
            document.blocks.compactMap { if case .list = $0.content { $0.isSeparate } else { nil } }
        }
        guard markers(self) == markers(other), zip(breaks(self), breaks(other)).allSatisfy({ !$0 || $1 }) else { return false }
        // Prose between two lists must stay between them.
        func prose(_ document: FormattedDocument) -> [(lines: Int, separate: Int)] {
            var runs = [(lines: 0, separate: 0)]
            for block in document.blocks {
                if case .list = block.content { runs.append((0, 0)); continue }
                runs[runs.count - 1].lines += 1
                if block.isSeparate { runs[runs.count - 1].separate += 1 }
            }
            return runs
        }
        return zip(prose(self), prose(other)).allSatisfy {
            ($0.lines == 0) == ($1.lines == 0) && $1.lines >= $0.lines && $1.separate >= $0.separate
        }
    }
}
