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
        // A nested item lines up under the text of the item above it.
        var parentWidth = 2
        return items.map { item in
            let marker = switch item.marker {
            case .bullet: "- "
            case .checkbox(let done): done ? "- [x] " : "- [ ] "
            case .number(let number): "\(number). "
            }
            if item.level == 0 { if case .number = item.marker { parentWidth = marker.count } else { parentWidth = 2 } }
            return String(repeating: " ", count: item.level * parentWidth) + marker + item.text
        }
    }

    // MARK: - Reading a finished text

    private static let listLine = try! NSRegularExpression(
        pattern: #"^([ \t]*)(?:(?:[-•*][ \t]+)?\[([ xX])\][ \t]+|([-•*])[ \t]+|(\d{1,3})[.)][ \t]+)(.*)$"#)

    static func item(fromLine line: String) -> Item? {
        let ns = line as NSString
        guard let match = listLine.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        func group(_ index: Int) -> String? {
            match.range(at: index).location == NSNotFound ? nil : ns.substring(with: match.range(at: index))
        }
        let marker: Marker = if let done = group(2) { .checkbox(done: done != " ") }
            else if let number = group(4).flatMap(Int.init) { .number(number) } else { .bullet }
        return Item(marker: marker, level: (group(1) ?? "").isEmpty ? 0 : 1, text: group(5) ?? "")
    }

    init(blocks: [Block] = []) { self.blocks = blocks }

    init(layout text: String) {
        var isSeparate = false
        for line in text.components(separatedBy: .newlines) {
            if line.allSatisfy(\.isWhitespace) { isSeparate = !blocks.isEmpty; continue }
            if let item = Self.item(fromLine: line) {
                if case .list(var items)? = blocks.last?.content, !isSeparate {
                    items.append(item)
                    blocks[blocks.count - 1].content = .list(items)
                } else {
                    blocks.append(Block(content: .list([item]), isSeparate: isSeparate))
                }
            } else {
                blocks.append(Block(content: .text(line), isSeparate: isSeparate))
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

    /// True when `other` keeps every list, item and paragraph of this text. It may add paragraph
    /// breaks to prose, but a list item may not be merged, split, dropped, renumbered or re-nested.
    func isKept(in other: FormattedDocument) -> Bool {
        func markers(_ document: FormattedDocument) -> [[String]] {
            document.blocks.compactMap { block in
                guard case .list(let items) = block.content else { return nil }
                return items.map { "\($0.level) \($0.marker)" }
            }
        }
        guard markers(self) == markers(other) else { return false }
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
