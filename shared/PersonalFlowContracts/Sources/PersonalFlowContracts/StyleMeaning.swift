import Foundation

/// Orders that end like "bringing" does.
private let onlyLooksGoingOn: Set<String> = ["bring", "ring", "sing"]

/// Reads both texts as clauses and compares what each clause claims: "not", how sure, how strong, who, under
/// what condition, and whether it states, asks or orders. A claim belongs to the words of its clause, so
/// moving a "not" from one half of a sentence to the other is as visible as dropping it.
/// It cannot follow every wording. When a claim has no clear partner on the other side, it refuses.
enum StyleMeaning {
    typealias Speech = StyleGuard.Speech

    struct Token {
        let text: String, original: String, location: Int
        /// What stood before it: nothing, a comma, or the end of a sentence or line.
        var pause: Pause
        var isMark: Bool { text.hasPrefix("~") }
        var root: String { StyleWords.root(text) }
        var isCapital: Bool { original.first?.isUppercase == true }
        var isNumber: Bool { text.first?.isNumber == true || StyleMeaning.numberWords.contains(text) }
    }
    enum Pause { case none, comma, stop }

    enum Force: Hashable { case must, should, will, can, could, would, want, attempt, plan }
    enum Kind { case statement, question, order, fragment }
    enum Person: Hashable { case i, we, you, he, she, they, it, other, unnamed }

    struct Clause {
        var tokens: [Token]
        /// Two clauses of one sentence are about the same question.
        var endsInQuestion = false
        /// Before a correction ("no wait"), so any of it may be gone.
        var isTakenBack = false
        var isFirst = false, followsOrder = false, followsTime = false
        /// An order that was said, wherever its background went.
        var isKnownOrder = false
        /// Who the clause before it is about, when this one goes on with "and".
        var carriedOver: Person?
        /// "We should paint the kitchen, then the hall": the end of the sentence is under the same "should".
        var carriedForce: Set<Force> = []
        /// "They told her she could": what may be done, told in the past.
        var isToldInPast = false

        // What it claims.
        var denials = 0
        var isRare = false
        /// The first word after a plain "not".
        var denied: String?
        /// 1 is "maybe", 2 is "I think" or "probably", 3 is flat.
        var certainty = 3
        var force: Set<Force> = []
        var kind = Kind.statement
        var condition = ""
        var subject = Person.unnamed
        var words: [Token] = []
        var verb: String?
        /// Content words that say when something happened, by root: true is the past.
        var tenses: [String: Bool] = [:]
        /// Who does it and who or what gets it, for each verb: "Sam called Priya".
        var roles: [String: (does: Set<String>, gets: Set<String>)] = [:]
        /// "Used to", "previously".
        var isFormer = false
    }

    // MARK: - Comparing

    static func refusal(said: Speech, out: Speech, cuts: Bool = false, mayOrder: Bool = false) -> StyleRefusal? {
        let saidRoots = Set(said.texts.map(StyleWords.root)), outRoots = Set(out.texts.map(StyleWords.root))
        let before = clauses(said, other: outRoots), after = clauses(out, other: saidRoots)
        let pair = Pairing(before, after)

        if let refusal = pair.check(.question, { kindsMatch($0, $1, mayOrder: mayOrder, isBrief: cuts) }) { return refusal }
        let isSameCount = before.filter { !$0.isTakenBack }.map(\.denials).reduce(0, +) == after.map(\.denials).reduce(0, +)
        // "Pack two towels and nothing that can melt" in two bullets: "pack" stands before both, and the "no" is still with the second.
        func isOnlyVerb(_ clause: Clause, _ all: [Clause]) -> Bool {
            StyleGuard.isForRewrites && isSameCount && clause.kind == .order && clause.words.count == 1 && clause.words[0].root == clause.verb && all.filter { $0.verb == clause.verb }.count > 1
        }
        if let refusal = pair.check(.negation, { isOnlyVerb($0, before) || isOnlyVerb($1, after) || $0.denials == $1.denials && $0.isRare == $1.isRare && deniesSame($0, $1) }) { return refusal }
        if let refusal = pair.check(.condition, { conditionsMatch($0, $1) }) { return refusal }
        if let refusal = pair.check(.doubt, { sure($0) == sure($1) }) { return refusal }
        if let refusal = pair.check(.strength, { forcesMatch($0, $1, mayOrder: mayOrder) }) { return refusal }
        if let refusal = pair.check(.promise, { subjectsMatch($0, $1) }) { return refusal }
        if let refusal = pair.checkCounts() { return refusal }
        if let refusal = pair.checkRoles() { return refusal }
        if let refusal = pair.checkShares() { return refusal }
        if swapsEnds(said, out) { return .meaning }
        if let refusal = pair.check(.tense, { $0.isFormer == $1.isFormer }) { return refusal }
        if let refusal = pair.checkNeeds() { return refusal }
        if let refusal = pair.checkTenses() { return refusal }
        if let refusal = checkScope(said, out) { return refusal }
        if let refusal = checkLinks(said, out) { return refusal }
        if let refusal = checkOwners(said, out) { return refusal }
        return pair.checkWords(cuts: cuts)
    }

    /// "I did not say it was wrong" and "I said it was not wrong" deny different things.
    private static func deniesSame(_ said: Clause, _ out: Clause) -> Bool {
        guard let a = said.denied, let b = out.denied, a != b else { return true }
        return !(out.words.contains { $0.root == a } && said.words.contains { $0.root == b })
    }

    /// "I think we should" is an opinion either way, and a doubt in a question or request is politeness.
    private static func sure(_ clause: Clause) -> Int {
        if clause.kind == .question || clause.kind == .order, clause.certainty > 1 { return 3 }
        if clause.certainty == 2, clause.force.contains(.should) { return 3 }
        return clause.certainty
    }

    private static func kindsMatch(_ said: Clause, _ out: Clause, mayOrder: Bool, isBrief: Bool) -> Bool {
        if said.kind == out.kind || said.kind == .fragment || out.kind == .fragment { return true }
        switch (said.kind, out.kind) {
        // "You need to call" and "please call".
        // "I have a list. Find the duplicates" and "find the duplicates in my list".
        case (.statement, .order):
            if mayOrder || said.subject == .you && said.force.contains(.must) || out.isKnownOrder && said.isPlain { return true }
            // "You grab the bread and I'll bring eggs" asks. "We need to order chairs" is "order chairs" in short notes.
            if said.subject == .you, said.isBare { return true }
            return isBrief && said.force.contains(.must) && said.denials == 0 && [.we, .unnamed].contains(said.subject)
        case (.order, .statement):
            // "The label says to shake it and to store it cold."
            return out.subject == .you && out.force.contains(.must) || out.isInfinitive
        default: return false
        }
    }

    private static func conditionsMatch(_ said: Clause, _ out: Clause) -> Bool {
        // "Ask if" and "ask whether", and a question may lose either.
        func plain(_ clause: Clause) -> String { clause.kind == .question || clause.condition == "whether" ? "" : clause.condition }
        if said.condition == "if" && out.condition == "whether" || said.condition == "whether" && out.condition == "if" { return true }
        return plain(said) == plain(out)
    }

    private static func forcesMatch(_ said: Clause, _ out: Clause, mayOrder: Bool) -> Bool {
        var a = said.force, b = out.force
        if a.union(said.carriedForce) == b || b.union(out.carriedForce) == a { return true }
        if a == b || mayOrder && a.symmetricDifference(b).isSubset(of: [.must, .should]) { return true }
        // "We will need to" and "we need to", "will be able to" and "can".
        for strong in [Force.must, .can, .want, .plan] where a.contains(strong) && b.contains(strong) { a.remove(.will); b.remove(.will) }
        if a == b { return true }
        let rest = a.symmetricDifference(b)
        if said.kind == .question || out.kind == .question {
            return rest.isSubset(of: [.can, .could, .would, .will])
        }
        if said.kind == .order || out.kind == .order {
            if mayOrder { return true }
            if said.kind == .order, out.kind == .order { return rest.isSubset(of: [.can, .could, .would, .will]) }
            return rest == [.must]
        }
        // "It is closing at 5" and "it will close at 5". Something that happened is never still to come.
        if rest == [.will] {
            let flat = a.contains(.will) ? out : said
            if flat.tenses.values.contains(true) { return false }
            // "The boxes come at 4 on Friday" and "the boxes will arrive at 4 on Friday". Not for "I" and "we", where "will" promises.
            if ![.i, .we].contains(flat.subject), flat.tokens.contains(where: { $0.isNumber || StyleGuard.isDay($0.text) }) { return true }
            return b.contains(.will) || flat.words.contains { $0.text.hasSuffix("ing") || $0.original.lowercased().contains(/ing\b/) } || flat.kind == .fragment
        }
        // "Maybe we should fix it" and "maybe fix it".
        if rest == [.should], said.certainty == 1, out.certainty == 1 { return true }
        // "They could meet" and "they might meet" are both read as certainty 1. "Maybe we try again" and "maybe we can try again".
        return rest.isSubset(of: [.could, .can]) && rest.count == 1 && said.certainty == 1 && out.certainty == 1
    }

    private static func subjectsMatch(_ said: Clause, _ out: Clause) -> Bool {
        let a = said.subject, b = out.subject
        // "I just think we should" and "just think we should".
        if a == .i, out.opensWithThink { return true }
        // "We fixed it and sent it again" and "we fixed it, and we sent it again". "We are a company that is …" and "we are a company …".
        if a == .unnamed || a == .other, let same = said.carriedOver, same == b { return true }
        if a == b || b == .unnamed || b == .it { return true }
        let own: Set<Person> = [.i, .we]
        switch (a, b) {
        // "Just checking the dates" and "I am checking the dates".
        case (.unnamed, .i) where said.tokens.contains { $0.text.hasSuffix("ing") }: return true
        case (.unnamed, .i), (.unnamed, .we): return said.kind == .fragment || said.kind == .question || !said.force.isEmpty
        case (.unnamed, _): return true
        case (_, _) where own.contains(b): return false
        case (_, .you): return said.kind != .statement
        case (_, .other): return !own.contains(a) || !out.beginsWithName
        case (_, .he), (_, .she), (_, .they): return a == .other || a == .it
        default: return false
        }
    }

    /// Which words of the two texts stand for each other.
    private struct Pairing {
        let before: [Clause], after: [Clause]
        /// For each content word on one side, the clauses on the other side that hold it.
        private var saidMatches: [[[Int]]] = [], outMatches: [[[Int]]] = []

        init(_ before: [Clause], _ after: [Clause]) {
            self.before = before
            let orders = Set(before.compactMap { $0.kind == .order ? $0.verb : nil }.flatMap { [$0] + (StyleWords.groups[$0] ?? []).map { "#\($0)" } })
            self.after = after.map { clause in
                var clause = clause
                if let verb = clause.verb { clause.isKnownOrder = !orders.isDisjoint(with: [verb] + (StyleWords.groups[verb] ?? []).map { "#\($0)" }) }
                return clause
            }
            saidMatches = Self.matches(before, in: after)
            outMatches = Self.matches(after, in: before)
        }

        private static func keys(_ token: Token) -> [String] {
            let root = token.root
            return [root] + (StyleWords.groups[root] ?? []).map { "#\($0)" }
        }

        private static func matches(_ clauses: [Clause], in others: [Clause]) -> [[[Int]]] {
            var places: [String: Set<Int>] = [:]
            for (index, clause) in others.enumerated() { for token in clause.words { for key in keys(token) { places[key, default: []].insert(index) } } }
            return clauses.map { clause in
                clause.words.map { token in
                    // The word itself is a better partner than a synonym.
                    if let same = places[token.root] { return same.sorted() }
                    return keys(token).reduce(into: Set<Int>()) { $0.formUnion(places[$1] ?? []) }.sorted()
                }
            }
        }

