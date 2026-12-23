import Foundation

public enum SnippetCSV {
    public enum Failure: Error, LocalizedError {
        case invalid(String)
        public var errorDescription: String? {
            switch self { case .invalid(let message): return message }
        }
    }

    public enum Status: String, Sendable {
        case add = "Add", unchanged = "Unchanged", conflict = "Conflict", duplicate = "Duplicate", invalid = "Invalid"
    }

    public struct Row: Identifiable, Sendable {
        public let id: Int
        public let trigger: String
        public let status: Status
        public let entry: SnippetEntry?
    }

    public static func normalizedTrigger(_ value: String) -> String {
        value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    /// CSV requires a header with trigger and expansion. Quoted fields may contain commas and newlines.
    public static func preview(_ csv: String, existing: [SnippetEntry]) throws -> [Row] {
        guard csv.utf8.count <= 2_000_000 else { throw Failure.invalid("CSV exceeds 2 MB.") }
        let records = try parse(csv)
        guard let header = records.first else { throw Failure.invalid("CSV is empty.") }
        let names = header.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        guard Set(names).count == names.count,
              let triggerIndex = names.firstIndex(of: "trigger"),
              let expansionIndex = names.firstIndex(of: "expansion") else {
            throw Failure.invalid("CSV needs unique trigger and expansion headers.")
        }
        let active = existing.filter { $0.deletedAt == nil }
        var seen = Set<String>()
        return records.dropFirst().enumerated().map { offset, fields in
            let number = offset + 2
            guard fields.count == names.count else { return Row(id: number, trigger: "", status: .invalid, entry: nil) }
            let trigger = fields[triggerIndex].trimmingCharacters(in: .whitespacesAndNewlines)
            let expansion = fields[expansionIndex]
            let key = normalizedTrigger(trigger)
            guard !key.isEmpty, !expansion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return Row(id: number, trigger: trigger, status: .invalid, entry: nil)
            }
            guard seen.insert(key).inserted else { return Row(id: number, trigger: trigger, status: .duplicate, entry: nil) }
            let matches = active.filter { normalizedTrigger($0.trigger) == key }
            guard matches.count <= 1 else { return Row(id: number, trigger: trigger, status: .conflict, entry: nil) }
            if var prior = matches.first {
                if prior.expansion == expansion { return Row(id: number, trigger: trigger, status: .unchanged, entry: nil) }
                // A changed expansion needs a fresh Quick Text opt-in.
                prior.quickText = false
                prior.expansion = expansion
                prior.updatedAt = Date()
                return Row(id: number, trigger: trigger, status: .conflict, entry: prior)
            }
            return Row(id: number, trigger: trigger, status: .add, entry: SnippetEntry(trigger: trigger, expansion: expansion))
        }
    }

    static func parse(_ input: String) throws -> [[String]] {
        let chars = Array(input.unicodeScalars)
        var rows: [[String]] = [], row: [String] = [], field = ""
        var quoted = false, closed = false, started = false
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if i == 0 && c == "\u{FEFF}" { i += 1; continue }
            if quoted {
                if c == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" {
                        field.unicodeScalars.append(c); i += 1
                    } else { quoted = false; closed = true }
                } else { field.unicodeScalars.append(c) }
            } else if c == "," {
                row.append(field); field = ""; closed = false; started = true
            } else if c == "\n" || c == "\r" {
                row.append(field); rows.append(row)
                row = []; field = ""; closed = false; started = false
                if c == "\r" && i + 1 < chars.count && chars[i + 1] == "\n" { i += 1 }
            } else if c == "\"" && field.isEmpty && !closed {
                quoted = true; started = true
            } else {
                guard !closed, c != "\"" else { throw Failure.invalid("Malformed CSV quoting.") }
                field.unicodeScalars.append(c); started = true
            }
            i += 1
        }
        guard !quoted else { throw Failure.invalid("Unclosed CSV quote.") }
        if started || !row.isEmpty || closed { row.append(field); rows.append(row) }
        return rows
    }
}

public extension VocabEntry {
    /// Lines of `misheard,correct`, or one term each, with an optional `wrong,correct` header.
    static func parseCSV(_ csv: String) throws -> [VocabEntry] {
        try SnippetCSV.parse(csv).compactMap { row in
            let fields = row.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard fields.first?.lowercased() != "wrong" || fields.count < 2 else { return nil }
            let correct = fields.count > 1 ? fields.dropFirst().joined(separator: ", ") : fields.first ?? ""
            guard !correct.isEmpty else { return nil }
            return VocabEntry(wrong: fields.count > 1 ? fields[0] : "", correct: correct)
        }
    }
}
