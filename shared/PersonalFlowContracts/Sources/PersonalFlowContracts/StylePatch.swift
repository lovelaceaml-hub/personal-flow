import Foundation
import NaturalLanguage

/// A rewrite in which the sentences that could not be vouched for are what was spoken, word for word.
///
/// One unclear sentence would otherwise throw away a whole long dictation. This is done only when it is certain what belongs to what:
/// the spoken and the written sentences line up in the same order, and every one of them is in a group that is an unbroken run on
/// both sides. Each group gets the full check. One that fails is taken out whole, and all of its spoken sentences take its place.
/// So nothing is moved, nothing is left out, and nothing that was not checked is used. In every other case there is no result,
/// and the person gets all of the spoken words.
enum StylePatch {
    struct Result: Equatable {
        let text: String
        /// How many spoken sentences took the place of rewritten ones.
        let kept: Int
        /// Whether a greeting, a sign-off or a subject that nobody said was taken out.
        var tookOut = false

        var notice: String? { Self.notice(kept: kept, tookOut: tookOut) }

        /// Stored with the dictation, so whoever reads it back is told as well. A version from before there were any counts such a
        /// dictation as one without cleanup, so every device needs this one before a style that rewrites is switched on.
        var code: String { "as_spoken_\(kept)" + (tookOut ? "_out" : "") }

        static func notice(code: String?) -> String? {
            guard let parts = code?.wholeMatch(of: /as_spoken_(\d+)(_out)?/), let kept = Int(parts.1) else { return nil }
            return notice(kept: kept, tookOut: parts.2 != nil)
        }

        private static func notice(kept: Int, tookOut: Bool) -> String? {
            let stayed = kept == 0 ? nil : kept == 1 ? "One sentence stayed as you said it." : "\(kept) sentences stayed as you said them."
            let parts = [stayed, tookOut ? "A greeting or ending you did not say was taken out." : nil].compactMap { $0 }
            return parts.isEmpty ? nil : parts.joined(separator: " ")
        }
    }

    /// With more of the spoken words than this kept, the style did too little to say that it was used.
    static let mostKept = 0.75
    /// Longer texts are judged as a whole.
    private static let mostSentences = 80

    struct Sentence {
        let text: String
        /// What stands before it: spaces, line breaks and a bullet.
        let lead: String
        var isBullet: Bool { lead.hasSuffix("- ") }
        /// The two headings the AI prompt style is told to use. They say nothing themselves.
        var isHeading: Bool { ["Background:", "Limits:"].contains(text) }
    }

    // MARK: - Sentences

    /// "Mrs. Lane", "J. Lane", "2 p.m.", "Brill Inc." and "No. 5" go on after the dot.
    private static let shortened = #"(?:^|[^\p{L}])(?:[Mm]rs?|[Mm]s|[Dd]r|[Ss]t|[Pp]rof|[Jj]r|[Ss]r|vs|approx|etc|e\.g|i\.e|[AaPp]\.?\s?[Mm]|U\.S|U\.K|Inc|Ltd|Co|Corp|Ave|Rd|Blvd|Dept|Apt|[Ee]xt|[Ff]ig|[Vv]ol|Jan|Feb|Mar|Apr|Jun|Jul|Aug|Sept?|Oct|Nov|Dec|Mon|Tues?|Wed|Thu(?:rs)?|Fri|Sat|Sun|[A-HJ-Z])\.$"#

