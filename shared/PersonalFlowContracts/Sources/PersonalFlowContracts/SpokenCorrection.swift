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
            #"\bnever\s?mind\b"#,
        ].joined(separator: "|") + ")"
    }()

    private static let phrase = try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    private static let sentenceEnd = try! NSRegularExpression(pattern: #"[.!?…]+\s+(?=["“(]?[\p{Lu}\d])|\n+"#)

    static func isIn(_ text: String) -> Bool {
        phrase.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }

    // MARK: - Words that often correct

    /// Every phrase that may correct something, for all checks and for the choice to skip cleanup. Most are ordinary words too,
    /// so on their own they prove nothing: "I am sorry we lost 12 seats", "It actually costs 30".
    static let phrases = "no,? (?:wait|it|that|make|sorry|not)|wait|sorry|i mean|i meant|make (?:that|it)|scratch that|rather|actually|hang on|hold on|correction"
    static let anywhere = #"\b(?:"# + phrases + #"|no|never\s?mind|let's say)\b"#

    /// Those phrases after a pause, where they stand between a first try and a second one. "Sorry", "I meant" and "or rather" are
    /// also said without a pause: "tell Ruben sorry tell Ines".
    static let likely = #"(?:(?<=[\p{L}\p{N}%'’][,.;…–—-]{1,3}\s{1,2})|(?<=[\p{L}\p{N}%'’]\s[–—-]\s))(?:(?:oh|um|uh)[,.]?\s+)?(?:"#
        + #"(?:no[,.…]*\s+)?(?:sorry|i meant?|actually|(?:or\s+)?rather|wait|hang on|hold on|correction|let['’]s (?:say|make it))\b|no\b(?=[,.…–—-]*\s+[\p{L}\p{N}$]))"#
        + #"|(?<=\w\s)(?<!\b(?:i'm|i’m|am|we're|we’re|are|is|was|be|so|very|really|say|said|feel|and|but)\s)(?:sorry|i meant|or rather)\b(?=[,.…–—-]*\s+[\p{L}\p{N}$])"#
        + #"|(?<=[\p{N}%]\s)no\b(?=\s+[\p{N}$])"#
    private static let likelyPhrase = try! NSRegularExpression(pattern: likely, options: .caseInsensitive)

    // MARK: - What was taken back

    /// A stretch of the spoken text that may have been taken back, up to the end of the phrase that did it.
    struct Reach {
        let range: NSRange, cue: NSRange
        /// "No wait" says so itself. "Sorry" only does when something before it is gone.
        let isSure: Bool
    }

    /// One correction says nothing about the rest of a long dictation: a sure phrase takes back at most the two sentences before
    /// it, and any other one the sentence it stands in or, at the start of a sentence, the one before.
    static func reaches(in text: String) -> [Reach] {
        let ns = text as NSString, whole = NSRange(location: 0, length: ns.length)
        let ends = sentenceEnd.matches(in: text, range: whole).map { NSMaxRange($0.range) }
        func found(_ regex: NSRegularExpression, isSure: Bool) -> [Reach] {
            regex.matches(in: text, range: whole).map { match in
                // The end right before the phrase closes the sentence that it takes back.
                // "Friday, actually no, Saturday" says nothing about the sentence before.
                let first = ns.substring(with: match.range).prefix(1).lowercased(), most = isSure && !["a", "w"].contains(first) ? 2 : 1
                let sigh = most == 2 ? "" : ns.substring(with: NSRange(location: max(0, match.range.location - 3), length: min(3, match.range.location))).lowercased()
                let place = match.range.location - (["oh ", "uh ", "um "].contains(sigh) ? 3 : 0)
                let starts = ends.filter { $0 < place }.suffix(most)
                let start = starts.count == most ? starts.first! : 0
                return Reach(range: NSRange(location: start, length: NSMaxRange(match.range) - start), cue: match.range, isSure: isSure)
            }
        }
        let sure = found(phrase, isSure: true)
        return sure + found(likelyPhrase, isSure: false).filter { one in !sure.contains { NSIntersectionRange($0.cue, one.cue).length > 0 } }
    }

    /// What the cleanup `candidate` may leave out. A phrase that is still in it corrected nothing: "Can you make that call today?"
    static func takenBack(in text: String, by candidate: String) -> [Reach] {
        let ns = text as NSString, said = words(text), written = words(candidate), left = Set(written)
        func count(_ phrase: [String], in words: [String]) -> Int {
            guard !phrase.isEmpty, words.count >= phrase.count else { return 0 }
            return (0...(words.count - phrase.count)).count { Array(words[$0..<($0 + phrase.count)]) == phrase }
        }
        // Once for each phrase and number, however long the dictation is.
        var isGone: [[String]: Bool] = [:]
        func isFewer(_ phrase: [String]) -> Bool {
            if let known = isGone[phrase] { return known }
            let fewer = count(phrase, in: written) < count(phrase, in: said)
            isGone[phrase] = fewer
            return fewer
        }
        return reaches(in: text).filter { reach in
            guard isFewer(words(ns.substring(with: reach.cue))) else { return false }
            guard !reach.isSure else { return true }
            // "Do not call the hall. Actually, I will be late." takes nothing back, and all of its first sentence is still there.
            let tried = words(ns.substring(with: NSRange(location: reach.range.location, length: reach.cue.location - reach.range.location)))
            // "12 chairs, no tables" and "Alright, no class" correct nothing. "Friday, no Saturday" and "900, no 950" do.
            let next = ns.substring(from: NSMaxRange(reach.cue)).prefix(60)
            if words(ns.substring(with: reach.cue)) == ["no"], next.range(of: #"^\s+[\p{L}\p{N}$]"#, options: .regularExpression) != nil {
                guard let old = tried.last, let new = words(String(next)).first else { return false }
                return !left.contains(old) && (isDay(old) && isDay(new) || isNumber(old) && isNumber(new))
            }
            let before = tried.filter(saysSomething), after = words(ns.substring(with: NSRange(location: NSMaxRange(reach.cue), length: min(300, ns.length - NSMaxRange(reach.cue)))))
            return before.contains { !left.contains($0) } || Set(before).intersection(after).count >= 2
                // "The last 30 days, no, sorry, the last 90"
                || tried.contains { isNumber($0) && isFewer([$0]) } && after.contains(where: isNumber)
                // "For May 3, I mean June 3"
                || tried.contains { isDay($0) && !left.contains($0) } && after.contains(where: isDay)
        }
    }

    /// Which of the words that `regex` finds ("not", "maybe") a correction excuses. The phrase that corrects brings its own "no". Any other
    /// one may go only with what it belongs to: "I'm not going, sorry, I'm staying", or when that is said again: "do not call the hall,
    /// I mean, call the hall". In "Dana is not coming on Friday, sorry, Saturday" only the day was taken back.
    static func excused(_ regex: NSRegularExpression, in text: String, by candidate: String, withPhrase: Bool = true) -> [String] {
        let ns = text as NSString, left = Set(words(candidate)), corrections = takenBack(in: text, by: candidate)
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).filter { match in
            corrections.contains { reach in
                if NSIntersectionRange(match.range, reach.cue).length > 0 { return withPhrase }
                // "And delete the paragraph, actually no, not delete, just move it"
                let gap = match.range.location - NSMaxRange(reach.cue)
                if (0...3).contains(gap), !ns.substring(with: NSRange(location: NSMaxRange(reach.cue), length: gap)).contains(where: \.isLetter),
                   let denied = words(ns.substring(with: NSRange(location: NSMaxRange(match.range), length: min(60, ns.length - NSMaxRange(match.range))))).first, saysSomething(denied) {
                    // "Call the hall, sorry, don't call the hall" ends on "don't".
                    return !left.contains(denied) && words(ns.substring(with: reach.range)).contains(denied)
                }
                guard NSLocationInRange(match.range.location, reach.range) else { return false }
                let from = NSMaxRange(match.range), rest = ns.substring(with: NSRange(location: NSMaxRange(reach.cue), length: min(300, ns.length - NSMaxRange(reach.cue))))
                    .replacingOccurrences(of: #"(?i)^\W*(?:(?:um+|uh+|er|well|like|you know)\b\W*)*"#, with: "", options: .regularExpression)
                let after = words(String(rest.prefix { !".!?\n".contains($0) })), again = words(String(rest.prefix { !",;.!?\n".contains($0) })).prefix(5)
                let tried = words(ns.substring(with: NSRange(location: reach.range.location, length: reach.cue.location - reach.range.location)))
                // In "sorry, I'm staying" the sentence starts again. In "sorry, Ruben and his team" one part of it is replaced.
                let startsAgain = after.count >= 2 && after.first.map { subjects.contains($0) || saysSomething($0) && tried.contains($0) } == true
                guard let next = words(ns.substring(with: NSRange(location: from, length: max(0, reach.cue.location - from)))).first(where: { !linking.contains($0) })
                else { return reach.isSure }
                // Said again by the same person: "we can't meet Tuesday, sorry, we can meet Wednesday". "Sorry, can you come?" is something else.
                func bare(_ word: String) -> Substring { word.prefix { $0 != "'" } }
                let subject = words(ns.substring(with: NSRange(location: reach.range.location, length: match.range.location - reach.range.location)))
                if again.contains(next), let first = again.first, first == next || reach.isSure || first == ns.substring(with: match.range).lowercased() || subject.contains(where: { bare($0) == bare(first) }) { return true }
                if left.contains(next) { return false }
                let isReplaced = isDay(next) && after.contains(where: isDay) || isNumber(next) && after.contains(where: isNumber)
                // "I can't come, sorry, I have to work" takes nothing back. "It's not Tuesday, sorry, it's Wednesday" does.
                return reach.isSure ? startsAgain || !isReplaced : startsAgain && isReplaced
            }
        }.map { ns.substring(with: $0.range) }
    }

    private static let subjects: Set = ["i", "i'm", "i'll", "i've", "i'd", "we", "we'd", "we're", "we'll", "we've", "you", "you're", "he", "he's", "she", "she's", "it", "it's", "they", "they're", "that's", "there's", "let's"]
    private static let linking: Set = ["to", "the", "a", "an", "be", "been", "have", "at", "on", "in", "for", "of", "by", "that", "it", "um", "uh", "like", "really", "even", "i", "we", "you", "they", "he", "she", "is", "are"]
    private static func isDay(_ word: String) -> Bool { word == "may" || StyleGuard.isDay(word) }

    private static func words(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "’", with: "'").split { !($0.isLetter || $0.isNumber || $0 == "'") }.map(String.init)
    }

    private static func isNumber(_ word: String) -> Bool { word.contains(where: \.isNumber) || SpokenNumbers.isPart(word) }


    static func saysSomething(_ word: String) -> Bool {
        word.count >= 3 && !SpokenNumbers.isPart(word) && !word.contains(where: \.isNumber) && !small.contains(word) && !word.hasSuffix("n't")
    }

    private static let small: Set = [
        "the", "and", "but", "for", "with", "that", "this", "then", "than", "them", "they", "you", "your", "our", "his", "her", "its", "she", "him", "are", "was",
        "were", "has", "had", "have", "not", "never", "yet", "still", "just", "very", "really", "also", "too", "well", "okay", "like", "know", "mean", "basically",
        "sort", "kind", "umm", "uhh", "erm", "hmm", "actually", "maybe", "perhaps", "probably", "might", "may", "will", "would", "could", "should", "can", "cannot", "there", "it's", "i'm",
    ]
}
