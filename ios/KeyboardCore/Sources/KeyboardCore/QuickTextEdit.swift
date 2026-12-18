import Foundation

/// Local transformations of an explicitly selected message.
enum QuickTextEdit: String, CaseIterable, Sendable {
    case cleanUp, paragraphs, bullets, numbered, checklist

    func apply(to input: String, protected: Set<String> = [], level: CorrectionLevel = .balanced) -> String {
        guard !input.isEmpty, input.utf16.count <= 12_000 else { return input }
        // Keep links, quotes, code and identifiers byte-for-byte intact, while
        // still allowing the surrounding message to be cleaned or reformatted.
        guard !input.unicodeScalars.contains(where: { (0xE000...0xF8FF).contains($0.value) }) else { return input }
        let original = input as NSString
        let matches = Self.literal.matches(in: input, range: NSRange(location: 0, length: original.length))
        guard matches.count <= 1024 else { return input }
        let masked = NSMutableString(string: input)
        var values = [UnicodeScalar: String]()
        for (i, match) in matches.enumerated().reversed() {
            guard let code = UnicodeScalar(0xE000 + i) else { return input }
            values[code] = original.substring(with: match.range)
            masked.replaceCharacters(in: match.range, with: String(code))
        }
        let output = transform(masked as String, protected: protected, level: level)
        var restored = ""
        for scalar in output.unicodeScalars {
            if let literal = values.removeValue(forKey: scalar) { restored += literal }
            else { restored.unicodeScalars.append(scalar) }
        }
        return values.isEmpty ? restored : input
    }

    private static let literal = try! NSRegularExpression(
        pattern: #"(?i:https?://|www\.)\S+|\b[^\s@]+@[^\s@]+|\x60[^\x60]*\x60|“[^”]*”|"[^"\n]*"|\b\w+_\w+|\b\p{L}+[a-z][A-Z][a-zA-Z]*\b|\b(?:Dr|Mrs|Ms|Mr|Jr|Sr|Prof|e\.g|i\.e)\.(?=\s)|\b[\p{L}\d-]+\.(?:com|org|net|dev|io|swift|js|py|html|json|pdf|txt)\b"#)
    private static let words = try! NSRegularExpression(pattern: #"\b[A-Za-z]+(?:['’][A-Za-z]+)?\b"#)

    private func transform(_ input: String, protected: Set<String>, level: CorrectionLevel) -> String {
        if self == .cleanUp { return Self.clean(input, protected: protected, level: level) }
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if self == .checklist && trimmed.split(separator: "\n").allSatisfy({ $0.hasPrefix("- [ ] ") || $0.hasPrefix("- [x] ") || $0.hasPrefix("- [X] ") }) { return input }
        let lines = Self.items(input)
        guard lines.count >= 2 else { return input }
        switch self {
        case .paragraphs:
            return lines.joined(separator: "\n\n")
        case .bullets:
            return lines.map { "- " + $0 }.joined(separator: "\n")
        case .numbered:
            return lines.enumerated().map { "\($0.offset + 1). " + $0.element }.joined(separator: "\n")
        case .checklist:
            return lines.map { "- [ ] " + $0 }.joined(separator: "\n")
        case .cleanUp:
            return input
        }
    }

    private static func replace(_ text: String, _ pattern: String, _ replacement: String) -> String {
        text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
    }

    private static func clean(_ input: String, protected: Set<String>, level: CorrectionLevel) -> String {
        var text = replace(input, #"(?<=\S)[ \t]{2,}(?=\S)"#, " ")
        text = replace(text, #"(?<=\p{L})[ \t]+(?=[,!?;])"#, "")
        text = replace(text, #"([,!?;])(?=\p{L})"#, "$1 ")
        // Avoid decimal points, domains and abbreviations.
        text = replace(text, #"(?i)(?<=\p{L})\.(?=(?:please|the|we|it|i|you|this|that|thank|let|can|what)\b)"#, ". ")
        text = replace(text, #"(?i)\b(the|a|an|to|and|of|for|is|in|on|we|it|you|i)(?:[ \t]+\1\b)+"#, "$1")
        text = replace(text, #"\bi(?=\b|['’])"#, "I")
        let ns = text as NSString
        let hits = words.matches(in: text, range: NSRange(location: 0, length: ns.length))
        let mutable = NSMutableString(string: text)
        for hit in hits.reversed() {
            let word = ns.substring(with: hit.range)
            guard word.count >= 3, word.count <= 24,
                  !protected.contains(TypingLexicon.normalized(word)),
                  // Keep initials, abbreviations, names and words adjacent to digits.
                  word == word.lowercased() || word == word.prefix(1).uppercased() + word.dropFirst().lowercased() else { continue }
            if Task.isCancelled { return input }
            let end = NSMaxRange(hit.range)
            let count = min(end, 160)
            let before = ns.substring(with: NSRange(location: end - count, length: count))
            let after = ns.substring(with: NSRange(location: end, length: min(24, ns.length - end)))
            if TypingLexicon.frequency(word) != nil { continue }
            if let decision = TapCorrection.decision(for: word, before: before, after: after,
                                                       personalWords: protected, level: level,
                                                       isKnownWord: { TypingLexicon.frequency($0) != nil }) {
                mutable.replaceCharacters(in: hit.range, with: decision.replacement)
            }
        }
        text = mutable as String
        let capitals = try! NSRegularExpression(pattern: #"(?m)(^[ \t]*(?:(?:[-•*]|\d+[.)])[ \t]+)?|[.!?][ \t]+)([a-z])"#)
        let original = text as NSString
        let result = NSMutableString(string: text)
        for hit in capitals.matches(in: text, range: NSRange(location: 0, length: original.length)).reversed() {
            let letter = hit.range(at: 2)
            result.replaceCharacters(in: letter, with: original.substring(with: letter).uppercased())
        }
        return result as String
    }

    private static func items(_ input: String) -> [String] {
        var source = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let marker = #"^[ \t]*(?:[-•*][ \t]+(?:\[[ xX]\][ \t]+)?|\d{1,3}[.)][ \t]+|\[[ xX]\][ \t]+)"#
        if source.contains("\n") {
            return source.components(separatedBy: .newlines).map {
                replace($0, marker, "").trimmingCharacters(in: .whitespaces)
            }.filter { !$0.isEmpty }
        }
        // Quoted or structured content should remain a single item.
        if source.range(of: #"[`"“”]|https?://|\b\S+@\S+"#, options: [.regularExpression, .caseInsensitive]) != nil { return [source] }
        source = replace(source, marker, "")
        if source.contains(";") || source.contains(", ") {
            let separator = source.contains(";") ? #";\s*"# : #",\s+"#
            let parts = replace(source, separator, "\n").components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let greeting = parts.first.map {
                ["hi", "hello", "hey", "dear", "good morning", "good afternoon"].contains($0.lowercased())
            } ?? false
            if !greeting && (source.contains(";") || (parts.count >= 3 && parts.allSatisfy({ $0.count <= 36 && !$0.contains(".") }))) {
                return parts
            }
        }
        let split = #"(?<=[.!?])[ \t]+(?=[\p{L}\x{E000}-\x{E3FF}])"#
        return replace(source, split, "\n").components(separatedBy: "\n")
    }
}