    /// Whether the sign at the end of `text` ends a sentence, given what comes after it.
    static func endsSentence(_ text: String, before rest: Substring?) -> Bool {
        guard let next = rest?.first(where: { $0.isLetter || $0.isNumber }) else { return true }
        // "I think it's Friday... or maybe Saturday."
        if next.isLowercase { return false }
        if text.range(of: #"(?i)(?:^|[^\p{L}])no\.$"#, options: .regularExpression) != nil, next.isNumber { return false }
        return text.range(of: shortened, options: .regularExpression) == nil
    }

    static func sentences(_ text: String) -> [Sentence] {
        var out: [Sentence] = [], lead = "", now = ""
        func close() {
            guard !now.isEmpty else { return }
            out.append(Sentence(text: now, lead: lead))
            (lead, now) = ("", "")
        }
        var rest = Substring(text)
        while let sign = rest.first {
            if now.isEmpty {
                let gap = rest.prefix(while: \.isWhitespace)
                if !gap.isEmpty { lead += gap; rest = rest.dropFirst(gap.count); continue }
                if rest.hasPrefix("- "), lead.isEmpty && out.isEmpty || lead.contains("\n") { lead += "- "; rest = rest.dropFirst(2); continue }
            }
            rest = rest.dropFirst()
            if sign == "\n" { close(); lead += "\n"; continue }
            now.append(sign)
            guard ".!?…".contains(sign) || "\"”)".contains(sign) && now.dropLast().last.map({ ".!?…".contains($0) }) == true,
                  rest.first.map({ $0.isWhitespace }) ?? true else { continue }
            // What stands on the next line is a sentence of its own anyway.
            let line = rest.prefix { $0 != "\n" }
            if endsSentence(now, before: line.contains { !$0.isWhitespace } ? line : nil) { close() }
        }
        close()
        return out
    }

    private static func corrects(_ sentence: String) -> Bool {
        sentence.contains(/^(?:(?:oh|well|um|uh|and|but),?\s+)*(?:no|sorry|i mean|i meant|actually|wait|or rather|or maybe|make that|make it|scratch that|correction|hang on|hold on|not)\b/.ignoresCase())
    }

    /// What was spoken, in sentences. "Send it to Carla. I mean Denise." is one thing, whatever the second half means.
    private static func spoken(_ source: String) -> [String] {
        sentences(source).map(\.text).filter { !words($0).isEmpty }.reduce(into: []) { out, sentence in
            if !out.isEmpty, corrects(sentence) { out[out.count - 1] += " " + sentence } else { out.append(sentence) }
        }
    }

    /// How many sentences a dictation has, for the style check.
    static func count(_ source: String) -> Int { spoken(source).count }

    // MARK: - Lining up

    /// An unbroken run of spoken sentences and the unbroken run of written ones that says the same.
    private struct Group {
        var said: ClosedRange<Int>, wrote: [Int]
        /// A spoken sentence in it has nothing in the rewrite, so it goes back as spoken whatever the check says.
        var isShort = false
    }

    private static func words(_ text: String) -> [String] { StyleGuard.$isForRewrites.withValue(true) { StyleGuard.Speech(text).texts } }

    /// What a sentence is about, in the order it says it. A word and one that means the same count as one.
    private static func subjects(_ text: String) -> [Set<String>] {
        words(text).filter { !StyleGuard.small.contains($0) }.map { word in
            let root = StyleGuard.root(word)
            return Set([root] + (StyleWords.groups[root] ?? []).map { "#\($0)" })
        }
    }

    /// The spoken sentences each written one comes from, in the order of its words, or nil when that cannot be told. `added` said nothing that was spoken.
    private static func origins(_ said: [String], _ wrote: [Sentence], mayMove: Bool) -> (owners: [[Int]], added: Set<Int>)? {
        let from = said.map(subjects), to = wrote.map { $0.isHeading ? [] : subjects($0.text) }
        // A word that only one spoken sentence has shows where a written one comes from.
        var owner: [String: Int] = [:]
        for (index, sentence) in from.enumerated() { for word in sentence.reduce(into: Set<String>(), { $0.formUnion($1) }) { owner[word] = owner[word] == nil || owner[word] == index ? index : -1 } }
        var owners = to.map { sentence in sentence.compactMap { word in word.compactMap { owner[$0] }.filter { $0 >= 0 }.min() } }

        // One without such a word, such as "He might not know": the spoken one like it that stands between the same neighbours.
        var added: Set<Int> = []
        for index in wrote.indices where owners[index].isEmpty && !wrote[index].isHeading {
            let low = mayMove ? 0 : owners[..<index].last { !$0.isEmpty }?.last ?? 0, high = mayMove ? said.count - 1 : owners[(index + 1)...].first { !$0.isEmpty }?.first ?? said.count - 1
            guard low <= high else { return nil }
            let mine = Set(words(wrote[index].text))
            func likeness(_ other: Int) -> Double { let theirs = Set(words(said[other])); return Double(mine.intersection(theirs).count) / Double(max(1, mine.union(theirs).count)) }
            let near = (low...high).map { (index: $0, likeness: likeness($0)) }.sorted { $0.likeness > $1.likeness }
            if let best = near.first, best.likeness >= 0.5, near.count == 1 || near[1].likeness < best.likeness - 0.15 {
                // Another one already says that, so this one says something else.
                guard !owners.contains(where: { $0.contains(best.index) }) else { return nil }
                owners[index] = [best.index]
                continue
            }
            // Nobody said this. Only what an email may get by habit is taken out.
            guard isCourtesy(wrote, index) else { return nil }
            added.insert(index)
        }
        return (owners, added)
    }

    /// For each spoken sentence the written ones that come from it.
    static func partners(_ said: [String], _ wrote: [Sentence]) -> [[Int]]? {
        origins(said, wrote, mayMove: false).map { found in said.indices.map { index in wrote.indices.filter { found.owners[$0].contains(index) } } }
    }

    private static func group(_ said: [String], _ wrote: [Sentence], mayMove: Bool) -> (groups: [Group], added: Set<Int>, owners: [[Int]])? {
        guard let (owners, added) = origins(said, wrote, mayMove: mayMove) else { return nil }
        var groups: [Group] = []
        for index in wrote.indices where !owners[index].isEmpty {
            let mine = owners[index]
            guard mine == mine.sorted() else { return nil }
            let run = mine.first!...mine.last!
            let touched = groups.indices.filter { groups[$0].said.overlaps(run) }
            if touched.isEmpty { groups.append(Group(said: run, wrote: [index])); continue }
            // Only the one before it may go on here.
            guard touched == [groups.count - 1] else { return nil }
            let last = groups[touched[0]]
            groups[touched[0]] = Group(said: min(last.said.lowerBound, run.lowerBound)...max(last.said.upperBound, run.upperBound), wrote: last.wrote + [index])
        }
        guard !groups.isEmpty else { return nil }
        if !mayMove { guard zip(groups, groups.dropFirst()).allSatisfy({ $0.said.upperBound < $1.said.lowerBound }) else { return nil } }

        // A spoken sentence that nothing was written for goes with the one before it, which may be what it is about.
        let covered = Set(owners.flatMap { $0 })
        for index in said.indices where !covered.contains(index) {
            guard !mayMove else { return nil }
            if let place = groups.firstIndex(where: { $0.said.contains(index) }) ?? groups.lastIndex(where: { $0.said.upperBound < index }) {
                groups[place].said = groups[place].said.lowerBound...max(groups[place].said.upperBound, index)
                groups[place].isShort = true
            } else {
                groups[0].said = min(index, groups[0].said.lowerBound)...groups[0].said.upperBound
                groups[0].isShort = true
            }
        }
        return (groups, added, owners)
    }

    /// A subject line, a greeting or a sign-off, where those stand.
    private static func isCourtesy(_ wrote: [Sentence], _ index: Int) -> Bool {
        let text = wrote[index].text
        let isLast = index == wrote.count - 1
        return index == 0 && text.contains(/^(?:subject:.*|(?:hi|hello|hey|good (?:morning|afternoon|evening))(?: there)?[,.!]?)$/.ignoresCase())
            || isLast && text.contains(/^(?:(?:best|kind|warm|many) (?:regards|wishes)|regards|sincerely|cheers|best|all the best)[,.!]?$/.ignoresCase())
    }

    // MARK: - Putting back

    /// The rewrite with spoken sentences where it could not be vouched for, or nil when that is not certain enough.
    static func patched(
        source: String, written: String, freedom: StyleFreedom, vocabulary: [VocabEntry] = [], cuts: Bool = false
    ) -> Result? {
        guard freedom == .reword || freedom == .reshape, !source.contains("\n"), SelfCorrection.resolve(written).slips.isEmpty else { return nil }
        let said = spoken(source), wrote = sentences(written)
        guard said.count > 1, said.count <= mostSentences, wrote.count <= mostSentences, wrote.contains(where: { !$0.isHeading }) else { return nil }
        // What stands under a heading or a number depends on it.
        guard !written.contains(/(?m)^[ \t]*(?:\d+[.)]|[•*–—])\s/), freedom == .reshape || !wrote.contains(where: \.isBullet) else { return nil }
        for (index, sentence) in wrote.enumerated() where !sentence.isBullet && !sentence.isHeading {
            let next = index + 1 < wrote.count ? wrote[index + 1] : nil
            if sentence.text.hasSuffix(":") || next?.isBullet == true && sentence.text.last.map({ ".!?…".contains($0) }) != true { return nil }
        }
        // A correction that reaches over several sentences is settled by nobody here.
        let slips = StyleGuard.$isForRewrites.withValue(true) { (whole: SelfCorrection.resolve(source).slips.count, each: said.map { SelfCorrection.resolve($0).slips.count }.reduce(0, +)) }
        guard slips.whole == slips.each else { return nil }

        // Only AI prompt puts its headings, and what stands under them, in another order.
        let isMoved = freedom == .reshape && wrote.contains(where: \.isHeading)
        guard let (groups, added, owners) = group(said, wrote, mayMove: isMoved) else { return nil }
        if isMoved, pointsElsewhere(said, wrote, owners) { return nil }
        func own(_ group: Group) -> [String] { Array(said[group.said]) }
        func theirs(_ group: Group) -> String {
            let isList = group.wrote.contains { wrote[$0].isBullet }
            return group.wrote.map { (wrote[$0].isBullet ? "- " : "") + wrote[$0].text }.joined(separator: isList ? "\n" : " ")
        }
        let isRight = groups.map { group in
            !group.isShort && StyleGuard.refusal(source: own(group).joined(separator: " "), candidate: theirs(group), freedom: freedom, mayAddLists: false, vocabulary: vocabulary, cuts: cuts) == nil
        }
        guard groups.count > 1, isRight.contains(true) else { return nil }

        // Something that a group lost and another one has was moved. Taking either out could lose it.
        let had = groups.map { own($0).flatMap(subjects) }, has = groups.map { subjects(theirs($0)) }
        func all(_ words: [Set<String>]) -> Set<String> { words.reduce(into: []) { $0.formUnion($1) } }
        for one in groups.indices {
            let lost = had[one].filter { $0.isDisjoint(with: all(has[one])) }
            for other in groups.indices where other != one {
                let extra = has[other].filter { $0.isDisjoint(with: all(had[other])) }
                if lost.contains(where: { word in extra.contains { !$0.isDisjoint(with: word) } }) { return nil }
            }
        }

        let isEnglish = NLLanguageRecognizer.dominantLanguage(for: source) == .english
        var pieces = wrote.map { Optional($0) }, kept = 0, keptWords = 0
        added.forEach { pieces[$0] = nil }
        for (place, group) in groups.enumerated() where !isRight[place] {
            // Where the order is new, "it" and "the first one" would point at something else.
            if isMoved, place > 0 ? groups[place - 1].said.upperBound + 1 != group.said.lowerBound : group.said.lowerBound > 0, own(group).contains(where: pointsBack) { return nil }
            let back = own(group).map { asSaid($0, isEnglish: isEnglish) }
            kept += group.said.count
            keptWords += own(group).reduce(0) { $0 + words($1).count }
            for index in group.wrote { pieces[index] = nil }
            let first = group.wrote[0]
            pieces[first] = Sentence(text: back.joined(separator: wrote[first].isBullet ? "\n- " : " "), lead: wrote[first].lead)
        }
        guard Double(keptWords) <= Double(said.reduce(0) { $0 + words($1).count }) * mostKept else { return nil }
        var text = ""
        for piece in pieces.compactMap({ $0 }) {
            if text.isEmpty { text = piece.lead.drop(while: \.isWhitespace) + piece.text; continue }
            // Speech without a sign at its end would run into the next sentence.
            if !piece.lead.contains("\n"), text.last.map({ $0.isLetter || $0.isNumber || $0 == "," }) == true { return nil }
            text += (piece.lead.isEmpty ? " " : piece.lead) + piece.text
        }
        guard StyleGuard.hasSameFacts(source, text, inOrder: !isMoved) else { return nil }
        // Every part is right on its own and the whole is not, so nobody knows which sentence is wrong.
        if kept == 0 {
            guard !added.isEmpty, StyleGuard.refusal(source: source, candidate: text, freedom: freedom, mayAddLists: false, vocabulary: vocabulary, cuts: cuts) == nil else { return nil }
        }
        return Result(text: text, kept: kept, tookOut: !added.isEmpty)
    }

