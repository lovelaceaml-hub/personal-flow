import Foundation

/// The words with which a speaker takes back what they just said: "no wait", "make that", "scratch that". The recognizer
/// writes them with any capitals and marks ("No. Wait.", "no... wait"), so everything that has to know them asks here.
enum SpokenCorrection {
    /// For regular expressions that ignore case.
    static let pattern: String = {
        // A pause inside the phrase. After a full stop the words may also be two sentences of their own.
        let pause = #"(?:\s*(?:,|…|\.{2,}|[-–—]+)\s*|\s+)"#, stop = #"\s*[.!;:]\s+"#
        let ends = #"(?=\s*(?:[.,;:!?…–—-]|$))"#, goesOn = #"(?=\W+\w)"#
        return #"(?:"# + [
            // "There is no wait" and "No. Wait for Ann." take nothing back.
            #"(?<!\bthere['’]s )(?<!\bthere is )(?<!\bthere was )\bno"# + pause + #"wait\b(?!\s+(?:until|till|here|times?|lists?)\b)"#,
            // "She said no. Wait, what?" answers.
            #"(?<![\p{L}\p{N}] )\bno"# + stop + #"wait\b"# + ends,
            // "Wait. No dogs here." and "We can wait no longer."
            #"(?:^|(?<=[\n.,;:!?…–—-])|(?<=[\n.,;:!?…–—-] )|(?<=\b(?:oh|uh|um) ))wait(?:"# + pause + "|" + stop + #")no\b"# + ends + goesOn,
            #"\bwait\s+no\b(?!\s+(?:longer|more|matter|one|need|problem)\b)"# + goesOn,
            // "Is it ready? Actually, no." is an answer.
            #"(?<!\? )\bactually"# + pause + #"no\b"# + ends + goesOn,
            #"\b(?:make|scratch|strike)\s+that\b"#,
            // "The last 30 days, no, sorry, the last 90", but not "No, sorry, I can't."
            #"(?<=[\p{L}\p{N}][,…–—-] )no[,.…]*\s+(?:sorry|actually)\b"# + goesOn,
            #"\bnever\s?mind\b"#,
        ].joined(separator: "|") + ")"
    }()

    private static let phrase = try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    private static let sentenceEnd = try! NSRegularExpression(pattern: #"[.!?…]+\s+(?=["“(]?[\p{Lu}\d])|\n+"#)

    static func isIn(_ text: String) -> Bool {
        phrase.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }

    /// What may have been taken back: each phrase and up to two sentences before it, as offsets in an `NSString`. One
    /// correction says nothing about the rest of a long dictation.
    static func reach(in text: String) -> IndexSet {
        let ns = text as NSString, whole = NSRange(location: 0, length: ns.length)
        let ends = sentenceEnd.matches(in: text, range: whole).map { NSMaxRange($0.range) }
        var reach = IndexSet()
        for cue in phrase.matches(in: text, range: whole) {
            // The end right before the phrase closes the sentence that it takes back.
            let starts = ends.filter { $0 < cue.range.location }.suffix(2)
            reach.insert(integersIn: (starts.count == 2 ? starts.first! : 0)..<NSMaxRange(cue.range))
        }
        return reach
    }
}