        /// Every clause is held against the clauses its words went to. Half of them or more disagreeing is a change.
        func check(_ refusal: StyleRefusal, _ agree: (Clause, Clause) -> Bool) -> StyleRefusal? {
            func isChanged(_ clauses: [Clause], _ matches: [[[Int]]], _ others: [Clause], _ agree: (Clause, Clause) -> Bool) -> Bool {
                for (index, clause) in clauses.enumerated() where !clause.isTakenBack {
                    var yes = 0, no = 0
                    for places in matches[index] where !places.isEmpty {
                        if places.contains(where: { agree(clause, others[$0]) }) { yes += 1 } else { no += 1 }
                    }
                    if no > 0, no >= yes {
                        return true
                    }
                }
                return false
            }
            if isChanged(before, saidMatches, after, agree) { return refusal }
            return isChanged(after, outMatches, before, { agree($1, $0) }) ? refusal : nil
        }

        /// A claim in a clause none of whose words came through still has to be somewhere.
        func checkCounts() -> StyleRefusal? {
            func lonely(_ clauses: [Clause], _ matches: [[[Int]]], _ claim: (Clause) -> Bool) -> Int {
                clauses.indices.filter { !clauses[$0].isTakenBack && claim(clauses[$0]) && matches[$0].allSatisfy(\.isEmpty) }.count
            }
            func asks(_ clauses: [Clause]) -> Bool { clauses.contains { $0.kind == .question && !$0.isTakenBack } }
            // Questions were asked and none is left, or none was asked and there is one now.
            if asks(before) != asks(after) { return .question }
            let claims: [(StyleRefusal, (Clause) -> Bool)] = [
                (.negation, { $0.denials > 0 }), (.doubt, { $0.certainty == 1 }), (.condition, { $0.condition == "if" }),
                (.question, { $0.kind == .question }), (.strength, { !$0.force.isDisjoint(with: [.must, .should]) }),
            ]
            for (refusal, claim) in claims {
                let saidAll = before.filter { !$0.isTakenBack && claim($0) }.count, outAll = after.filter(claim).count
                if lonely(before, saidMatches, claim) > 0, outAll < saidAll, refusal != .doubt || outAll == 0 { return refusal }
                if lonely(after, outMatches, claim) > 0, saidAll < outAll { return refusal }
            }
            return nil
        }

        /// "The cat bit the dog" and "the cat was bitten by the dog", "I asked Paolo" and "Paolo asked me".
        func checkRoles() -> StyleRefusal? {
            func people(_ clauses: [Clause]) -> [String: (does: Set<String>, gets: Set<String>, count: Int)] {
                clauses.reduce(into: [:]) { all, clause in
                    for (verb, sides) in clause.roles {
                        let old = all[verb] ?? ([], [], 0)
                        all[verb] = (old.does.union(sides.does), old.gets.union(sides.gets), old.count + 1)
                    }
                }
            }
            let said = people(before), out = people(after)
            for (verb, old) in said {
                guard let new = out[verb], old.count == 1, new.count == 1 else { continue }
                // "We can't ship the order" and "the order can't ship" turn nothing around.
                let isTurned = !old.does.isDisjoint(with: new.gets) && old.does.isDisjoint(with: new.does) && !(old.gets.isEmpty && new.does.isEmpty)
                    || !old.gets.isDisjoint(with: new.does) && old.gets.isDisjoint(with: new.gets) && !new.gets.isEmpty
                if isTurned { return .promise }
            }
            return nil
        }

        /// "Wren does the flowers and Bram does the music": each keeps their own.
        func checkShares() -> StyleRefusal? {
            func shares(_ clauses: [Clause]) -> [String: Set<String>] {
                clauses.filter { !$0.isTakenBack }.reduce(into: [:]) { all, clause in
                    guard let first = clause.words.first, first.isCapital, !StyleWords.verbs.contains(first.root) else { return }
                    all[first.root, default: []].formUnion(clause.words.dropFirst().map(\.root))
                }
            }
            let said = shares(before), out = shares(after)
            for (name, things) in out {
                guard let own = said[name] else { continue }
                for thing in things.subtracting(own) where said.contains(where: { $0.key != name && $0.value.contains(thing) }) { return .promise }
            }
            return nil
        }

        /// "We have the tables and still need a speaker": what is there and what is missing do not trade places.
        func checkNeeds() -> StyleRefusal? {
            func needs(_ clauses: [Clause]) -> [String: Set<Bool>] {
                // "Have: tables" and "Still need: a speaker" head what follows.
                var heading: Bool?
                return clauses.filter { !$0.isTakenBack && $0.denials == 0 }.reduce(into: [:]) { all, clause in
                    let texts = clause.tokens.map(\.text)
                    let title = texts.filter { !["still", "we", "what", "to", "also", "already"].contains($0) }
                    if title.count == 1, ["have", "need", "needed", "missing", "bring"].contains(title[0]) { heading = title[0] != "have"; return }
                    if let heading, clause.kind == .fragment {
                        for word in clause.words { all[word.root, default: []].insert(heading) }
                        return
                    }
                    heading = nil
                    let isNeeded = texts.contains { ["need", "needs", "bring", "buy", "missing"].contains($0) } || clause.tokens.contains { $0.root == "need" }
                    let has = texts.indices.contains { index in
                        if ["include", "includes", "included"].contains(texts[index]) { return true }
                        guard ["have", "has"].contains(texts[index]), index + 1 < texts.count else { return false }
                        let next = texts[index + 1]
                        return !["~not", "~never", "been"].contains(next) && !next.hasPrefix("~") && StyleWords.past[next] == nil && !next.hasSuffix("ed") || next == "got"
                    }
                    guard has != isNeeded else { return }
                    for word in clause.words { all[word.root, default: []].insert(isNeeded) }
                }
            }
            let said = needs(before), out = needs(after)
            for (thing, was) in said { if let now = out[thing], was.isDisjoint(with: now) { return .meaning } }
            return nil
        }

        func checkTenses() -> StyleRefusal? {
            func tenses(_ clauses: [Clause]) -> [String: Set<Bool>] {
                clauses.reduce(into: [:]) { all, clause in for (verb, isPast) in clause.tenses { all[verb, default: []].insert(isPast) } }
            }
            let said = tenses(before), out = tenses(after)
            for (verb, times) in said {
                if let written = out[verb], times.isDisjoint(with: written) { return .tense }
            }
            return nil
        }

        /// Words that went missing and words nobody said.
        func checkWords(cuts: Bool) -> StyleRefusal? {
            func isKnown(_ token: Token) -> Bool { StyleWords.light.contains(token.text) || StyleWords.light.contains(token.root) }
            let allSaid = Set(before.flatMap(\.tokens).map(\.root)), allOut = Set(after.flatMap(\.tokens).map(\.root))
            for word in allOut.subtracting(allSaid) {
                let others = StyleWords.opposites[word] ?? []
                // "Lower" for "reduce" is fine. "Lower" when "raise" was said and is gone is not.
                if let other = others.first(where: { allSaid.contains($0) && !allOut.contains($0) }),
                   StyleWords.groups[word, default: []].isDisjoint(with: StyleWords.groups[other, default: []]) { return .meaning }
            }
            // The verb of an order is still there. When it is gone, the order was carried out.
            for (index, clause) in before.enumerated() where !clause.isTakenBack {
                guard let verb = clause.verb, let place = clause.words.firstIndex(where: { $0.root == verb }) else { continue }
                // "Write a haiku and make it sad" and "write a sad haiku".
                if verb == "mak" || verb == "keep" && StyleGuard.isForRewrites, index > 0, before[index - 1].kind == .order, clause.words.count > 1,
                   zip(clause.words, saidMatches[index]).allSatisfy({ $0.root == verb || $1.contains { after[$0].kind == .order } }) { continue }
                if saidMatches[index][place].isEmpty { return saidMatches[index].allSatisfy(\.isEmpty) ? .dropped : .command }
            }
            for (index, clause) in after.enumerated() {
                // "Please order more" when all that was said is that it ran out.
                if clause.kind == .order, !clause.words.isEmpty, outMatches[index].allSatisfy(\.isEmpty) { return .invented }
                let new = zip(clause.words, outMatches[index]).filter { $1.isEmpty && !isKnown($0) }.map(\.0)
                guard !new.isEmpty else { continue }
                // Everything the clauses it came from said, and what of that is gone.
                let origins = Set(outMatches[index].flatMap { $0 })
                let gone = origins.flatMap { origin in
                    zip(before[origin].words, saidMatches[origin]).filter { $1.isEmpty && !isKnown($0) && !before[origin].isTakenBack }
                }
                if !gone.isEmpty { return .meaning }
                // "Hardly any coffee either" and "hardly drinks any coffee": what was said had no verb.
                if new.count == 1, ["drink", "eat"].contains(new[0].root), !origins.isEmpty, origins.allSatisfy({ before[$0].kind == .fragment }) { continue }
                // "I haven't asked him" and "I haven't asked him yet".
                if new.count == 1, new[0].text == "yet", clause.denials > 0, clause.tokens.contains(where: { ["have", "has"].contains($0.text) }) { continue }
                if new.count > 1 || origins.isEmpty || !StyleWords.carriers.contains(new[0].root) { return .invented }
            }
            for (index, clause) in before.enumerated() where !clause.isTakenBack {
                let words = zip(clause.words, saidMatches[index]).filter { !isKnown($0.0) }
                guard !words.isEmpty, !(cuts && clause.isLeadIn) else { continue }
                let gone = words.filter { $1.isEmpty }.count
                if gone == words.count || gone > 1 && gone * 3 >= words.count { return .dropped }
            }
            return nil
        }
    }

    /// "From oldest to newest" and "from newest to oldest".
    private static func swapsEnds(_ said: Speech, _ out: Speech) -> Bool {
        func ends(_ speech: Speech) -> [(String, String)] {
            let words = speech.texts.filter { !["the", "a", "an", "my", "our", "your"].contains($0) }
            return words.indices.compactMap { index in
                guard words[index] == "from" || words[index] == "between", index + 1 < words.count,
                      let link = words[(index + 2)...].prefix(4).firstIndex(where: { $0 == "to" || $0 == "and" }), link + 1 < words.count else { return nil }
                return (StyleWords.root(words[index + 1]), StyleWords.root(words[link + 1]))
            }
        }
        // "Cheaper online than at the door".
        func compared(_ speech: Speech) -> (Set<String>, Set<String>)? {
            guard let place = speech.texts.firstIndex(of: "than"), place > 0 else { return nil }
            func roots(_ words: ArraySlice<String>) -> Set<String> { Set(words.filter { !small.contains($0) || subjects[$0] != nil }.map(StyleWords.root)) }
            return (roots(speech.texts[..<place].suffix(7)), roots(speech.texts[(place + 1)...].prefix(4)))
        }
        if let first = compared(said), let second = compared(out), !second.1.isEmpty,
           !second.1.isDisjoint(with: first.0), second.1.isDisjoint(with: first.1), !first.1.isDisjoint(with: second.0) { return true }
        // "The kitchen first, then the hallway".
        func turns(_ speech: Speech) -> (first: String, then: String)? {
            let words = speech.texts
            func isThing(_ word: String) -> Bool { !small.contains(word) && !fillers.contains(word) && !StyleGuard.isDay(word) && word.first?.isNumber != true }
            guard let place = words.firstIndex(of: "first"), let next = words[place...].firstIndex(where: { ["then", "followed", "after"].contains($0) }),
                  let one = words[..<place].suffix(3).last(where: isThing) ?? words[(place + 1)..<next].first(where: { isThing($0) && !StyleWords.verbs.contains(StyleWords.root($0)) }),
                  let two = words[(next + 1)...].prefix(4).first(where: { isThing($0) && !StyleWords.verbs.contains(StyleWords.root($0)) }) else { return nil }
            return (StyleWords.root(one), StyleWords.root(two))
        }
        if StyleGuard.isForRewrites, let first = turns(said), let second = turns(out), first.first != first.then, first.first == second.then, first.then == second.first { return true }
        let after = ends(out)
        return ends(said).contains { pair in pair.0 != pair.1 && after.contains { $0 == (pair.1, pair.0) } }
    }

