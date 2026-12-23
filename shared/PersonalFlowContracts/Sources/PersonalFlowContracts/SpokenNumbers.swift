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
            (#"(\d)[ \t]*¢"#, "$1ct"),
            (#"(?i)\b(?:minus|negative)[ \t]+(\$?\d)"#, "-$1"),
            (#"\$-(\d)"#, "-\\$$1"),
            (#"(?i)(?<![$\d.,])(\d[\d,]*(?:\.\d+)?)[ \t]+(?:dollars|bucks)\b"#, "\\$$1"),
        ] {
            out = out.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return out
    }

    /// Numbers the speaker replaced within a few words: "at 3, sorry, at 4" takes back 3.
    static func takenBack(in text: String) -> Set<String> {
        let number = #"(\$?\d[\d.,:/]*\d|\$?\d)(%|[A-Za-z]{1,4}\b)?"#
        let pattern = #"(?i)"# + number
            + #"(?=(?:\W+\w+){0,3}?\W+(?:sorry|i mean|actually|or rather|correction|no)\b(?:\W+(?!\d)\w+){0,4}?\W+\$?\d)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return Set(regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map {
            ns.substring(with: $0.range).replacingOccurrences(of: ",", with: "").lowercased()
        })
    }

    /// Markers of a list the model laid out from spoken numbers: "1 the projector 2 the cables".
    static func listMarkers(in text: String) -> Set<String> {
        guard let regex = try? NSRegularExpression(pattern: #"(?m)^\s*(\d{1,2})[.)]\s"#) else { return [] }
        let ns = text as NSString
        let found = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range(at: 1)) }
        // Only a real 1, 2, 3 sequence counts, so a stray line start cannot excuse a lost number.
        return found.count >= 2 && found == (1...found.count).map(String.init) ? Set(found) : []
    }

    private static let units: [String: Int] = Dictionary(uniqueKeysWithValues: [
        "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
        "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"
    ].enumerated().map { ($1, $0) })
    private static let tens: [String: Int] = Dictionary(uniqueKeysWithValues: [
        "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"
    ].enumerated().map { ($1, ($0 + 2) * 10) })
    private static let scales = ["hundred": 100, "thousand": 1000, "million": 1_000_000]

    /// Every way the numbers written as words may be written in digits, in the same form as
    /// `normalize`. The sign, currency and unit stay attached: "five mg" is "5mg", never "5".
    static func spelled(in text: String) -> Set<String> {
        let words = text.lowercased().split { !$0.isLetter }.map(String.init)
        var found: Set<String> = []
        var index = 0
        while index < words.count {
            guard units[words[index]] != nil || tens[words[index]] != nil else { index += 1; continue }
            let start = index
            while index < words.count, isNumberWord(words[index]) || ["and", "oh", "point"].contains(words[index]) { index += 1 }
            var run = Array(words[start..<index])
            while let last = run.last, !isNumberWord(last) { run.removeLast() }

            var values = [decimal(of: run)].compactMap { $0 }
            // Clock times: "three thirty", "ten oh five".
            if run.count >= 2, let hour = units[run[0]], (1...12).contains(hour) {
                let rest = Array(run.dropFirst())
                if rest.count == 2, rest[0] == "oh", let minute = units[rest[1]], minute < 10 {
                    values.append("\(hour):0\(minute)")
                } else if let minute = value(of: rest), (10...59).contains(minute) {
                    values.append("\(hour):\(minute)")
                }
            }

            let next = index < words.count && start + run.count == index ? words[index] : ""
            let sign = start > 0 && ["minus", "negative"].contains(words[start - 1]) ? "-" : ""
            for value in values {
                if ["dollar", "dollars", "bucks"].contains(next) {
                    found.insert(sign + "$" + value)
                } else if ["am", "pm"].contains(next) {
                    found.insert(value + next)
                } else if ["a", "p"].contains(next), index + 1 < words.count, words[index + 1] == "m" {
                    found.insert(value + next + "m")
                } else {
                    found.insert(sign + value + (unitByName[next] ?? ""))
                }
            }
        }
        return found
    }

    private static func isNumberWord(_ word: String) -> Bool {
        units[word] != nil || tens[word] != nil || scales[word] != nil
    }

    /// "five point two five" is 5.25. Nil when the words are not one number.
    private static func decimal(of words: [String]) -> String? {
        guard let point = words.firstIndex(of: "point") else { return value(of: words).map(String.init) }
        let digits = words[(point + 1)...].map { $0 == "oh" ? 0 : units[$0] ?? 10 }
        guard let whole = value(of: Array(words[..<point])), digits.allSatisfy({ $0 < 10 }) else { return nil }
        return "\(whole)." + digits.map(String.init).joined()
    }

    /// Nil when the words are not one number, such as "three thirty" or "one two three".
    private static func value(of words: [String]) -> Int? {
        var total = 0, group = 0
        var last = Int.max
        for word in words where word != "and" {
            if let scale = scales[word] {
                guard group > 0 else { return nil }
                if scale == 100 { group *= 100; last = 100 } else { total += group * scale; group = 0; last = Int.max }
            } else if let ten = tens[word] {
                guard last >= 100 else { return nil }
                group += ten; last = 10
            } else if let unit = units[word] {
                guard last >= 100 || (last == 10 && unit < 10 && unit > 0) else { return nil }
                group += unit; last = 1
            } else { return nil }
        }
        return total + group
    }
}
