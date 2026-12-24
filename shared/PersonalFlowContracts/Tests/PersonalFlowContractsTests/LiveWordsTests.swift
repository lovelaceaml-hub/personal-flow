import CoreText
@testable import PersonalFlowContracts
import SwiftUI
import Testing

@MainActor
struct LiveWordsTests {
    private let font = CTFontCreateUIFontForLanguage(.system, 15, nil)!
    private let width: CGFloat = 326

    private func spoken(_ count: Int) -> String {
        (1...count).map { "word\($0)" }.joined(separator: " ")
    }

    private func show(_ flow: LiveWordsFlow, _ text: String, rows: Int = 3) -> LiveWordsFlow.Shown {
        flow.update(text, rows: rows, width: width, font: font)
    }

    @Test func newestWordsStayInViewAsTheTextGrows() {
        let flow = LiveWordsFlow()
        var previousTop = 0
        for count in 1...600 {
            let shown = show(flow, spoken(count))
            #expect(shown.lines.count <= 3)
            #expect(shown.lines.last?.text.hasSuffix("word\(count)") == true)
            let top = shown.lines.first?.id ?? 0
            #expect(top == previousTop || top == previousTop + 1, "Lines leave one at a time")
            previousTop = top
        }
        #expect(previousTop > 20)
    }

    /// Letting go of old text must not move a line break.
    @Test func longRecordingBreaksLinesLikeAFreshLayout() {
        let flow = LiveWordsFlow()
        for count in stride(from: 1, through: 900, by: 7) {
            let text = spoken(count)
            let fresh = LiveWordsFlow.wrap(text, width: width, font: font).suffix(3)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            #expect(show(flow, text).lines.map(\.text) == fresh)
        }
    }

    @Test func wordsAlreadyShownKeepTheirLine() {
        let flow = LiveWordsFlow()
        var before = show(flow, spoken(200))
        for count in 201...260 {
            let after = show(flow, spoken(count))
            for line in after.lines {
                guard let old = before.lines.first(where: { $0.id == line.id }) else { continue }
                #expect(line.text.hasPrefix(old.text))
            }
            before = after
        }
    }

    @Test func correctionThatShortensTheTextDoesNotScrollBack() {
        let flow = LiveWordsFlow()
        var text = spoken(40), top = show(flow, text).lines[0].id
        var count = 40
        while show(flow, text).lines[0].id == top { count += 1; text = spoken(count) }
        top = show(flow, text).lines[0].id
        let corrected = show(flow, spoken(count - 1))
        #expect(corrected.lines[0].id == top)
        #expect(corrected.lines.last?.text.hasSuffix("word\(count - 1)") == true)
        #expect(show(flow, text).lines[0].id == top)
    }

    @Test func correctionFarBackStillEndsWithTheNewestWord() {
        let flow = LiveWordsFlow()
        _ = show(flow, spoken(400))
        let shown = show(flow, spoken(400).replacingOccurrences(of: "word5 ", with: "something longer here "))
        #expect(shown.lines.last?.text.hasSuffix("word400") == true)
    }

    @Test func correctionThatRemovesManyWordsFillsTheLinesAgain() {
        for left in stride(from: 1, through: 399, by: 3) {
            let flow = LiveWordsFlow()
            _ = show(flow, spoken(400))
            let shown = show(flow, spoken(left))
            #expect(shown.lines.last?.text.hasSuffix("word\(left)") == true)
            #expect(left < 40 || shown.lines.count >= 2)
        }
    }

    @Test func newRecordingStartsAtTheTop() {
        let flow = LiveWordsFlow()
        _ = show(flow, spoken(300))
        #expect(show(flow, "") == .init())
        #expect(show(flow, "Hello there") == .init(lines: [.init(id: 0, text: "Hello there")], hidesEarlier: false))
    }

    @Test func foldingToAnotherWidthKeepsTheNewestWords() {
        let flow = LiveWordsFlow()
        _ = show(flow, spoken(300))
        let shown = flow.update(spoken(300), rows: 2, width: 240, font: font)
        #expect(shown.lines.count == 2)
        #expect(shown.lines.last?.text.hasSuffix("word300") == true)
    }

    @Test func oneRowAndAWordWiderThanTheRow() {
        let flow = LiveWordsFlow()
        for count in 1...80 {
            #expect(show(flow, spoken(count), rows: 1).lines.last?.text.hasSuffix("word\(count)") == true)
        }
        let long = String(repeating: "abcdefghij", count: 30) + "END"
        #expect(show(LiveWordsFlow(), long).lines.last?.text.hasSuffix("END") == true)
        #expect(show(LiveWordsFlow(), "First line\nsecond 👩‍👩‍👧 line").lines.last?.text.hasSuffix("line") == true)
    }

    #if os(macOS)
    @Test func heightIsTheSameForAnyAmountOfText() {
        let heights = ["", spoken(3), spoken(30), spoken(900)].map { text in
            NSHostingView(rootView: LiveWords(text, font: font, maxLines: 3).frame(width: width).fixedSize()).fittingSize.height
        }
        #expect(Set(heights).count == 1)
    }
    #endif
}