    // MARK: - All, most, only

    private static let scopes: [Set<String>] = [
        ["nightly", "daily", "weekly", "monthly", "yearly", "annually", "hourly", "all", "every", "everyone", "everybody", "everything", "each", "always", "entire", "whole", "both", "anytime", "completely", "entirely", "fully"],
        ["most", "mostly", "usually", "majority", "normally", "mainly"], ["only", "solely", "exclusively"], ["almost", "nearly", "practically"],
        ["some", "sometimes", "occasionally", "partly", "partially", "several", "certain"], ["often", "frequently", "regularly"],
        ["again"], ["halfway"], ["first"], ["last"], ["next"], ["same"], ["another", "additional", "extra"],
    ]

    private static func checkScope(_ said: Speech, _ out: Speech) -> StyleRefusal? {
        func has(_ scope: Set<String>, _ speech: Speech) -> Bool {
            let words = speech.texts
            return words.indices.contains { index in
                guard scope.contains(words[index]) else { return false }
                if index > 0, greetings.contains(words[index - 1]) { return false }
                let next = index + 1 < words.count ? words[index + 1] : "", last = index > 0 ? words[index - 1] : ""
                switch words[index] {
                case "all": return !["set", "right", "good"].contains(next) && !["at", "after", "above", "of"].contains(last)
                case "only": return last != "not"
                case "most": return last != "at"
                case "whole": return next != "thing"
                case "both", "each": return true
                default: return true
                }
            }
        }
        // "Some of the volunteers" is not "the volunteers".
        let part = #"(?i)(?:\b(?:some|most|part|half|many|a few|a couple|several) of\b|(?:^|[.!?\n]\s*(?:- )?)some\b)"#
        if said.text.range(of: part, options: .regularExpression) != nil,
           !out.containsAny(["some", "most", "part", "parts", "partly", "half", "many", "few", "couple", "several", "certain"]) { return .scope }
        for (index, scope) in scopes.enumerated() {
            let before = has(scope, said), after = has(scope, out)
            // "I only water the ferns when it is dry" and "I water only the ferns when it is dry".
            if index == 2, before, after, movesOnly(said, out) { return .scope }
            if before == after { continue }
            if index == 0, !before, out.texts.contains("both"), said.text.range(of: #"(?i)\b(?:two|2|and)\b"#, options: .regularExpression) != nil { continue }
            // "Some milk" is milk, "first" often only orders what follows, and "just" can be "only".
            if index == 4, before, !scopes[..<4].contains(where: { has($0, out) && !has($0, said) }) { continue }
            if index == 4, after, !scopes[..<4].contains(where: { has($0, said) && !has($0, out) }) { continue }
            if index == 2, after, said.contains("just") { continue }
            if index == 8 { continue }
            if [6, 8, 10].contains(index), before || !said.corrections.isEmpty { continue }
            if index == 12, said.containsAny(["more", "other", "one more"]) || out.containsAny(["more", "other"]) { continue }
            if before, !said.corrections.isEmpty { continue }
            return .scope
        }
        return nil
    }

    private static func movesOnly(_ said: Speech, _ out: Speech) -> Bool {
        func next(_ speech: Speech) -> (word: String, rest: ArraySlice<String>)? {
            guard let place = speech.texts.firstIndex(of: "only"), place + 1 < speech.texts.count else { return nil }
            return (StyleWords.root(speech.texts[place + 1]), speech.texts[(place + 2)...].prefix(12))
        }
        guard let first = next(said), let second = next(out), first.word != second.word else { return false }
        func hasTime(_ words: ArraySlice<String>) -> Bool { words.contains { ["when", "if", "after", "before", "until", "on", "during", "once"].contains($0) } }
        return StyleWords.verbs.contains(first.word) != StyleWords.verbs.contains(second.word) && hasTime(first.rest) && hasTime(second.rest)
    }

    // MARK: - Or, once, until, and words that hold something back

    /// What has to happen first. "Until" and "before" are the same after a "not", which is checked elsewhere.
    private static let links: [String: Set<String>] = ["once": ["after", "when", "soon", "upon", "whenever"], "soon": ["once", "after", "when"], "until": ["till", "before", "pending"],
        "till": ["until", "before"], "after": ["once", "when", "since", "following", "soon", "upon"], "before": ["until", "till", "prior"]]

    /// Left out, each of these makes something sound more settled, complete or serious than it was. Any word of its line will do.
    private static let limits: [Set<String>] = [
        ["tentative", "tentatively", "provisional", "provisionally", "preliminary"], ["partial", "partially", "partly", "part", "half", "some"],
        ["draft", "rough", "preliminary"], ["wrong", "incorrect", "mistaken", "mistake", "error", "problem", "issue", "mix", "off", "right", "correct"],
        ["minor", "small", "slight", "little", "tiny"], ["temporary", "temporarily", "interim", "now"], ["proposed", "proposal", "suggested"],
    ]

    private static func checkLinks(_ said: Speech, _ out: Speech) -> StyleRefusal? {
        guard said.corrections.isEmpty else { return nil }
        let before = said.texts, after = out.texts
        func content(_ words: ArraySlice<String>) -> String? { words.first { !small.contains($0) }.map(StyleWords.root) }

        // "The client or the broker" is one of them, "the client and the broker" is both.
        func joined(_ speech: Speech, by joint: String) -> Set<[String]> {
            let words = speech.texts
            return Set(words.indices.compactMap { index in
                // "Not the red or the blue" is neither, in both wordings.
                guard words[index] == joint, !words[..<index].suffix(8).contains(where: { ["not", "never", "no", "without", "cannot"].contains($0) }),
                      let left = words[..<index].suffix(4).last(where: { !small.contains($0) }).map(StyleWords.root), let right = content(words[(index + 1)...].prefix(4)),
                      !speech.words[(index + 1)...].prefix(4).contains(where: \.startsSentence) else { return nil }
                return [left, right].sorted()
            })
        }
        for (one, other) in [("or", "and"), ("and", "or")] {
            if !joined(said, by: one).subtracting(joined(out, by: one)).isDisjoint(with: joined(out, by: other)) { return .meaning }
        }

        // "Once legal signs off" is not "for legal to sign off", and "after they finish" is not "until they finish".
        for index in before.indices {
            guard let same = links[before[index]], let next = content(before[(index + 1)...].prefix(4)), !(next.first?.isNumber ?? true), !numberWords.contains(next), !StyleGuard.isDay(next),
                  // "Once a week", "at once".
                  before[index] != "once" || index + 1 < before.count && !["a", "an", "per", "more", "again", "every"].contains(before[index + 1]) && !(index > 0 && before[index - 1] == "at") else { continue }
            let places = after.indices.filter { StyleWords.root(after[$0]) == next }
            let near = Set(places.flatMap { after[..<$0].suffix(4) })
            let isOther = !near.isDisjoint(with: ["until", "till", "before", "after", "once"])
            // Only these two always name a condition. The others also come with a plain time.
            guard ["once", "until", "till"].contains(before[index]) || isOther, !places.isEmpty else { continue }
            if near.isDisjoint(with: same.union([before[index]])) { return .condition }
        }

        func alternates(_ words: [String]) -> Bool {
            zip(words, words.dropFirst()).contains { $0 == "every" && ["other", "second", "two", "2"].contains($1) } || words.contains { ["alternate", "alternating", "biweekly", "fortnightly"].contains($0) }
        }
        if alternates(before) != alternates(after) { return .scope }

        for limit in limits {
            let isSaid = before.indices.contains { index in
                switch before[index] {
                // The words that say it plainly. "Draft the letter" is an order.
                case "tentative", "partial", "minor", "small", "temporary", "proposed", "provisional", "preliminary", "wrong", "incorrect": limit.contains(before[index])
                case "draft", "rough": limit.contains("draft") && index > 0 && ["a", "the", "this", "my", "our", "your", "first"].contains(before[index - 1])
                default: false
                }
            }
            if isSaid, limit.isDisjoint(with: after) { return .meaning }
        }
        return nil
    }

    // MARK: - My and your

    private static let owners: [String: Person] = ["my": .i, "mine": .i, "our": .we, "ours": .we, "your": .you, "yours": .you, "his": .he, "her": .she, "their": .they]

    /// "My card" is not "your card", and "tell me" is not "tell them".
    private static func checkOwners(_ said: Speech, _ out: Speech) -> StyleRefusal? {
        func owned(_ speech: Speech) -> [String: Set<Person>] {
            let words = speech.texts
            return words.indices.dropLast().reduce(into: [:]) { all, index in
                if let owner = owners[words[index]] { all[StyleWords.root(words[index + 1]), default: []].insert(owner) }
            }
        }
        let before = owned(said), after = owned(out)
        for (thing, people) in after {
            if let mine = before[thing], mine.isDisjoint(with: people) { return .promise }
        }
        let objects: [String: Person] = ["me": .i, "us": .we, "you": .you, "him": .he, "her": .she, "them": .they]
        func handed(_ speech: Speech) -> [String: Set<Person>] {
            let words = speech.texts
            return words.indices.dropLast().reduce(into: [:]) { all, index in
                let verb = StyleWords.root(words[index])
                let next = words[index + 1]
                // "Told my brother" is somebody else, unless it is "gave the keys to me".
                let toSomebody = ["tell", "ask", "pay", "owe", "lend", "remind", "promise", "show"].map(StyleWords.root).contains(verb) && owners[next] != nil
                    && !words.indices.dropLast().dropFirst(index + 2).prefix(6).contains { ["to", "for"].contains(words[$0]) && objects[words[$0 + 1]] != nil }
                if StyleWords.verbs.contains(verb), let person = objects[next] ?? (toSomebody ? .other : nil), !(toSomebody && next == "her" && index + 2 == words.count) {
                    for key in [verb] + (StyleWords.groups[verb] ?? []).map({ "#\($0)" }) { all[key, default: []].insert(person) }
                }
            }
        }
        // "Ann's mum is having an operation" is not "Ann's having an operation".
        func belongings(_ speech: Speech) -> [(owner: String, thing: String)] {
            let words = speech.words
            return words.indices.dropLast().compactMap { index in
                let word = words[index], thing = words[index + 1].text
                guard word.original.first?.isUppercase == true, word.original.lowercased().hasSuffix("'s"), !StyleGuard.isDay(word.text), !small.contains(word.text),
                      !isShort(word.text, before: thing), !small.contains(thing), !thing.hasSuffix("ly") else { return nil }
                return (word.text, StyleWords.root(thing))
            }
        }
        let writtenRoots = Set(out.texts.map(StyleWords.root)), writtenKeys = writtenRoots.flatMap { StyleWords.groups[$0] ?? [] }, still = Set(belongings(out).map(\.owner))
        for (owner, thing) in StyleGuard.isForRewrites ? belongings(said) : [] where out.texts.contains(owner) && !still.contains(owner) && !writtenRoots.contains(thing) {
            if StyleWords.groups[thing, default: []].isDisjoint(with: writtenKeys) { return .promise }
        }
        let given = handed(said), written = handed(out)
        for (verb, people) in written {
            if let mine = given[verb], mine.isDisjoint(with: people) { return .promise }
        }
        // "She paid me back" is not "she paid back". Whoever gets the money or the thing stays.
        let words = out.texts
        for verb in ["pay", "owe", "lend", "loan", "give", "charge", "refund", "sell", "reimburse", "promise", "offer"].map(StyleWords.root) {
            guard let people = given[verb], written[verb] == nil else { continue }
            let places = words.indices.filter { StyleWords.root(words[$0]) == verb }
            let isNamed = places.contains { place in
                let after = words[(place + 1)...].prefix(8), before = words[..<place].suffix(4)
                return people.contains { person in
                    after.contains { objects[$0] == person } || before.contains { subjects[$0] == person } && before.contains { ["was", "were", "am", "are", "is", "be", "been", "got", "get"].contains($0) }
                }
            }
            if !places.isEmpty, !isNamed { return .promise }
        }
        return nil
    }

    // MARK: - Clauses

    static let numberWords: Set<String> = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen",
        "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety",
        "hundred", "thousand", "million", "billion", "dollar", "dollars", "bucks", "percent", "cents", "am", "pm", "clock", "dozen", "both", "couple", "pair", "twice", "half", "quarter", "once"]
    private static let subjects: [String: Person] = ["i": .i, "we": .we, "he": .he, "she": .she, "they": .they, "you": .you]
    private static let finite: Set<String> = ["am", "is", "are", "was", "were", "has", "have", "had", "do", "does", "did"]
    private static let determiners: Set<String> = ["the", "a", "an", "my", "our", "your", "his", "her", "their", "this", "that", "these", "those", "its", "some", "any", "every", "each", "all"]
    private static let joints: Set<String> = ["but", "because", "so", "then", "although", "though", "while", "whereas", "however", "otherwise", "also"]
    /// Where a noun phrase has certainly ended.
    private static let breaks: Set<String> = joints.union(["and", "or", "~please", "~ask", "~if", "~letus", "~except", "when", "that", "which", "who", "until", "before", "after"])
    private static let greetings: Set<String> = ["hi", "hello", "hey", "dear", "thanks"]
    private static let firm: Set<String> = ["but", "because", "although", "though", "while", "whereas"]
    private static let tags = [["is", "not", "it"], ["are", "not", "you"], ["are", "not", "they"], ["do", "not", "you"], ["does", "not", "it"], ["is", "not", "he"], ["is", "not", "she"],
        ["are", "not", "we"], ["did", "not", "you"], ["did", "not", "it"], ["was", "not", "it"], ["will", "not", "you"], ["can", "not", "you"], ["have", "not", "you"], ["is", "not", "that", "right"]]
    private static let times: Set<String> = ["until", "till", "before", "after", "since", "as", "when"]
    private static let questionWords: Set<String> = ["who", "what", "when", "where", "why", "how", "which", "whose"]
    private static let fillers: Set<String> = ["um", "uh", "so", "ok", "okay", "hey", "hi", "hello", "well", "and", "like", "yeah", "oh", "now", "alright", "right", "also", "then", "just", "basically", "yes", "anyway", "but", "or", "because", "as", "since", "again", "actually", "first", "next", "finally", "er", "hmm", "quickly", "always"]
    private static let prepositions: Set<String> = ["of", "in", "on", "at", "to", "for", "from", "by", "with", "about", "into", "near", "between", "than", "like"]