    /// "The part about parking is new. Don't touch it." with the second one under "Limits:", after something else that it now seems to be about.
    private static func pointsElsewhere(_ said: [String], _ wrote: [Sentence], _ owners: [[Int]]) -> Bool {
        // "Keep it short" is about the answer, "I need this by Friday" about the task and "he said that they" about nothing.
        let pointer = #"(?i)(?<!\bkeep )(?<!\bmake )\b(?:it|its|it['’]s|they|them|their|these|those|that['’]s)\b|\b(?:keep|make) it (?:up|away|in|on|at|there|to)\b|\bthat(?=[.,;!?]|$| (?:is|was|one|will|has|by|for|to|from|in|on|at|too)\b)"#
        func points(_ text: String) -> Bool { text.range(of: pointer, options: .regularExpression) != nil }
        return wrote.indices.contains { index in
            guard let own = owners[index].first, own > 0, points(wrote[index].text), points(said[own]) else { return false }
            let before = wrote[..<index].lastIndex { !$0.isHeading }
            return !(before.map { owners[$0].contains(own) || owners[$0].contains(own - 1) } ?? false)
        }
    }

    /// The same for a whole text that the rest of the check has nothing against. Where nobody can tell what belongs to what, it says no.
    static func pointsElsewhere(source: String, written: String) -> Bool {
        let said = spoken(source), wrote = sentences(written)
        guard wrote.contains(where: \.isHeading), said.count <= mostSentences, wrote.count <= mostSentences,
              let owners = group(said, wrote, mayMove: true)?.owners else { return false }
        return pointsElsewhere(said, wrote, owners)
    }

