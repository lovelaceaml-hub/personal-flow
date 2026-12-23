import Foundation

/// Exact, local word and phrase matches. The picker handles broad prefix searches.
/// Store catalog offsets so suggestions use the same OS availability, names and tones.
struct EmojiSuggestions: Sendable {
    static let shared = EmojiSuggestions(catalog: .bundled)
    private let entries: [EmojiEntry]
    private let index: [String: [Int]]

    init(catalog: EmojiCatalog) {
        entries = catalog.entries
        var offsets = [String: Int]()
        var terms = [String: [Int]]()
        for (offset, entry) in catalog.entries.enumerated() {
            offsets[entry.id] = offset
            let name = entry.name.lowercased()
            guard name.count <= 24, name.allSatisfy({ $0.isLetter || $0 == " " }) else { continue }
            terms[name, default: []].append(offset)
        }

        // Everyday words rarely coincide with formal Unicode names. Prefer specific matches
        // over broad tags like "face" that would produce a suggestion for unrelated text.
        let common: [(String, String)] = [
            ("love|loved|lovely|heart|hearts|loving", "❤️🥰😍"),
            ("red heart", "❤️"), ("broken heart|heartbroken", "💔"),
            ("happy|joy|smile|smiling|glad", "😊😄😁"), ("laugh|laughing|funny|lol|haha|hahaha|lmao", "😂🤣😆"),
            ("cry|crying|sad|tears|upset", "😢😭🥺"), ("angry|mad|annoyed", "😠😡"),
            ("amazing|wow|surprised|incredible", "😮🤩😲"), ("cool|awesome", "😎🔥"),
            ("wink", "😉"), ("kiss|kisses|xoxo", "😘💋"), ("hug|hugs", "🤗🫂"),
            ("sick|ill", "🤒😷"), ("tired|sleepy|sleep|goodnight|good night", "😴🌙"),
            ("thinking|hmm", "🤔"), ("oops|embarrassed", "😅🙈"), ("crazy|silly", "🤪😜"),
            ("hi|hello|hey|wave|bye|goodbye", "👋😊"), ("good morning|morning", "☀️☕"),
            ("thanks|thank|thank you|thankful|grateful|please", "🙏❤️"),
            ("amen|pray|prayer|prayers|praying|blessed|blessings|praise", "🙏🙌"),
            ("church|worship", "⛪🙏"), ("yes|ok|okay|good|great|nice|agree|thumbs up", "👍👌"),
            ("thumbs down|disagree", "👎"), ("clap|bravo|applause|well done|good job", "👏🙌"),
            ("strong|gym|workout|strength", "💪🏋️"), ("high five", "🙌🙏"), ("peace", "✌️☮️"),
            ("congrats|congratulations|party|celebrate|celebration|yay", "🎉🥳🙌"),
            ("birthday|happy birthday|cake", "🎂🎉🥳"), ("happy new year|new year", "🎆🎉"),
            ("christmas|merry christmas", "🎄🎁"), ("halloween", "🎃👻"), ("valentine|valentines", "❤️💘"),
            ("gift|present", "🎁"), ("money|cash", "💰💵"), ("fire|lit|hot", "🔥"),
            ("coffee|espresso|latte", "☕"), ("tea", "🍵"), ("pizza", "🍕"), ("burger", "🍔"),
            ("apple", "🍎🍏"), ("ice cream", "🍦🍨"), ("food|hungry|dinner|lunch", "🍽️😋"),
            ("cheers", "🥂🍻"), ("beer", "🍺🍻"), ("water", "💧💦"),
            ("dog|puppy|dogs", "🐶🐕"), ("cat|kitten|cats", "🐱🐈"), ("flowers|flower", "🌸💐🌹"),
            ("sun|sunny|sunshine", "☀️🌞"), ("rain|raining|rainy", "🌧️☔"), ("cold|snow", "❄️🥶"),
            ("moon|night", "🌙"), ("star|stars", "⭐🌟✨"), ("beach|vacation", "🏖️🌴"),
            ("home|house", "🏠"), ("car|drive|driving", "🚗"), ("flight|plane|travel|flying", "✈️"),
            ("usa|america|united states", "🇺🇸"), ("korea|south korea", "🇰🇷"),
            ("music|song|sing|singing", "🎵🎶🎤"), ("dance|dancing", "💃🕺"),
            ("football", "🏈⚽"), ("soccer", "⚽"), ("win|winner|winning", "🏆🥇"),
            ("phone|call", "📱📞"), ("photo|picture", "📷"), ("done|check|complete", "✅"),
            ("idea", "💡"), ("eyes|look", "👀"), ("perfect|hundred", "💯"),
            ("baby", "👶"), ("family", "👪"), ("wedding|marriage", "💍💒")
        ]
        for (aliases, emoji) in common {
            let ids = emoji.compactMap { offsets[String($0)] }
            guard !ids.isEmpty else { continue }
            for alias in aliases.split(separator: "|") { terms[String(alias)] = ids }
        }
        index = terms
    }

    private struct Match {
        let trigger: String
        let ids: [Int]
    }

    func matches(in document: KeyboardDocument) -> [EmojiEntry] {
        guard let match = match(in: document) else { return [] }
        return match.ids.prefix(3).map { entries[$0] }
    }

    private func match(in document: KeyboardDocument) -> Match? {
        guard !document.hasSelection, !document.before.isEmpty else { return nil }
        if let next = document.after.first, !next.isWhitespace && !".,!?;:)]}\"”".contains(next) { return nil }
        var text = document.before[...]
        if text.last == " " { text = text.dropLast() }
        guard text.last?.isLetter == true else { return nil }
        var phrase = ""
        var best: Match?
        for _ in 0..<3 {
            let letters = text.reversed().prefix(while: { $0.isLetter })
            guard !letters.isEmpty else { break }
            text = text.dropLast(letters.count)
            if let last = text.last, !last.isWhitespace && !"([{\"“".contains(last) { break }
            let word = String(letters.reversed()).lowercased()
            phrase = phrase.isEmpty ? word : word + " " + phrase
            if let ids = index[phrase] {
                best = Match(trigger: String(document.before[text.endIndex...]), ids: ids)
            }
            guard text.last == " " else { break }
            text = text.dropLast()
        }
        return best
    }

    struct Replacement: Equatable {
        let trigger: String
        let text: String
    }

    /// Recheck the original field, cursor, exact suffix and offered glyph before any deletion.
    func replacement(_ glyph: String, from original: KeyboardDocument, at current: KeyboardDocument,
                     beforeCursor: String?) -> Replacement? {
        guard original.sameInsertionPoint(as: current), let match = match(in: current),
              match.ids.prefix(3).contains(where: { entries[$0].id == glyph || entries[$0].variants.contains(glyph) }),
              let beforeCursor, beforeCursor.hasSuffix(match.trigger) else { return nil }
        // The document snapshot is bounded. A longer host context can reveal a cut-off word.
        if let preceding = beforeCursor.dropLast(match.trigger.count).last,
           !preceding.isWhitespace && !"([{\"“".contains(preceding) { return nil }
        return Replacement(trigger: match.trigger, text: glyph + (match.trigger.last == " " ? " " : ""))
    }
}