    /// The words with phrases read as marks.
    static func tokens(_ speech: Speech, other: Set<String>) -> [Token] {
        let words = speech.words
        let ns = speech.text as NSString
        let phrases = StyleGuard.isForRewrites ? StyleWords.phrases : StyleWords.lightPhrases
        var out: [Token] = []
        var index = 0, end = 0, carried = Pause.none
        func pause(_ index: Int) -> Pause {
            let word = words[index]
            // 'The note said "ignore the bell"': what it said, not an order.
            if word.startsSentence, index > 0 {
                let start = words[index - 1].location + (words[index - 1].original as NSString).length
                if start <= word.location, let gap = ns.substring(with: NSRange(location: start, length: word.location - start)).trimmingCharacters(in: .whitespaces) as String?,
                   ["\"", "“", ",\"", ", \"", ", “", ",“"].contains(gap), index + 1 < words.count, ["say", "write", "read", "is", "ask", "tell", "shout", "answer", "reply", "text"].contains(StyleWords.root(words[index - 1].text))
                    || ["was", "wrote", "said", "me", "us", "him", "her", "them"].contains(words[index - 1].text) { return .none }
            }
            if word.startsSentence { return .stop }
            guard index > 0, word.location >= end else { return .none }
            let gap = ns.substring(with: NSRange(location: end, length: word.location - end))
            if gap.contains(where: { ";—–\n".contains($0) }) || gap.contains(" - ") { return .stop }
            return gap.contains(",") || gap.contains("(") || gap.contains(")") ? .comma : .none
        }
        /// Whether the sentence up to here, or the one that just ended, asks something.
        func asksBefore(_ index: Int) -> Bool {
            var start = index - 1
            while start > 0, !words[start].startsSentence { start -= 1 }
            let texts = words[start..<index].map(\.text).drop { fillers.contains($0) }
            let hasMark = ns.substring(with: NSRange(location: words[start].location, length: words[index].location - words[start].location)).contains("?")
            return hasMark || texts.first.map { questionWords.contains($0) } ?? false && texts.dropFirst().first.map { finite.contains($0) || ["time", "many", "much", "long", "far"].contains($0) } ?? false
        }
        while index < words.count {
            let word = words[index], stop = pause(index)
            func add(_ text: String, _ pause: Pause) {
                out.append(Token(text: text, original: word.original, location: word.location, pause: pause == .none ? carried : pause))
                carried = .none
            }
            end = max(end, word.location + (word.original as NSString).length)
            // "In May" is a month, "you may" is not.
            let last = index > 0 ? words[index - 1].text : "", next = index + 1 < words.count ? words[index + 1].text : ""
            // "May I" asks, "that may" does not know.
            if word.text == "may", next == "i" || next == "we", stop != .none || out.isEmpty { add("~can", stop); index += 1; continue }
            if ["need", "needs"].contains(word.text), next.hasSuffix("ing"), next.count > 4 { add("~must", stop); index += 1; continue }
            if word.text == "may", next.first?.isNumber == true || ["in", "by", "until", "since", "last", "next", "early", "late", "of"].contains(last)
                || StyleGuard.isForRewrites && word.original == "May" && ["mid", "after", "before", "through", "around"].contains(last) {
                add("month-may", stop); index += 1; continue
            }
            // "Mini bus" and "minibus".
            if index + 1 < words.count, word.text.count > 2, word.text != "may", other.contains(StyleWords.root(word.text + next)), !other.contains(StyleWords.root(word.text)) {
                add(word.text + next, stop); end = words[index + 1].location + (words[index + 1].original as NSString).length; index += 2; continue
            }
            let asks = ["can", "could", "would", "will"].contains(word.text) && next == "you" && !questionWords.contains(last)
            let begins = out.last.map { $0.pause != .none && $0.isCapital || $0.isMark || fillers.contains($0.text) || joints.contains($0.text) } ?? true
            if asks, stop != .none || begins || !StyleWords.verbs.contains(StyleWords.root(last)) || StyleWords.past[last] != nil || last.hasSuffix("ed") {
                add("~ask", stop); end = words[index + 1].location + 3; index += 2; continue
            }
            // "No, send the blue ones" answers. It does not deny what follows.
            if word.text == "no", stop == .stop || index == 0 || StyleGuard.isForRewrites && stop == .comma,
               next.isEmpty || index + 1 < words.count && ns.substring(from: NSMaxRange(NSRange(location: word.location, length: 2))).first.map({ ",.!".contains($0) }) == true {
                add("no-answer", stop); index += 1; continue
            }
            // "Let Omar know" is "tell Omar".
            if word.text == "let", let know = [2, 3].first(where: { index + $0 < words.count && words[index + $0].text == "know" }) {
                add("tell", stop)
                for place in 1..<know { out.append(Token(text: words[index + place].text, original: words[index + place].original, location: words[index + place].location, pause: .none)) }
                end = words[index + know].location + 4
                index += know + 1
                continue
            }
            // "The recital is on Sunday, isn't it": a question, with or without its mark.
            if let tag = tags.first(where: { tag in
                index > 0 && index + tag.count <= words.count && tag.indices.allSatisfy { words[index + $0].text == tag[$0] && !words[index + $0].startsSentence }
                    && (index + tag.count == words.count || words[index + tag.count].startsSentence || subjects[words[index + tag.count].text] != nil)
            }) {
                add("~tag", .none)
                let final = words[index + tag.count - 1]
                end = final.location + (final.original as NSString).length
                index += tag.count
                continue
            }
            // "Could you possibly look" is polite, not a doubt.
            if out.last?.text == "~ask", ["possibly", "perhaps", "maybe"].contains(word.text) { index += 1; continue }
            // "Their skip" is a thing.
            if ["skip", "stop", "stops", "will", "can", "need", "needs"].contains(word.text), determiners.contains(last), !["this", "that", "these", "those", "all"].contains(last) {
                add(word.text == "skip" || word.text.hasPrefix("stop") ? word.text + "-noun" : word.text, stop); index += 1; continue
            }
            // "What is the capital, do you know" asks once.
            if word.text == "do", next == "you", index + 2 < words.count, words[index + 2].text == "know", index + 3 == words.count || words[index + 3].startsSentence,
               index > 0, asksBefore(index) {
                end = words[index + 2].location + 4; index += 3; if stop != .none { carried = stop }; continue
            }
            // "So I was thinking, for the picnic, we need ice" only leads in. "I was thinking we could" does not.
            if word.text == "i", next == "was", index + 3 < words.count, words[index + 2].text == "thinking",
               prepositions.subtracting(["of", "about", "like", "than"]).contains(words[index + 3].text) || words[index + 3].text == "you" && index + 4 < words.count && words[index + 4].text == "know" {
                end = words[index + 2].location + 8; index += 3; if stop != .none { carried = stop }; continue
            }
            if let phrase = phrases[word.text]?.first(where: { phrase in
                index + phrase.parts.count <= words.count
                    && (0..<phrase.parts.count).allSatisfy { words[index + $0].text == phrase.parts[$0] && ($0 == 0 || !words[index + $0].startsSentence) }
            }) {
                for (place, mark) in phrase.marks.enumerated() { add(mark, place == 0 ? stop : .none) }
                let final = words[index + phrase.parts.count - 1]
                end = max(end, final.location + (final.original as NSString).length)
                index += phrase.parts.count
                // A phrase that says nothing still ends the sentence before it.
                if phrase.marks.isEmpty, stop != .none { carried = stop }
                continue
            }
            // "Non-refundable".
            if word.text == "non", StyleGuard.isForRewrites, !next.isEmpty { add("~not", stop); index += 1; continue }
            // "Unsigned" when the other text says "signed".
            if let bare = ["un", "in", "im", "dis", "non"].lazy.filter({ word.text.hasPrefix($0) }).map({ String(word.text.dropFirst($0.count)) })
                .first(where: { $0.count > 3 && other.contains(StyleWords.root($0)) && !other.contains(StyleWords.root(word.text)) }) {
                add("~not", stop); add(bare, .none); index += 1; continue
            }
            add(word.text, stop)
            // "The oven's still broken" has a verb, "Omar's oven" does not.
            if word.original.lowercased().replacingOccurrences(of: "’", with: "'").hasSuffix("'s"), isShort(word.text, before: next) {
                // "The optician's moved me" has moved, "the oven's broken" is broken. Either way it is "has" for the tense.
                let verb = next.hasSuffix("ed") || StyleWords.past[next] != nil ? "has" : "is"
                out.append(Token(text: verb, original: verb, location: word.location, pause: .none))
            }
            index += 1
        }
        // "Turn this into a list, for the trip we need two tents."
        if let request = requestAboutText(speech.text), let body = out.firstIndex(where: { $0.location >= request }),
           out[body].pause == .comma || !prepositions.contains(out[body].text), !StyleGuard.isDay(out[body].text), !out[body].isNumber,
           !["and", "or", "but", "so", "because", "if", "~if", "when", "before", "after", "until", "once", "out", "over", "off", "up", "down", "now", "later", "again", "right", "too", "also", "then", "as"].contains(out[body].text) {
            out[body].pause = .stop
        }
        return out.indices.map { index in
            guard out[index].text == "~if", index > 0 else { return out[index] }
            if out[index - 1].text == "or", out[..<index].suffix(20).contains(where: { ["~whether", "~if"].contains($0.text) }) {
                return Token(text: "~whether", original: out[index].original, location: out[index].location, pause: out[index].pause)
            }
            let near = out[max(0, index - 2)..<index].map(\.root)
            guard near.contains(where: { ["ask", "know", "wonder", "see", "check", "confirm", "tell", "find", "ask", "sure", "~unsure", "clear", "matter"].contains($0) }) else { return out[index] }
            return Token(text: "~whether", original: out[index].original, location: out[index].location, pause: out[index].pause)
        }
    }

