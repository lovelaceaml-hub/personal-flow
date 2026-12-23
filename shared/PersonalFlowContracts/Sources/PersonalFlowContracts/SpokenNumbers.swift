import Foundation

/// Compares numbers the way people read them, so "5pm" and "5 PM", or "three thirty" and "3:30", are
/// one value while "15 mg" and "50 mg" never are. Used only to judge polish; it never edits output.
enum SpokenNumbers {
    /// One spelling per value. Applied to both sides before tokens are compared.
    static func normalize(_ text: String) -> String {
        var out = text
        for (pattern, template) in [
            (#"(?i)(\d)[ \t]*([ap])\.?[ \t]?m\b\.?"#, "$1$2m"),
            (#"(?i)(\d):00([ap]m)\b"#, "$1$2"),
            (#"(?i)(\d)[ \t]+(mg|mcg|kg|g|lbs?|oz|ml|cm|mm|km|gb|mb)\b"#, "$1$2"),
            (#"(?i)(\d)[ \t]*percent\b"#, "$1%"),
            (#"(?i)(?<![$\d.,])(\d[\d,]*(?:\.\d+)?)[ \t]+(?:dollars|bucks)\b"#, "\\$$1"),
        ] {
            out = out.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return out
    }

    /// The bare value: "$45" and "45%" and "5pm" become "45", "45" and "5".
    static func core(_ token: String) -> String {
        token.trimmingCharacters(in: CharacterSet(charactersIn: "0123456789.:/-").inverted)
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

    /// Every way a run of number words may be written in digits.
    static func spelled(in text: String) -> Set<String> {
        let words = text.lowercased().split { !$0.isLetter }.map(String.init)
        var found: Set<String> = []
        var run: [String] = []
        func finish() {
            defer { run = [] }
            while run.last == "and" { run.removeLast() }
            guard !run.isEmpty else { return }
            if let value = value(of: run) { found.insert(String(value)) }
            // Clock times: "three thirty", "ten oh five".
            if run.count >= 2, let hour = units[run[0]], (1...12).contains(hour) {
                let rest = Array(run.dropFirst())
                if rest.count == 2, rest[0] == "oh", let minute = units[rest[1]], minute < 10 {
                    found.insert("\(hour):0\(minute)")
                } else if let minute = value(of: rest), (10...59).contains(minute) {
                    found.insert("\(hour):\(minute)")
                }
            }
        }
        for word in words {
            if units[word] != nil || tens[word] != nil { run.append(word) }
            else if !run.isEmpty, scales[word] != nil || word == "and" || word == "oh" { run.append(word) }
            else { finish() }
        }
        finish()
        return found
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
