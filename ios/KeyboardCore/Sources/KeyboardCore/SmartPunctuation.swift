import Foundation
import PersonalFlowContracts

/// Bounded, local punctuation rules. Callers validate the live caret and respect
/// the host's capitalization and correction settings before applying an edit.
enum SmartPunctuation {
    struct Edit: Equatable {
        let deleteBackward: Int
        let insert: String
    }

    private static let abbreviations: Set<String> = [
        "mr", "mrs", "ms", "dr", "prof", "sr", "jr", "st", "vs", "etc",
        "e.g", "i.e", "a.m", "p.m", "u.s", "u.k", "fig"
    ]

    static func capitalizes(before: String?) -> Bool {
        guard let before, !before.isEmpty else { return true }
        let line = String(before.suffix(160))
        let trimmed = line.reversed().drop(while: { $0 == " " || $0 == "\u{00A0}" })
        guard let last = trimmed.first else { return true }
        if last.isNewline {
            return true
        }
        if line.last?.isWhitespace != true {
            // An opening quote or bracket takes the case of the text before it.
            guard "\"“'‘(".contains(last) else { return false }
            let outside = String(line.dropLast())
            guard outside.last?.isWhitespace != false else { return false }
            return capitalizes(before: outside)
        }
        let unclosed = trimmed.drop(while: { "\"'”’)]}".contains($0) })
        guard let mark = unclosed.first, ".!?".contains(mark) else {
            let currentLine = String(line.reversed().prefix(while: { !$0.isNewline }).reversed())
            return SmartFormatting.emptyListMarker(currentLine)
        }
        if mark != "." { return true }
        let preceding = unclosed.dropFirst()
        let token = String(preceding.prefix(while: { $0.isLetter || $0 == "." }).reversed())
        let current = String(line.reversed().prefix(while: { !$0.isNewline }).reversed())
        let followsWord = current.split(whereSeparator: \.isWhitespace).count > 1
        // An initial is not a sentence, but "So am I." is.
        if token.count == 1 { return token == "I" && followsWord }
        if abbreviations.contains(token.lowercased()) || token.contains(".") { return false }
        if token.isEmpty, preceding.first?.isNumber == true {
            // "See you at 7." ends a sentence. "v3." and a list marker do not.
            let number = preceding.prefix(while: { !$0.isWhitespace })
            if followsWord, number.allSatisfy({ $0.isNumber || ".,:$".contains($0) }) { return true }
            return SmartFormatting.emptyListMarker(current)
        }
        let previous = preceding.first
        if previous == "." { return false }
        return true
    }

    /// Return nil to use the literal insertion. Only a single adjacent space
    /// or a single punctuation mark may be replaced.
    static func edit(before: String, after: String, inserting: String, capitalize: Bool = false) -> Edit? {
        guard inserting.count == 1, let key = inserting.first else { return nil }
        let tail = String(before.suffix(128))
        guard let last = tail.last else { return nil }
        let line = String(tail.reversed().prefix(while: { !$0.isNewline }).reversed())
        // Avoid modifying paths, addresses, code and markup.
        guard !LiteralContext.protects(before: tail, after: after) else { return nil }
        if let c = after.first, c.isNumber { return nil }
        // Numeric tokens and dotted identifiers are common in amounts, dates,
        // versions and abbreviations. Never insert spaces into those tokens.
        let active = line.reversed().prefix(while: { !$0.isWhitespace })
        guard !active.contains(where: { $0.isNumber }) else { return nil }
        // A colon or semicolon after a space usually starts an emoticon, and a
        // period starts a name such as .env or a number such as .5.
        if ",!?".contains(key), last == " " {
            let prior = tail.dropLast()
            guard let previous = prior.last, previous.isLetter,
                  let token = prior.split(whereSeparator: \.isWhitespace).last,
                  token.allSatisfy(\.isLetter), token.count > 1 else { return nil }
            return Edit(deleteBackward: 1, insert: inserting)
        }
        if key.isLetter, ",!?".contains(last), after.isEmpty || after.first?.isWhitespace == true {
            let preceding = tail.dropLast()
            guard preceding.last?.isLetter == true else { return nil }
            let token = preceding.reversed().prefix(while: { !$0.isWhitespace }).reversed()
            guard token.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "’" }),
                  token.count > 1 else { return nil }
            let letter = capitalize && "!?".contains(last) ? inserting.uppercased() : inserting
            return Edit(deleteBackward: 0, insert: " " + letter)
        }
        if key.isLetter, last == ".",
           after.isEmpty || after.first?.isWhitespace == true {
            let preceding = tail.dropLast()
            guard preceding.last?.isLetter == true,
                  let word = preceding.split(whereSeparator: \.isWhitespace).last,
                  word.count >= 3, word.allSatisfy(\.isLetter),
                  !abbreviations.contains(word.lowercased()) else { return nil }
            // A lowercase letter after a dot is usually a domain or a filename,
            // wherever it is in the message. Require a word that ends a sentence.
            if !key.isUppercase && !(capitalize && ["hello", "thanks", "okay", "yes", "great", "done", "sure"].contains(word.lowercased())) {
                return nil
            }
            if ["www", "example", "mail", "github", "google", "docs", "index"].contains(word.lowercased()) {
                return nil
            }
            return Edit(deleteBackward: 0, insert: " " + (capitalize ? inserting.uppercased() : inserting))
        }
        return nil
    }
}