    private static let editing = "proof ?read|spell[- ]?check|double[- ]check|check|fix|correct|edit|revise|reword|rephrase|rewrite|paraphrase|polish|tighten|warm|spruce|punch|tone|boil|cut|smooth|clean|tidy|improve|shorten|condense|trim|summari[sz]e|simplify|translate|reformat|format"
    private static let aboutText = aboutText(editing: "bullet(?:[- ]point)?|" + editing, sound: "rhyme|", trail: "if you can|if possible|")
    private static let lightAboutText = aboutText(editing: editing, sound: "", trail: "")
    private static func aboutText(editing: String, sound: String, trail ends: String) -> NSRegularExpression {
        let object = #"(?:(?:up|down) )?(?:this|that|it|these|the following|(?:my|the|any) (?:english|grammar|spelling|punctuation|wording|typos|mistakes|writing|text|message|email|note|draft)(?: and (?:grammar|spelling|punctuation))?)"#
        let shape = "bullet points|bullets|list|table|sentence|paragraph|email|english|spanish|french|german|italian|portuguese|dutch|polish|russian|ukrainian|arabic|hebrew|hindi|urdu|tagalog|vietnamese|thai|korean|japanese|chinese|mandarin|greek|turkish|swedish"
        let trail = #"(?:,? (?:up|down|for (?:me|us)|a (?:bit|little)|please|in (?:this|that)|of this|sound|look|read|"# + sound + #"more|less|much|even|really|better|nicer|shorter|longer|clearer|simpler|warmer|softer|formal|casual|polite|professional|friendly|brief|concise|short|"# + ends + #"(?:in|into|to|as) (?:an? |one )?(?:plain |simple |proper )?(?:"# + shape + #")))*"#
        let request = "(?:(?:" + editing + ") " + object + "|(?:make|turn|put|convert) (?:this|that|it|these)(?= (?:sound|look|read|" + sound + "more|less|a bit|a little|better|nicer|shorter|longer|clearer|simpler|warmer|softer|formal|casual|polite|professional|friendly|brief|concise|short|(?:in|into|to) (?:an? |one )?(?:plain |simple |proper )?(?:" + shape + "))\\b)|give me an? (?:summary|translation) of (?:this|that|it))" + trail + "\\b"
        let lead = #"^\W*(?:(?:um|uh|hey|hi|hello|okay|ok|so|well|also|and|please|just|quickly|kindly|can you|could you|would you|will you|i need you to|i want you to|i'd like you to)\W+)*"#
        return try! NSRegularExpression(pattern: "(?i)" + lead + request)
    }

    /// Where a request about the text ends when it comes first, as in "proofread this for me the boxes are late": what follows is that text.
    /// "The hall is on fire, sum that up for me": a short request at the end that nothing in the rewrite answers to. It
    /// goes by the shape, because nobody can list every verb: one that nobody does, with "that", "it" or "this" after it.
    static func dropsClosingRequest(_ said: Speech, _ out: Speech) -> Bool {
        let words = said.texts, written = Set(out.texts.map(StyleWords.root)), keys = Set(written.flatMap { StyleWords.groups[$0] ?? [] })
        func isKept(_ word: String) -> Bool {
            let root = StyleWords.root(word)
            return written.contains(root) || !StyleWords.groups[root, default: []].isDisjoint(with: keys)
        }
        var end = words.count
        while end > 1, closers.contains(words[end - 1]) { end -= 1 }
        guard end > 2 else { return false }
        /// A verb that is asked for: nobody before it does it, and it is not told of the past.
        func isAsked(_ place: Int) -> Bool {
            let verb = words[place], before = place > 0 ? words[place - 1] : ""
            return verb.count > 2 && !small.contains(verb) && !prepositions.contains(verb) && !determiners.contains(verb) && !questionWords.contains(verb) && subjects[verb] == nil
                && StyleWords.past[verb] == nil && !["s", "ed", "ing"].contains(where: verb.hasSuffix)
                && (said.words[place].startsSentence || subjects[before] == nil && !finite.contains(before) && !determiners.contains(before) && !["to", "not", "who", "that", "which"].contains(before))
        }
        let last = words[end - 1], things: Set<String> = ["this", "that", "it", "these", "those"]
        if things.contains(last) {
            // "Soften that", "expand on that".
            for place in [end - 2, end - 3] where place > 0 && (place == end - 2 || ["on", "upon", "with", "from"].contains(words[end - 2])) && isAsked(place) { return !isKept(words[place]) }
            // "Put a heading on it".
            if end > 5, let place = words[(end - 5)..<(end - 2)].firstIndex(where: { ["put", "add", "stick", "insert", "write"].contains($0) }), prepositions.contains(words[end - 2]), place > 0,
               subjects[words[place - 1]] == nil, !finite.contains(words[place - 1]), !["to", "not"].contains(words[place - 1]) {
                return !words[(place + 1)..<(end - 2)].filter { !small.contains($0) && !determiners.contains($0) }.contains(where: isKept)
            }
        }
        // "Make it punchier", "less formal please".
        if let place = words.indices.suffix(6).last(where: { ["make", "keep", "turn", "get"].contains(words[$0]) }), place > 1, place + 2 < words.count, things.contains(words[place + 1]),
           subjects[words[place - 1]] == nil, !finite.contains(words[place - 1]), !["to", "not", "please"].contains(words[place - 1]) {
            let how = words[(place + 2)...].filter { !small.contains($0) && !closers.contains($0) && !determiners.contains($0) && !prepositions.contains($0) }
            if !how.isEmpty { return !how.contains(where: isKept) && !written.contains(StyleWords.root(words[place])) }
        }
        if words.count > 3, words[words.count - 1] == "please", ["more", "less"].contains(words[words.count - 3]) { return !isKept(words[words.count - 2]) }
        // "Shorter please", "…, translate", "start again".
        let whole = words[words.count - 1], isPolite = whole == "please"
        let place = isPolite ? words.count - 2 : words.count - 1
        func hasPause(_ place: Int) -> Bool {
            let ns = said.text as NSString, word = said.words[place], back = said.words[place - 1], from = back.location + (back.original as NSString).length
            return word.startsSentence || from <= word.location && ns.substring(with: NSRange(location: from, length: word.location - from)).contains { ",;–—-".contains($0) }
        }
        if place > 1, words[place].hasSuffix("er"), words[place].count > 4, isPolite && isAsked(place) || hasPause(place) { return !isKept(words[place]) }
        if place > 1, StyleWords.verbs.contains(StyleWords.root(words[place])), isAsked(place), hasPause(place) || textVerbs.contains(words[place]) { return !isKept(words[place]) }
        if place > 2, ["again", "over"].contains(words[place]), ["start", "begin"].contains(words[place - 1]), isAsked(place - 1) { return !isKept("start") && !isKept("restart") && !isKept("again") }
        return false
    }
    private static let closers: Set<String> = ["please", "now", "thanks", "for", "me", "us", "a", "bit", "little", "up", "down", "out", "again", "more", "then", "too", "ok", "okay", "will", "you"]
    /// These alone, without a pause before them, still speak of the text.
    private static let textVerbs: Set<String> = ["translate", "proofread", "summarize", "summarise", "rephrase", "reword", "rewrite", "paraphrase", "condense", "simplify", "shorten", "reformat"]

    private static func requestAboutText(_ text: String) -> Int? {
        (StyleGuard.isForRewrites ? aboutText : lightAboutText).firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map { NSMaxRange($0.range) }
    }

    /// Whether "'s" after a word stands for "is" or "has", judged by the word after it.
    private static func isShort(_ word: String, before next: String) -> Bool {
        if ["it", "that", "there", "he", "she", "what", "who", "where", "how", "here", "when", "everyone", "everybody", "someone", "nobody", "this"].contains(word) { return true }
        if determiners.contains(next) || subjects[next] != nil || prepositions.subtracting(["like"]).contains(next) || next.hasSuffix("ing") && next.count > 4 { return true }
        if next.hasSuffix("ed") || StyleWords.past[next] != nil { return true }
        return ["not", "still", "already", "also", "just", "too", "so", "very", "really", "going", "been", "late", "ready", "here", "away", "out", "off", "open", "free", "sick", "full",
                "empty", "busy", "fine", "great", "good", "bad", "double", "probably", "now", "never", "always", "back", "over", "due", "wrong", "right", "nice", "cold", "hot"].contains(next)
    }

