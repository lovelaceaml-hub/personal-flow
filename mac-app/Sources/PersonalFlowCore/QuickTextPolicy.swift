import Foundation
import PersonalFlowContracts

public struct QuickTextReplacement {
    public let range: NSRange
    public let replacement: String
}

/// The snippets as they were last read, so that typing does not ask the database for every word.
public struct QuickTextEntries: Sendable {
    private var version: Int?
    private var entries: [SnippetEntry] = []

    public init() {}

    /// Every snippet, because one that is not Quick Text can still make a trigger ambiguous. Empty when no
    /// snippet is Quick Text. `load` runs only when a snippet was written since the last call, or when it failed.
    public mutating func current(version: Int, load: () throws -> [SnippetEntry]) -> [SnippetEntry] {
        if self.version != version {
            guard let all = try? load() else { return [] }
            entries = all.contains { $0.quickText == true && $0.deletedAt == nil } ? all : []
            self.version = version
        }
        return entries
    }
}

public enum QuickTextPolicy {
    /// Limit inspection to the current line near the insertion point.
    public static func match(value: String, selection: NSRange, snippets: [SnippetEntry]) -> QuickTextReplacement? {
        let source = value as NSString
        guard selection.length == 0, selection.location > 0, selection.location <= source.length else { return nil }
        let start = max(0, selection.location - 512)
        let prefix = source.substring(with: NSRange(location: start, length: selection.location - start))
        guard let delimiter = prefix.last, delimiter.isWhitespace || ",.!?;:".contains(delimiter) else { return nil }
        let line = prefix.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
        guard !line.contains("@"), !line.contains("://"), !line.contains("www."),
              !line.contains("`"), !line.contains("{"), !line.contains("}"),
              !line.contains("=>"), !line.contains(" = "), !line.contains("::"),
              !line.contains(" -> "), !line.contains(" == "), !line.contains("function "),
              !line.contains("func "), !line.contains("const "), !line.contains("let "),
              !line.contains("://"), !line.contains("\\") else { return nil }
        guard let match = SnippetExpansion.quickMatch(in: prefix, snippets: snippets) else { return nil }
        // A truncated prefix cannot establish the beginning of a token.
        guard start == 0 || match.range.location > 0 else { return nil }
        return QuickTextReplacement(range: NSRange(location: start + match.range.location, length: match.range.length),
                                 replacement: match.replacement)
    }

    public static func permitsApplication(_ bundle: String) -> Bool {
        let id = bundle.lowercased()
        guard !id.isEmpty else { return false }
        let blocked = ["terminal", "iterm", "warp", "xcode", "vscode", "cursor", "zed",
                       "sublime", "jetbrains", "1password", "keychain", "passwords", "bitwarden", "lastpass", "vim", "emacs"]
        return !blocked.contains { id.contains($0) }
    }
}
