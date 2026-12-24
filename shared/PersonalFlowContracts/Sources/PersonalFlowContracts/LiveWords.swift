import CoreText
import SwiftUI

/// The words being spoken right now. Its height never changes: lines fill from the top, then the
/// oldest line leaves as a new one starts, so the newest words are always in view. Display only.
///
/// SwiftUI's `truncationMode(.head)` cannot do this. Over several lines it keeps the oldest lines
/// and shortens only the last one.
public struct LiveWords: View {
    private let text: String
    private let font: CTFont
    private let maxLines: Int
    @State private var flow = LiveWordsFlow()

    /// Shows up to `maxLines`, or as many whole lines as the space offered holds, and at least one.
    public init(_ text: String, font: CTFont, maxLines: Int) {
        self.text = text
        self.font = font
        self.maxLines = maxLines
    }

    public var body: some View {
        let lineHeight = Self.lineHeight(font)
        let size = WholeLines(lineHeight: lineHeight, maxLines: maxLines)
        size { GeometryReader { space in
            let rows = size.count(in: space.size.height)
            let shown = flow.update(text, rows: rows, width: space.size.width, font: font)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(shown.lines) { line in
                    Text(line.text)
                        .font(Font(font))
                        .lineLimit(1)
                        .fixedSize()
                        .frame(height: lineHeight)
                        // Says that earlier words were let go, without a mark that shifts the line.
                        .opacity(shown.hidesEarlier && rows > 1 && line.id == shown.lines.first?.id ? 0.5 : 1)
                }
            }
            .transaction { $0.animation = nil }
        } }
        .accessibilityElement(children: .combine)
    }

    static func lineHeight(_ font: CTFont) -> CGFloat {
        (CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font)).rounded(.up)
    }
}

/// As tall as the whole lines that fit, whatever the text.
private struct WholeLines: Layout {
    let lineHeight: CGFloat
    let maxLines: Int

    func count(in height: CGFloat?) -> Int {
        guard let height, height < lineHeight * CGFloat(maxLines) else { return maxLines }
        return max(1, Int((height + 0.5) / lineHeight))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        CGSize(width: proposal.width ?? 0, height: lineHeight * CGFloat(count(in: proposal.height)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Decides which lines of a growing text are in view.
@MainActor
final class LiveWordsFlow {
    struct Line: Identifiable, Equatable {
        /// Counted from the start of the recording.
        let id: Int
        let text: String
    }

    struct Shown: Equatable {
        var lines: [Line] = []
        var hidesEarlier = false
    }

    /// Text far enough back to be left out of layout. It always ends where a line ends, and lines
    /// break the same way from there, so a long recording costs no more to draw than a short one.
    private var settled = ""
    private var settledLines = 0
    private var top = 0
    private var width: CGFloat = 0
    private var font: CTFont?

    func update(_ text: String, rows: Int, width: CGFloat, font: CTFont) -> Shown {
        guard width > 0, rows > 0 else { return Shown() }
        if width != self.width || self.font.map({ !CFEqual($0, font) }) ?? true {
            restart()
            top = 0
            self.width = width
            self.font = font
        } else if !text.utf8.starts(with: settled.utf8) {
            restart()
        }
        var lines = remaining(text)
        if settledLines > 0 && lines.count < rows {
            // A correction took back more than the lines kept in reserve.
            restart()
            lines = remaining(text)
        }
        let total = settledLines + lines.count
        // A correction can take back the word that started a line. Staying put until the next word
        // is steadier than scrolling back and forth.
        let newest = max(0, total - rows)
        if top < newest || top > newest + 1 || top >= total { top = newest }

        let shown = lines.enumerated().dropFirst(top - settledLines).map { index, line in
            Line(id: settledLines + index, text: line.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let spare = lines.count - rows - 6
        if spare > 6 {
            settled += lines.prefix(spare).joined()
            settledLines += spare
            lines.removeFirst(spare)
        }
        return Shown(lines: shown, hidesEarlier: top > 0)
    }

    private func remaining(_ text: String) -> [String] {
        guard let font else { return [] }
        return Self.wrap(String(decoding: text.utf8.dropFirst(settled.utf8.count), as: UTF8.self), width: width, font: font)
    }

    private func restart() {
        settled = ""
        settledLines = 0
    }

    /// The text cut into lines. Joined, they are the text again.
    static func wrap(_ text: String, width: CGFloat, font: CTFont) -> [String] {
        let whole = text as NSString
        let typesetter = CTTypesetterCreateWithAttributedString(
            NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        )
        var lines = [String]()
        var start = 0
        while start < whole.length {
            let length = max(1, CTTypesetterSuggestLineBreak(typesetter, start, Double(width)))
            lines.append(whole.substring(with: NSRange(location: start, length: min(length, whole.length - start))))
            start += length
        }
        return lines
    }
}