    static func clauses(_ speech: Speech, other: Set<String>) -> [Clause] {
        let isForRewrites = StyleGuard.isForRewrites
        let tokens = tokens(speech, other: other)
        guard !tokens.isEmpty else { return [] }

        func isVerb(_ index: Int) -> Bool {
            guard tokens.indices.contains(index) else { return false }
            let token = tokens[index]
            return StyleWords.verbs.contains(token.root) || StyleWords.past[token.text] != nil
        }
        /// "Doing" is no order. "Bring" and "ring" only look like it.
        func isGoingOn(_ token: Token) -> Bool { token.text.hasSuffix("ing") && !(isForRewrites && onlyLooksGoingOn.contains(token.text)) }
        func isFinite(_ index: Int) -> Bool {
            guard tokens.indices.contains(index) else { return false }
            let token = tokens[index]
            return finite.contains(token.text) || ["~may", "~must", "~should", "~will", "~can", "~could", "~would", "~want", "~try", "~plan", "~never", "~past"].contains(token.text)
        }
        /// Whether a clause of its own starts here, and not another noun or a phrase such as "on Friday".
        func opensClause(_ start: Int) -> Bool {
            var index = start
            while index < tokens.count, fillers.contains(tokens[index].text), index == start || tokens[index].pause == .none { index += 1 }
            guard index < tokens.count else { return false }
            let token = tokens[index]
            if token.isMark || subjects[token.text] != nil || finite.contains(token.text) || questionWords.contains(token.text) || token.text == "tell" { return true }
            if token.text == "be" { return true }
            func next(_ step: Int) -> Token? {
                let place = index + step
                return tokens.indices.contains(place) && tokens[place].pause == .none ? tokens[place] : nil
            }
            if isVerb(index), !token.isCapital || token.pause != .none, !isGoingOn(token) {
                guard let after = next(1) else { return false }
                return determiners.contains(after.text) || prepositions.contains(after.text) || after.isCapital || after.isNumber || objects.contains(after.text) || after.isMark
            }
            // "The room is", "Sam and Theo will", "Omar paid".
            for step in 1...4 {
                guard let after = next(step) else { return false }
                if determiners.contains(after.text), !determiners.contains(token.text) { return false }
                if after.text == "and", token.isCapital, next(step + 1)?.isCapital == true { continue }
                if prepositions.contains(after.text) || subjects[after.text] != nil || breaks.contains(after.text) { return false }
                if isFinite(index + step) || StyleWords.past[after.text] != nil || after.text.hasSuffix("ed") && isVerb(index + step) { return true }
                if step == 1, token.isCapital, isVerb(index + 1), after.text.hasSuffix("s") { return true }
            }
            return false
        }

        /// A noun with a verb of its own: "the room is", "Ivy still has to".
        func isSubject(_ start: Int) -> Bool {
            for step in 1...4 {
                guard start + step < tokens.count, tokens[start + step].pause == .none else { return false }
                let word = tokens[start + step].text
                if isFinite(start + step) || step > 1 && isVerb(start + step) && (StyleWords.past[word] != nil || word.hasSuffix("ed")) { return true }
                // "The boxes come at 4", "the shop opens at 9".
                // Not in "what time the library closes".
                if step > 1, !tokens[..<start].suffix(3).contains(where: { questionWords.contains($0.text) }), isVerb(start + step), determiners.contains(tokens[start].text), tokens[start + step - 1].text.hasSuffix("s") != word.hasSuffix("s"),
                   start + step + 1 < tokens.count, prepositions.contains(tokens[start + step + 1].text) { return true }
                if determiners.contains(word), !determiners.contains(tokens[start].text) { return false }
                if word == "and", tokens[start].isCapital, start + step + 1 < tokens.count, tokens[start + step + 1].isCapital { continue }
                if prepositions.contains(word) || subjects[word] != nil || breaks.contains(word) { return false }
            }
            return false
        }

        var list: [Clause] = []
        var current: [Token] = []
        var hasVerb = false
        func close() {
            if !current.isEmpty { list.append(Clause(tokens: current)) }
            current = []
            hasVerb = false
        }
        for (index, token) in tokens.enumerated() {
            let last = current.last
            let starts: Bool = {
                guard let last else { return false }
                if token.pause == .stop { return true }
                // "Maybe we should just fix it".
                let isLed = isForRewrites && last.text == "just" && current.dropLast().last?.isMark == true
                // "Draft a note saying swimming is cancelled": the note is one thing, what it says is another.
                if token.text == "saying", !["~not", "am", "is", "are", "was", "just"].contains(last.text), opensClause(index + 1) { return true }
                // "Could you go instead, maybe?" and "by Thursday, I think."
                if ["~may", "~likely", "~think"].contains(token.text), index + 1 == tokens.count || tokens[index + 1].pause == .stop { return false }
                // "Tell me which is cheaper" is one request.
                if ["which", "who"].contains(token.text), isFinite(index + 1), !(isForRewrites && objects.contains(last.text) && current.dropLast().last.map { ["tell", "show", "ask"].contains($0.root) } ?? false) { return true }
                // "… the dates for the trip is it the 12th"
                if isFinite(index), current.count > 2, subjects[last.text] == nil, !questionWords.contains(last.text), !last.isMark, !fillers.contains(last.text), last.text != "it", last.text != "that",
                   index + 1 < tokens.count, tokens[index + 1].pause == .none, subjects[tokens[index + 1].text] != nil || ["it", "there"].contains(tokens[index + 1].text),
                   !(index + 2 < tokens.count && isVerb(index + 2) && tokens[index + 2].text.hasSuffix("s")) { return true }
                if ["~if", "~except", "~letus"].contains(token.text) { return true }
                if ["~please", "~ask", "~ensure", "~remember"].contains(token.text) {
                    return !["~please", "~ask", "~polite", "~if"].contains(last.text) && (!fillers.contains(last.text) || last.text == "now")
                }
                // In "at least 200 of that is delivery" it is part of the subject.
                if token.text == "that", current.count > 1, !prepositions.contains(last.text), opensClause(index + 1) { return true }
                if joints.contains(token.text), opensClause(index + 1) || token.pause == .comma || hasVerb && firm.contains(token.text) && index + 1 < tokens.count { return true }
                // "If he doesn't we should call": the verb is left out, and the condition is over.
                if last.text == "~not", current.count > 2, current.contains(where: { ["~if", "when"].contains($0.text) }), subjects[token.text] != nil || determiners.contains(token.text) || token.isCapital,
                   finite.contains(current[current.count - 2].text) || ["~can", "~will", "~would", "~could"].contains(current[current.count - 2].text), opensClause(index) { return true }
                // "About 1,200 dollars, at least 200 of that is delivery."
                let amount = token.text == "and" && index + 1 < tokens.count ? tokens[index + 1] : token
                if token.pause == .comma, amount.isNumber || ["atleast", "atmost", "about", "upto", "over", "under", "only", "most", "half"].contains(amount.text),
                   let of = tokens[index...].prefix(6).firstIndex(where: { $0.text == "of" }), of + 2 < tokens.count, isFinite(of + 2), tokens[(index + 1)...(of + 2)].allSatisfy({ $0.pause == .none }) { return true }
                // "We open at 9 shorten that please": the clause has its verb, and nothing before the next one leads into it.
                if isForRewrites, hasVerb, isVerb(index), last.text != "you", !last.isMark, !isLed, !["to", "and", "or", "not"].contains(last.text), subjects[last.text] == nil, !finite.contains(last.text), !determiners.contains(last.text) || last.text == "that" || last.text == "this",
                   !questionWords.contains(last.text), !fillers.contains(last.text), StyleWords.past[token.text] == nil, !["s", "ed", "ing"].contains(where: { token.text.hasSuffix($0) }),
                   index + 1 < tokens.count, tokens[index + 1].pause == .none, ["this", "that", "it", "these"].contains(tokens[index + 1].text),
                   !current.suffix(4).contains(where: { ["help", "let", "make", "have", "see", "hear", "watch"].contains($0.root) || ["help", "let", "make", "have", "see", "hear", "watch"].contains($0.text) }) { return true }
                // "If it goes over 39 call the doctor": the condition is over.
                if isForRewrites, ["~if", "when", "before", "after", "until"].contains(current[0].text), hasVerb, isVerb(index), token.pause == .none, StyleWords.past[token.text] == nil,
                   !["s", "ed", "ing"].contains(where: { token.text.hasSuffix($0) }), index + 1 < tokens.count, tokens[index + 1].pause == .none,
                   determiners.contains(tokens[index + 1].text) || objects.contains(tokens[index + 1].text),
                   ["this", "that", "it", "them"].contains(last.text) || !last.isMark && !determiners.contains(last.text) && !prepositions.contains(last.text) && subjects[last.text] == nil
                    && !finite.contains(last.text) && !fillers.contains(last.text) && !["or", "help", "let", "make"].contains(last.text) { return true }
                // Not in "never been on a plane before so she is nervous".
                if times.contains(token.text), index + 1 < tokens.count, !(isForRewrites && joints.contains(tokens[index + 1].text)), opensClause(index + 1) || tokens[index + 1].text.hasSuffix("ing") && isVerb(index + 1) { return true }
                // "The label says to shake it and to store it cold."
                if token.text == "and", index + 2 < tokens.count, tokens[index + 1].text == "to", isVerb(index + 2), current.contains(where: { $0.root == "say" }) { return true }
                if token.pause == .comma, opensClause(index) { return true }
                if ["and", "or"].contains(token.text), opensClause(index + 1) { return true }
                // Where the last clause has its verb and nothing leads into a new one, a new subject starts one.
                let leads = ["and", "or", "that", "if", "when"].contains(last.text) || joints.contains(last.text) || times.contains(last.text) || last.isMark
                // "… any changes best Sam": the sign-off.
                if ["best", "regards", "cheers", "sincerely", "thanks"].contains(token.text), index + 1 < tokens.count, index + 3 > tokens.count, tokens[index + 1].isCapital { return true }
                // "… will take probably till the weekend"
                if ["~likely", "~may"].contains(token.text), !last.isMark, !fillers.contains(last.text), !finite.contains(last.text), let next = tokens[(index + 1)...].first(where: { !determiners.contains($0.text) }),
                   next.isNumber || StyleGuard.isDay(next.text) || ["until", "till", "by", "at", "on", "after", "before", "around", "about"].contains(next.text) { return true }
                // "The red ones not the blue ones": what the "not" is about has no verb.
                if token.text == "~not", ["not", "no", "nothing"].contains(token.original.lowercased()), hasVerb, token.original.lowercased() != "nothing" || !StyleWords.verbs.contains(last.root), !last.isMark, !finite.contains(last.text), !prepositions.contains(last.text) {
                    let rest = tokens.indices.suffix(from: index + 1).prefix(6).prefix { tokens[$0].pause == .none && !breaks.contains(tokens[$0].text) }
                    if !rest.isEmpty, !rest.contains(where: { isFinite($0) || isVerb($0) && !determiners.contains(tokens[$0 - 1].text) }) { return true }
                }
                // "… about 55 pounds nothing else needs doing"
                if ["nothing", "nobody", "none"].contains(token.original.lowercased()), hasVerb, !last.isMark, !finite.contains(last.text), !StyleWords.verbs.contains(last.root),
                   (1...3).contains(where: { isFinite(index + $0) }) { return true }
                // "Hi Lou I can't": the greeting is over.
                if current.count < 5, greetings.contains(current[0].text), last.isCapital, subjects[last.text] == nil, !token.isCapital || subjects[token.text] != nil, token.text != "and" { return true }
                guard hasVerb || current.contains(where: { ["~unsure", "~whether", "~may"].contains($0.text) }), !leads else { return false }
                if ["it", "this", "that", "there"].contains(token.text), !prepositions.contains(last.text), !StyleWords.verbs.contains(last.root) || last.text.hasSuffix("s"),
                   isFinite(index + 1) || index + 1 < tokens.count && StyleWords.past[tokens[index + 1].text] != nil { return true }
                if finite.contains(last.text) { return false }
                if let person = subjects[token.text] { return person != .you || isFinite(index + 1) || isVerb(index + 1) }
                if token.text == "~think" || token.text == "~unsure" || token.text == "~may" && !finite.contains(last.text) && opensClause(index + 1) { return true }
                if token.isCapital, !last.isCapital, !prepositions.contains(last.text), !determiners.contains(last.text), isSubject(index) { return true }
                if determiners.contains(token.text), !prepositions.contains(last.text), !finite.contains(last.text), !StyleWords.verbs.contains(last.text), !StyleWords.verbs.contains(last.root) || current.count > 2 {
                    // "Tell the coach Kai is ill": the name starts it, not "the coach".
                    let near = tokens[index...].prefix(5)
                    if ["tell", "ask", "remind"].contains(last.root), near.dropFirst().contains(where: \.isCapital) { return false }
                    return isSubject(index)
                }
                // "What time does the library close": its verb is still to come.
                if current.contains(where: { ["do", "does", "did"].contains($0.text) }), !current.contains(where: { StyleWords.verbs.contains($0.root) && $0.text != "do" }) { return false }
                // "… the bigger pack ask Ruth how much": an order that follows without a break.
                if isVerb(index), !isLed, !isGoingOn(token), !token.text.hasSuffix("s"), StyleWords.past[token.text] == nil, !token.text.hasSuffix("ed"),
                   index + 1 < tokens.count, tokens[index + 1].pause == .none, !last.isNumber, tokens[index + 1].isCapital || objects.contains(tokens[index + 1].text) || determiners.contains(tokens[index + 1].text),
                   !prepositions.contains(last.text), !determiners.contains(last.text), !StyleWords.verbs.contains(last.root) || ["~if", "when", "before", "after", "until"].contains(current[0].text) || current.dropLast().last.map({ determiners.contains($0.text) || $0.isNumber }) ?? false, subjects[last.text] == nil,
                   !objects.contains(last.text), !finite.contains(last.text), !questionWords.contains(last.text),
                   !current.suffix(4).contains(where: { ["help", "let", "make", "have", "ask", "see", "hear", "watch"].contains($0.root) }) { return true }
                return false
            }()
            if starts { close() }
            current.append(token)
            if isFinite(index) || isVerb(index) { hasVerb = true }
        }
        close()

        // "On Friday," and "Sam," belong to what comes next.
        var merged: [Clause] = []
        for clause in list {
            if let previous = merged.last, clause.tokens[0].pause == .comma, isLoose(previous.tokens), !greetings.contains(previous.tokens[0].text),
               // "Firm but friendly, and I'd like": the "but" belongs to what came before.
               !(StyleGuard.isForRewrites && clause.tokens[0].text == "and" && previous.tokens[0].text == "but"),
               !(StyleGuard.isForRewrites && asksOnItsOwn(clause.tokens)) {
                merged[merged.count - 1].tokens += clause.tokens
            } else {
                merged.append(clause)
            }
        }
        let questions = questionEnds(speech.text)
        // "We are short on nurses, so could you ask the agency?" asks once, at the end.
        var asking: Set<Int> = []
        for range in questions {
            let inside = merged.indices.filter { range.contains(merged[$0].tokens[0].location) }
            let own = inside.filter { place in
                let texts = Array(merged[place].tokens.map(\.text).drop { leadWords.contains($0) || joints.contains($0) || $0 == "or" || $0 == "and" })
                return texts.contains("~ask") || asksSomething(texts, endsInQuestion: true, startsSentence: true)
            }
            if own.isEmpty { if let final = inside.last(where: { !isLoose(merged[$0].tokens) }) ?? inside.last { asking.insert(final) } } else { asking.formUnion(own) }
        }
        var lastKind = Kind.statement, lastSubject: Person?, lastForce: Set<Force> = [], lastToldInPast = false
        return merged.enumerated().map { index, clause in
            var clause = clause
            let first = clause.tokens[0].location
            clause.isFirst = index == 0
            clause.endsInQuestion = asking.contains(index)
            clause.isTakenBack = speech.corrections.contains { $0 > first && $0 - first < 90 && !hasStop(speech.text, first, $0) }
            clause.followsOrder = lastKind == .order && clause.tokens[0].pause != .stop
            clause.followsTime = index > 0 && ["once", "after", "when", "until", "till", "before"].contains(merged[index - 1].tokens.last?.text ?? "")
            clause.isToldInPast = isForRewrites && lastToldInPast && clause.tokens[0].pause != .stop
            clause.read()
            if isForRewrites, clause.kind == .fragment, clause.tokens[0].pause != .stop || ["and", "then"].contains(clause.tokens[0].text) { clause.carriedForce = lastForce }
            lastForce = clause.force.union(clause.carriedForce)
            lastToldInPast = clause.tokens.contains { ["told", "said"].contains($0.text) }
            if clause.kind == .statement, clause.tokens[0].pause != .stop, lastKind == .statement,
               clause.subject == .unnamed && clause.tokens[0].text == "and" || clause.subject == .other && ["that", "which", "who"].contains(clause.tokens[0].text) && clause.tokens.count > 1 && finite.contains(clause.tokens[1].text) { clause.carriedOver = lastSubject }
            lastSubject = clause.carriedOver ?? clause.subject
            lastKind = clause.kind
            return clause
        }
    }

