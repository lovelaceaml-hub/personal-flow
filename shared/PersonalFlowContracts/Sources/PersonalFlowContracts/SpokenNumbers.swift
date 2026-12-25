import Foundation

/// Compares numbers the way people read them, so "5pm" and "5 PM", or "three thirty" and "3:30", are
/// one value while "15 mg" and "50 mg" never are. Used only to judge polish; it never edits output.
enum SpokenNumbers {
    /// Units that are part of a value. Losing or changing one changes what was said.
    private static let unitNames: [String: [String]] = [
        "%": ["percent"],
        "mg": ["mg", "milligram", "milligrams"], "mcg": ["mcg", "microgram", "micrograms"],
        "kg": ["kg", "kilogram", "kilograms", "kilo", "kilos"], "g": ["g", "gram", "grams"],
        "lb": ["lb", "lbs", "pound", "pounds"], "oz": ["oz", "ounce", "ounces"],
        "ml": ["ml", "milliliter", "milliliters"], "cm": ["cm", "centimeter", "centimeters"],
        "mm": ["mm", "millimeter", "millimeters"], "km": ["km", "kilometer", "kilometers"],
        "cc": ["cc"], "meq": ["meq", "milliequivalent", "milliequivalents"],
        "unit": ["unit", "units"], "ct": ["cent", "cents"],
        "gb": ["gb", "gigabyte", "gigabytes"], "mb": ["mb", "megabyte", "megabytes"],
    ]
    private static let unitByName = Dictionary(uniqueKeysWithValues: unitNames.flatMap { unit, names in names.map { ($0, unit) } })

