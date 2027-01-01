import Foundation
import PersonalFlowContracts

/// Local transformations of an explicitly selected message.
enum QuickTextEdit: String, CaseIterable, Sendable {
    case cleanUp, paragraphs, bullets, numbered, checklist

    func apply(to input: String, protected: Set<String> = [], endsText: Bool = false) -> String {
        if self == .cleanUp {
            return LocalCleanup.clean(input, endsText: endsText) { Self.spell($0, $1, $2, protected: protected) }
        }
        return LocalCleanup.keepingLiterals(in: input, format)
    }

    private func format(_ input: String) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if self == .checklist && trimmed.split(separator: "\n").allSatisfy({ $0.hasPrefix("- [ ] ") || $0.hasPrefix("- [x] ") || $0.hasPrefix("- [X] ") }) { return input }
        let style: SmartFormatting.ListStyle? = switch self {
        case .numbered: .numbered
        case .bullets: .bullets
        case .checklist: .checklist
        case .paragraphs, .cleanUp: nil
        }
        if let style, let list = SmartFormatting.reformatList(trimmed, as: style) { return list }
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

    private static func spell(_ word: String, _ before: String, _ after: String, protected: Set<String>) -> String? {
        guard !protected.contains(TypingLexicon.normalized(word)), TypingLexicon.frequency(word) == nil else { return nil }
        return TapCorrection.decision(for: word, before: before, after: after, personalWords: protected,
                                      isKnownWord: { TypingLexicon.frequency($0) != nil })?.replacement
    }

    private static func replace(_ text: String, _ pattern: String, _ replacement: String) -> String {
        text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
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

/// The keyboard's Clean up, for the pages of the iPhone app.
public enum KeyboardCleanup {
    public static func clean(_ text: String, protected: Set<String>) -> String {
        QuickTextEdit.cleanUp.apply(to: text, protected: Set(protected.map(TypingLexicon.normalized)), endsText: true)
    }
}