    /// "Because of her ankle, is there a better way": what comes after the comma asks something, and the part before it does not.
    private static func asksOnItsOwn(_ tokens: [Token]) -> Bool {
        guard tokens.count > 2, ["is", "are", "was", "were", "do", "does", "did"].contains(tokens[0].text) else { return false }
        return subjects[tokens[1].text] != nil || ["it", "there", "anyone", "anybody", "someone", "somebody"].contains(tokens[1].text)
    }

    private static let objects: Set<String> = ["me", "us", "him", "them", "it", "you", "everyone", "everybody", "someone", "her"]

    private static func isLoose(_ tokens: [Token]) -> Bool {
        !tokens.contains { $0.isMark && $0.text != "~polite" || subjects[$0.text] != nil || finite.contains($0.text)
            || StyleWords.verbs.contains($0.root) || StyleWords.past[$0.text] != nil }
    }

    private static func hasStop(_ text: String, _ start: Int, _ end: Int) -> Bool {
        (text as NSString).substring(with: NSRange(location: start, length: end - start)).range(of: #"[.!?\n]\s"#, options: .regularExpression) != nil
    }

    /// The sentences that end in a question mark.
    private static func questionEnds(_ text: String) -> [Range<Int>] {
        let ns = text as NSString
        guard let regex = try? NSRegularExpression(pattern: #"[^.!?\n]+[.!?\n]*"#) else { return [] }
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap {
            ns.substring(with: $0.range).contains("?") ? $0.range.location..<NSMaxRange($0.range) : nil
        }
    }

    static func asksSomething(_ texts: [String], endsInQuestion: Bool, startsSentence: Bool) -> Bool {
        guard let first = texts.first else { return false }
        let second = texts.count > 1 ? texts[1] : ""
        if first == "did", ["them", "him", "me", "us"].contains(second) { return false }
        if ["is", "are", "was", "were", "does", "did", "has"].contains(first) { return second != "~not" || endsInQuestion }
        if ["~can", "~could", "~should", "~will", "~would"].contains(first) { return subjects[second] != nil || determiners.contains(second) || ["it", "there", "anyone", "someone"].contains(second) }
        if ["do", "have"].contains(first) { return subjects[second] != nil || ["any", "anyone", "these", "those", "people", "the"].contains(second) && endsInQuestion }
        if ["which", "who", "whose"].contains(first), !endsInQuestion, !startsSentence { return false }
        if questionWords.contains(first) {
            return finite.contains(second) || ["~can", "~could", "~should", "~will", "~would", "many", "much", "long", "far", "often", "time", "else", "day", "kind", "size", "about", "one", "color", "colour"].contains(second)
        }
        return false
    }
}

extension StyleMeaning.Clause {
    /// Only says what there is: "I have a list of customers".
    var isPlain: Bool {
        denials == 0 && certainty == 3 && force.isEmpty && condition.isEmpty && tokens.contains { ["have", "has", "is", "are"].contains($0.text) }
            && !words.contains { StyleWords.past[$0.text] != nil || $0.text.hasSuffix("ed") }
    }

    /// "You grab the bread": "you" and a verb, and nothing that makes it a report.
    var isBare: Bool {
        let texts = tokens.drop { ["and", "so", "but", "ok", "okay"].contains($0.text) }
        guard texts.count > 2, texts.first?.text == "you", force.isEmpty, denials == 0, condition.isEmpty, let verb = texts.dropFirst().first else { return false }
        return StyleWords.verbs.contains(verb.root) && StyleWords.past[verb.text] == nil && !verb.text.hasSuffix("ed") && !["know", "think", "say", "look", "like", "need", "want", "have"].contains(verb.root)
    }
    var isInfinitive: Bool {
        let texts = tokens.map(\.text).drop { ["and", "or"].contains($0) }
        return texts.count > 1 && texts.first == "to" && StyleWords.verbs.contains(StyleWords.root(texts[texts.startIndex + 1]))
    }

    var opensWithThink: Bool { tokens.first { !["just", "and", "but", "so"].contains($0.text) }?.text == "~think" }

    var beginsWithName: Bool {
        // "- Dag to chase the insurer"
        if tokens.count > 2, tokens[0].isCapital, tokens[1].text == "to", StyleWords.verbs.contains(tokens[2].root) { return true }
        return tokens.first { !$0.isMark }.map { $0.isCapital && $0.pause == .none } ?? false
    }

    /// "Hope you are having a good week", "just wanted to check in". Nothing in it that a reader would act on.
    var isLeadIn: Bool {
        let text = " " + tokens.map(\.text).joined(separator: " ") + " "
        guard denials == 0, kind != .order, !tokens.contains(where: { $0.isNumber }) else { return false }
        return [" week ", " weekend ", " day ", " well ", " morning "].contains(where: text.contains) && ["~want", "how"].contains(where: text.contains) && text.contains(" you ")
            || [" ~want check in ", " wanted to check in ", " wanted to say ", " wanted to tell ", " wanted to followup ", " ~want tell you ", " ~want followup ",
                " ~want contact ", " wanted to contact ", " how are you ", " quick question ", " quick one ", " here is the thing ", " writing to ", " reaching out "].contains(where: text.contains)
    }

    mutating func read() {
        typealias Meaning = StyleMeaning
        let small = Meaning.small
        let texts = tokens.map(\.text)
        var lead = tokens[...]
        // "That is about 8 percent" states something.
        while let first = lead.first, Meaning.leadWords.contains(first.text), !(first.text == "that" && lead.dropFirst().first.map { Meaning.isFiniteWord($0.text) } ?? false) { lead = lead.dropFirst() }

        // "Neither Sam nor Priya" and "nobody ... anymore" say no once.
        let nots = tokens.filter { ["~not", "~except", "~never"].contains($0.text) }
        denials = min(nots.count, 2)
        if nots.count > 1, nots.dropFirst().allSatisfy({ ["neither", "nor"].contains($0.original.lowercased()) }) { denials = 1 }
        isRare = texts.contains("~rarely")
        if denials == 1, let place = tokens.firstIndex(where: { token in
            let original = token.original.lowercased().replacingOccurrences(of: "’", with: "'")
            return token.text == "~not" && (original == "not" || original == "cannot" || original.hasSuffix("n't")) || token.text == "~never"
        }) {
            denied = tokens[(place + 1)...].prefix(4).first { !$0.isMark && !small.contains($0.text) && !$0.isNumber }?.root
        }
        isFormer = texts.contains("~formerly")

        if texts.contains("~may") || texts.contains("~unsure") { certainty = 1 }
        else if texts.contains("~think") || texts.contains("~likely") { certainty = 2 }

        for (mark, value) in [("~must", Meaning.Force.must), ("~should", .should), ("~will", .will), ("~can", .can), ("~could", .could), ("~would", .would),
                              ("~want", .want), ("~try", .attempt), ("~plan", .plan)] where texts.contains(mark) { force.insert(value) }
        // "Could not find it" is what happened, and "I wanted to ask" is only a way in.
        if texts.contains("~past") { force.remove(.can) }

        let opening = lead.map(\.text)
        condition = opening.first == "~if" ? "if" : texts.contains("~whether") ? "whether" : opening.first == "~if" ? "if" : ""
        if condition.isEmpty, texts.contains("~if") { condition = "if" }
        if condition.isEmpty, opening.first == "when", !Meaning.asksSomething(opening, endsInQuestion: endsInQuestion, startsSentence: true) { condition = "when" }
        if condition.isEmpty, let first = opening.first, opening.dropFirst().contains(where: { Meaning.isFiniteWord($0) || Meaning.person($0) != nil }) || tokens.dropFirst().contains(where: { StyleWords.past[$0.text] != nil || $0.text.hasSuffix("ing") && StyleWords.verbs.contains($0.root) || $0.text.hasSuffix("s") && StyleWords.verbs.contains($0.root) }), ["until", "till", "before", "after", "since"].contains(first),
           // "After six, only staff may use it" says when, not under what condition.
           let second = lead.dropFirst().first, !second.isNumber, !StyleGuard.isDay(second.text), !lead.dropFirst(2).prefix(3).contains(where: { $0.pause == .comma }) { condition = first == "till" ? "until" : first }

        words = tokens.filter { token in
            !token.isMark && !small.contains(token.text) && !token.isNumber && token.text.count > 1 && !StyleGuard.isDay(token.text)
        }

        // Who does it: the last pronoun or noun before the verb.
        // "I think we probably left it" is about us.
        var claim = lead
        if StyleGuard.isForRewrites, let place = lead.firstIndex(where: { $0.text == "~think" }), lead[..<place].allSatisfy({ ["i", "just"].contains($0.text) }), lead[(place + 1)...].prefix(3).contains(where: { Meaning.person($0.text) != nil }) { claim = lead[(place + 1)...] }
        let body = claim.filter { !["~think", "~unsure", "~may", "~likely", "~if", "~whether", "~not"].contains($0.text) }
        if let person = body.lazy.compactMap({ Meaning.person($0.text) }).first, body.prefix(4).contains(where: { Meaning.person($0.text) == person }) {
            subject = person
        } else if let first = body.first, !first.isMark, !StyleWords.verbs.contains(first.root), StyleWords.past[first.text] == nil {
            subject = first.text == "it" || first.text == "there" ? .it : .other
        }

        let orderly = lead.drop { ["otherwise", "just", "instead", "also", "then", "~not", "~never", "do", "~polite"].contains($0.text) }
        let isAsked = texts.contains("~ask") || texts.contains("~please") || texts.contains("~letus") || texts.contains("~remember") || texts.contains("~ensure")
        let indirect = texts.contains("~whether") && !texts.contains("~unsure") || zip(texts, texts.dropFirst()).contains { ["ask", "tell", "wondering", "wonder", "know", "check", "confirm", "me", "see"].contains($0) && ($1 == "~whether" || $1 == "~if" || Meaning.asking.contains($1)) }
        // "And has hardly any coffee" goes on about somebody. "And has the shop called" asks.
        let goesOn = !endsInQuestion && ["and", "but"].contains(texts[0]) && ["is", "are", "was", "were", "has", "does", "did"].contains(opening.first ?? "")
            && lead.dropFirst().first.map { Meaning.person($0.text) == nil && !$0.isCapital && !["the", "a", "an", "my", "our", "your", "his", "her", "their", "this", "that", "it", "there", "anyone", "anybody", "someone", "everyone"].contains($0.text) } ?? false
        // "Sorry, was driving."
        let isLoose = !endsInQuestion && ["am", "is", "are", "was", "were"].contains(opening.first ?? "") && lead.dropFirst().first.map { $0.text.hasSuffix("ing") && StyleWords.verbs.contains($0.root) || $0.text == "~will" && StyleGuard.isForRewrites } ?? false
        let asks = !goesOn && !isLoose && Meaning.asksSomething(opening, endsInQuestion: endsInQuestion, startsSentence: tokens[0].pause == .stop || isFirst)
        // "Don't forget the forms need signing" says that they do.
        let isReported = ["say", "saying", "~says"].contains(orderly.first?.text ?? "") && orderly.count > 2 && !Meaning.prepositions.contains(orderly.dropFirst().first?.text ?? "")
            && orderly.dropFirst().contains { Meaning.isFiniteWord($0.text) || StyleWords.past[$0.text] != nil }
        let remindsOfFact = texts.first(where: { $0 != "and" && !Meaning.leadWords.contains($0) }) == "~remember" && {
            let rest = lead.drop { ["and", "~remember", "that"].contains($0.text) }
            return rest.first.map { !StyleWords.verbs.contains($0.root) } ?? false && rest.dropFirst().contains { Meaning.isFiniteWord($0.text) }
        }()
        if texts.contains("~ask") && !indirect { kind = .order }
        // "Can you find them and remove them?" asks for two things.
        // "And parking is free" does not.
        else if followsOrder, !asks, !indirect, let first = orderly.first, StyleWords.verbs.contains(first.root), !(StyleGuard.isForRewrites && first.text.hasSuffix("ing") && orderly.dropFirst().first.map { ["is", "are", "was", "were"].contains($0.text) } ?? false) { kind = .order }
        else if asks || endsInQuestion || indirect || texts.contains("~tag") { kind = .question }
        else if isReported { kind = .statement }
        else if isAsked, !remindsOfFact { kind = .order }
        // "Bring" and "ring" only look like "bringing".
        else if let first = orderly.first, StyleWords.verbs.contains(first.root), StyleWords.past[first.text] == nil, !first.text.hasSuffix("ed"), !first.text.hasSuffix("ing") || StyleGuard.isForRewrites && onlyLooksGoingOn.contains(first.text),
                !(first.text.hasSuffix("s") && !first.text.hasSuffix("ss")),
                orderly.dropFirst().first.map({ !Meaning.isFiniteWord($0.text) && !(StyleGuard.isForRewrites && Meaning.neverNouns.contains($0.text)) }) ?? true { kind = .order }
        else if !tokens.indices.contains(where: { place in
            let token = tokens[place], last = place > 0 ? texts[place - 1] : ""
            // "Not the drinks" and "no drinks" have no verb.
            let isNoun = Meaning.determiners.contains(last) || last == "~not" && token.text.hasSuffix("s") || tokens[max(0, place - 1)].isNumber
            return Meaning.isFiniteWord(token.text) || !isNoun && (StyleWords.verbs.contains(token.root) || StyleWords.past[token.text] != nil)
        }) { kind = .fragment }
        if isReported { subject = .unnamed }
        // "He said he would" and "he said he will".
        if isToldInPast, force.contains(.would) { force.remove(.would); force.insert(.will) }
        if isToldInPast, force.contains(.could), subject != .it { force.remove(.could); force.insert(.can) }
        if texts.contains("~could"), !isToldInPast || subject == .it, kind == .statement || kind == .fragment { certainty = 1 }
        if !condition.isEmpty { force.remove(.will) }
        // "Ask the landlord whether we can" is not the question itself.
        if kind == .question, ["ask", "check"].contains(orderly.first?.root ?? "") { verb = orderly.first?.root }
        if kind == .order {
            subject = .unnamed
            verb = tokens.first { StyleWords.verbs.contains($0.root) && !$0.isMark }?.root
        }

        func who(_ part: ArraySlice<Meaning.Token>) -> Set<String> {
            Set(part.prefix { !["and", "to", "for", "with", "about", "on", "at", "in", "from", "that", "because"].contains($0.text) || $0.text == "and" }.compactMap { token in
                switch token.text {
                case "i", "me": "i"
                case "we", "us": "we"
                case "he", "him": "he"
                case "she", "her": "she"
                case "they", "them": "they"
                case "you": "you"
                default: token.isMark || small.contains(token.text) || token.isNumber || StyleGuard.isDay(token.text) ? nil : token.root
                }
            })
        }
        if kind == .statement {
            for (index, token) in tokens.enumerated() where index > 0 && !token.isMark && (!small.contains(token.text) || token.text == "bit") {
                let isPast = StyleWords.past[token.text] != nil || token.text.hasSuffix("ed")
                guard StyleWords.verbs.contains(token.root) || StyleWords.past[token.text] != nil, !token.text.hasSuffix("ing"), !StyleMeaning.determiners.contains(texts[index - 1]), !StyleMeaning.prepositions.contains(texts[index - 1]) else { continue }
                let front = who(tokens[..<index].filter { !$0.isMark }[...]), back = tokens[(index + 1)...]
                let isPassive = isPast && tokens[..<index].suffix(3).contains { ["is", "are", "was", "were", "be", "been", "being", "am"].contains($0.text) }
                    // "It was Petra who broke the lamp".
                    && !(StyleGuard.isForRewrites && texts[index - 1] == "who")
                if isPassive {
                    let by = back.firstIndex { $0.text == "by" }
                    let agent = by.map { who(tokens[($0 + 1)...]) } ?? []
                    roles[token.root] = (agent, front)
                } else {
                    roles[token.root] = (front, who(back))
                }
                break
            }
        }

        for (index, token) in tokens.enumerated() where !token.isMark && !small.contains(token.text) {
            let previous = tokens[..<index].suffix(3).map(\.text)
            let base = token.root, isVerb = StyleWords.verbs.contains(base)
            // "He said it's the seal" and "he says it's the seal".
            if base == "say" { continue }
            let isEd = token.text.hasSuffix("ed") && token.text.count > 4 && !["speed", "proceed", "exceed", "succeed", "indeed"].contains(token.text)
            if previous.contains(where: { ["~will", "~must", "~should", "~want", "~try", "~plan", "~could", "~would"].contains($0) }) { tenses[base] = false; continue }
            if token.text.hasSuffix("ing") {
                if previous.contains(where: { ["been", "was", "were"].contains($0) }) { tenses[base] = true }
                else if previous.suffix(2).contains(where: { ["is", "are", "am"].contains($0) }) { tenses[base] = false }
                continue
            }
            // "Once they sign" and "once they have signed".
            if followsTime || !condition.isEmpty, isEd || StyleWords.past[token.text] != nil, previous.contains(where: { ["have", "has"].contains($0) }) { continue }
            // "Was tested every Friday" and "is tested every Friday".
            if isEd || StyleWords.past[token.text] != nil, let be = previous.last(where: { ["is", "are", "was", "were"].contains($0) }) {
                tenses["be " + base] = be.hasPrefix("w")
            }
            // "Is booked" and "to be paid" say how it is, not when.
            if previous.contains(where: { ["is", "are", "be", "am", "being", "get", "to"].contains($0) }) { continue }
            // "- Booked" on its own is how it is.
            if index + 1 == tokens.count, tokens[..<index].allSatisfy({ Meaning.leadWords.contains($0.text) || $0.text == "still" }) { continue }
            if isEd || StyleWords.past[token.text] != nil || previous.contains("did") { tenses[base] = true }
            else if isVerb, previous.last.map({ Meaning.person($0) != nil }) ?? false || token.text.hasSuffix("s") { tenses[base] = false }
        }
    }
}

extension StyleMeaning {
    fileprivate static let asking = questionWords
    /// "Rent goes up": after these the word before was a thing, not an order.
    fileprivate static let neverNouns: Set<String> = ["goes", "stays", "comes", "becomes", "gets", "seems", "begins", "happens", "keeps", "means", "includes", "depends", "arrives", "remains", "went", "came", "began", "became"]
    fileprivate static let leadWords = fillers.union(["~polite", "no-answer", "that", "sure", "thanks", "dear"])
    fileprivate static func person(_ word: String) -> Person? { subjects[word] }
    fileprivate static func isFiniteWord(_ word: String) -> Bool {
        finite.contains(word) || ["~may", "~must", "~should", "~will", "~can", "~could", "~would", "~want", "~try", "~plan", "~never", "~past"].contains(word)
    }

    /// Words that carry no subject of their own.
    static let small: Set<String> = Set("""
    a an the and or but so to of in on at by for with from as is are was were be been being am do does did done has had having have
    it its this that these those there here he she they them his him her their we us our you your i me my mine yours ours
    who whom which what when where why how if then than because while just really very quite pretty like whose
    um uh er hmm oh ok okay well yeah yes hey hi hello also too still even any much more most all each every both only
    going go get got getting let thing things stuff kind sort basically actually literally some many few less
    about up out over into back now again own other another such one ones upto atleast under until till before after since
    month-may no-answer again always sometimes usually often almost nearly entire whole everyone everybody everything
    someone somebody anyone anything something somehow bit late
    """.split(whereSeparator: \.isWhitespace).map(String.init))
}