    /// One spelling per value. Applied to both sides before tokens are compared.
    static func normalize(_ text: String) -> String {
        var out = text
        for (unit, names) in unitNames {
            out = out.replacingOccurrences(
                of: #"(?i)(\d)[ \t-]*(?:"# + names.joined(separator: "|") + #")\b"#, with: "$1" + unit, options: .regularExpression
            )
        }
        for (pattern, template) in [
            (#"(?i)(\d)[ \t]*([ap])\.?[ \t]?m\b\.?"#, "$1$2m"),
            (#"(?i)(\d):00([ap]m)\b"#, "$1$2"),
            (#"(?<![\w:/.,-])0(\d:[0-5]\d)(?![\d:])"#, "$1"),
            (#"(\d)[ \t]*¢"#, "$1ct"),
            (#"(?<![\w.])\.(\d)"#, "0.$1"),
            (#"(?i)\b(?:minus|negative)[ \t]+(\$?\d)"#, "-$1"),
            (#"\$-(\d)"#, "-\\$$1"),
            (#"(?i)(?<![$\d.,])(\d[\d,]*(?:\.\d+)?)[ \t]+(?:dollars|bucks)\b"#, "\\$$1"),
        ] {
            out = out.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return out
    }

    /// Numbers the speaker replaced within a few words: "at 3, sorry, at 4" takes back 3. Only small
    /// linking words may follow the cue, and both numbers need the same unit, so "5 mg with no food
    /// for 2 days" takes back nothing.
    static func takenBack(in text: String) -> Set<String> {
        let number = #"(\$?)(\d[\d.,:/]*\d|\d)(%|[A-Za-z]{1,4}\b)?"#
        let linking = "at|on|for|to|by|in|it|its|it's|is|was|wait|make|that|the|around|about|i|i'm|im|mean|meant|say|like|um|uh|rather"
        let pattern = "(?i)" + number + #"(?=(?:\W+\w+){0,3}?\W+(?:sorry|i mean|actually|or rather|correction|no)\b(?:\W+(?:"#
            + linking + #")\b){0,4}?\W+"# + number + ")"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        func group(_ match: NSTextCheckingResult, _ index: Int) -> String {
            let range = match.range(at: index)
            return range.location == NSNotFound ? "" : ns.substring(with: range).lowercased()
        }
        return Set(regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            guard group(match, 1) == group(match, 4), group(match, 3) == group(match, 6) else { return nil }
            return ns.substring(with: match.range).replacingOccurrences(of: ",", with: "").lowercased()
        })
    }

    /// Removes "1." and "2)" at the start of a line, which are layout. A marker stays when `other`
    /// has the same number in front of the same word, because then somebody said it.
    static func withoutListMarkers(_ text: String, comparedTo other: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"(?m)^[ \t]*(\d{1,2})[.)]\s+(\w*)"#) else { return text }
        let out = NSMutableString(string: text)
        var wasSaid: [String: Bool] = [:] // The same marker and word need looking up only once.
        for match in regex.matches(in: text, range: NSRange(location: 0, length: out.length)).reversed() {
            let number = out.substring(with: match.range(at: 1)), word = out.substring(with: match.range(at: 2))
            let said = #"(?i)(?<![\w$.,:/-])"# + number + #"[.),:]?(?:\s+\w+){0,2}?\s+"#
                + NSRegularExpression.escapedPattern(for: word) + #"\b"#
            if !word.isEmpty {
                let isSaid = wasSaid[said] ?? (other.range(of: said, options: .regularExpression) != nil)
                wasSaid[said] = isSaid
                if isSaid { continue }
            }
            let marker = NSRange(location: match.range.location, length: match.range(at: 2).location - match.range.location)
            out.replaceCharacters(in: marker, with: "")
        }
        return out as String
    }

    private static let units: [String: Int] = Dictionary(uniqueKeysWithValues: [
        "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
        "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"
    ].enumerated().map { ($1, $0) })
    private static let tens: [String: Int] = Dictionary(uniqueKeysWithValues: [
        "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"
    ].enumerated().map { ($1, ($0 + 2) * 10) })
    private static let partOfLargerNumber: Set<String> = [
        "half", "halves", "third", "thirds", "quarter", "quarters", "fourth", "fourths", "fifth", "fifths",
        "sixth", "sixths", "seventh", "eighth", "eighths", "ninth", "tenth", "tenths", "hundredths", "first",
        "k", "grand", "billion", "trillion",
    ]
    private static let scales = ["hundred": 100, "thousand": 1000, "million": 1_000_000]

    /// The numbers written as words, in order, each in the form `normalize` gives digits. The sign,
    /// currency and unit stay attached: "five mg" is "5mg", never "5".
    static func spelled(in text: String) -> [(location: Int, value: String)] {
        guard let regex = try? NSRegularExpression(pattern: #"\p{L}+"#) else { return [] }
        let ns = text as NSString
        let ranges = regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map(\.range)
        let words = ranges.map { ns.substring(with: $0).lowercased() }
        var found: [(location: Int, value: String)] = []
        var index = 0
        /// Only a space or hyphen before the word, so "five, 5 mg" is not "five mg".
        func continues(_ word: Int) -> Bool {
            guard word > 0, word < words.count else { return false }
            let end = NSMaxRange(ranges[word - 1])
            return ns.substring(with: NSRange(location: end, length: ranges[word].location - end))
                .allSatisfy { $0.isWhitespace || $0 == "-" }
        }
        while index < words.count {
            let leadingPoint = words[index] == "point" && continues(index + 1) && (units[words[index + 1]] ?? 10) < 10
            // "A hundred and five" is 105.
            let isOne = words[index] == "a" && continues(index + 1) && scales[words[index + 1]] != nil
            guard units[words[index]] != nil || tens[words[index]] != nil || leadingPoint || isOne else { index += 1; continue }
            let start = index
            repeat { index += 1 } while continues(index)
                && (isNumberWord(words[index]) || ["and", "oh", "point"].contains(words[index]))
            var run = Array(words[start..<index])
            if isOne { run[0] = "one" }
            while let last = run.last, !isNumberWord(last) { run.removeLast() }

            let next = continues(index) && start + run.count == index ? words[index] : ""
            // "Two thirds" and "five k" are not 2 and 5.
            guard !partOfLargerNumber.contains(next) else { continue }
            // "Ten fifteen minutes" is no time of day.
            let isAmount = ["minutes", "hours", "days", "weeks", "months", "years", "people", "times"].contains(next)
            // "Number twelve oh five" is 1205 and "room four fifteen" is 415, never a time.
            // Neither is "two fifty grams".
            let isLabel = continues(start) && labels.contains(words[start - 1]) || unitByName[next] != nil
            guard let value = (isLabel ? label(of: run) : nil) ?? decimal(of: run) ?? year(of: run) ?? (isAmount || isLabel ? nil : clockTime(of: run)) else {
                // "One two three" and "five five people" are separate numbers.
                for position in start..<(start + run.count) {
                    let word = words[position]
                    if let single = units[word] ?? tens[word] { found.append((ranges[position].location, String(single))) }
                }
                continue
            }
            let sign = continues(start) && ["minus", "negative"].contains(words[start - 1]) ? "-" : ""
            let written: String
            if ["dollar", "dollars", "bucks"].contains(next) {
                written = sign + "$" + value
            } else if ["am", "pm"].contains(next) {
                written = value + next
            } else if ["a", "p"].contains(next), index + 1 < words.count, words[index + 1] == "m" {
                written = value + next + "m"
            } else {
                written = sign + value + (unitByName[next] ?? "")
            }
            found.append((ranges[start].location, written))
        }
        return found
    }

    /// A number word, or what may stand beside one, such as "dollars", "percent" and "pm".
    static func isPart(_ word: String) -> Bool {
        isNumberWord(word) || unitByName[word] != nil || partOfLargerNumber.contains(word) || ["dollar", "dollars", "bucks", "am", "pm", "point", "oh", "minus", "negative"].contains(word)
    }

    private static func isNumberWord(_ word: String) -> Bool {
        units[word] != nil || tens[word] != nil || scales[word] != nil
    }

    /// "three thirty" is 3:30 and "ten oh five" is 10:05.
    private static func clockTime(of words: [String]) -> String? {
        guard words.count >= 2, let hour = units[words[0]], (1...12).contains(hour) else { return nil }
        let rest = Array(words.dropFirst())
        if rest.count == 2, rest[0] == "oh", let minute = units[rest[1]], minute < 10 { return "\(hour):0\(minute)" }
        guard let minute = value(of: rest), (10...59).contains(minute) else { return nil }
        return "\(hour):\(minute)"
    }

    private static let labels: Set = ["number", "room", "house", "apartment", "unit", "suite", "extension", "flight", "bus", "gate", "code", "page"]

    /// "twelve oh five" is 1205 and "two sixty" is 260, when it names something.
    private static func label(of words: [String]) -> String? {
        guard words.count >= 2, !words.contains("and"), !words.contains(where: { scales[$0] != nil || $0 == "point" }) else { return nil }
        var digits = "", rest = words[...]
        while !rest.isEmpty {
            guard let size = (1...rest.count).reversed().first(where: { whole(Array(rest.prefix($0))) != nil }),
                  let value = whole(Array(rest.prefix(size))) else { return nil }
            digits += String(value)
            rest = rest.dropFirst(size)
        }
        return digits
    }

    /// "nineteen eighty four" is 1984 and "twenty oh six" is 2006.
    private static func year(of words: [String]) -> String? {
        guard words.count >= 2, let century = value(of: [words[0]]), (15...20).contains(century) else { return nil }
        let rest = Array(words.dropFirst())
        if rest.count == 2, rest[0] == "oh", let year = units[rest[1]], year < 10 { return "\(century)0\(year)" }
        guard let year = value(of: rest), (10...99).contains(year) else { return nil }
        return "\(century)\(year)"
    }

    /// The number that these words are as a whole, with "a hundred" and the "oh" of "two oh six".
    static func whole(_ words: [String]) -> Int? {
        if words == ["oh"] { return 0 }
        return value(of: words.first == "a" && words.count > 1 ? ["one"] + words.dropFirst() : words)
    }

    /// "five point two five" is 5.25. Nil when the words are not one number.
    private static func decimal(of words: [String]) -> String? {
        guard let point = words.firstIndex(of: "point") else { return value(of: words).map(String.init) }
        let digits = words[(point + 1)...].map { $0 == "oh" ? 0 : units[$0] ?? 10 }
        guard let whole = point == 0 ? 0 : value(of: Array(words[..<point])), digits.allSatisfy({ $0 < 10 }) else { return nil }
        return "\(whole)." + digits.map(String.init).joined()
    }

    /// Nil when the words are not one number, such as "three thirty" or "one two three", or when they make one too large to
    /// hold, such as "one hundred" said ten times in a row.
    private static func value(of words: [String]) -> Int? {
        var total = 0, group = 0
        /// Counts what did not fit, which would end the app if it were not looked at.
        var isTooLarge = false
        func add(_ amount: Int, times scale: Int = 1, to sum: Int) -> Int {
            let (product, overflows) = amount.multipliedReportingOverflow(by: scale), (result, isOver) = product.addingReportingOverflow(sum)
            isTooLarge = isTooLarge || overflows || isOver
            return result
        }
        var last = Int.max
        for word in words where word != "and" {
            if let scale = scales[word] {
                guard group > 0 else { return nil }
                if scale == 100 { group = add(group, times: 100, to: 0); last = 100 } else { total = add(group, times: scale, to: total); group = 0; last = Int.max }
                guard !isTooLarge else { return nil }
            } else if let ten = tens[word] {
                guard last >= 100 else { return nil }
                group = add(ten, to: group); last = 10
            } else if let unit = units[word] {
                guard last >= 100 || (last == 10 && unit < 10 && unit > 0) else { return nil }
                group = add(unit, to: group); last = 1
            } else { return nil }
        }
        total = add(group, to: total)
        return isTooLarge ? nil : total
    }
}