    /// How many spoken sentences stand in a text word for word, whoever left them so.
    static func unchanged(_ source: String, in written: String) -> Int {
        func plain(_ text: String) -> String {
            " " + text.lowercased().replacingOccurrences(of: "[‘’]", with: "'", options: .regularExpression).replacingOccurrences(of: #"[^\p{L}\p{N}']+"#, with: " ", options: .regularExpression)
                .split(separator: " ").filter { !["um", "uh", "erm"].contains($0) }.joined(separator: " ") + " "
        }
        let written = plain(written)
        return spoken(source).count { written.contains(plain($0)) }
    }

    private static func pointsBack(_ sentence: String) -> Bool {
        !Set(words(sentence)).isDisjoint(with: ["it", "its", "that", "this", "these", "those", "he", "she", "they", "him", "her", "them", "his", "their", "there", "then", "first", "second", "last", "other", "another", "former", "latter", "both", "neither", "either", "one", "same", "also", "too", "though", "instead", "only", "not", "and", "but", "or", "so"])
    }

    /// A spoken sentence without an "um" that stands on its own between pauses, and with every other word, sign and capital.
    static func asSaid(_ text: String, isEnglish: Bool) -> String {
        guard isEnglish else { return text }
        var out = text.replacingOccurrences(of: #",\s+(?:um|uh|erm)(?=[.!?]?$)"#, with: "", options: .regularExpression)
            // "I've got this, um, spreadsheet".
            .replacingOccurrences(of: #"\b(the|a|an|this|these|those|my|your|our|his|their|its|of|with|and|but),\s+(?:um|uh|erm),(?=\s)"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #",\s+(?:um|uh|erm),(?=\s)"#, with: ",", options: .regularExpression)
        while let start = out.firstMatch(of: /^(?:[Uu]m|[Uu]h|[Ee]rm)[,.]\s+/), start.range.upperBound < out.endIndex {
            out.removeSubrange(start.range)
            // "Um, iPhone 12" keeps its small letter.
            let first = out.prefix { !$0.isWhitespace }
            if !first.dropFirst().contains(where: \.isUppercase) { out = out.prefix(1).uppercased() + out.dropFirst() }
        }
        return out
    }
}
