import Foundation
import PersonalFlowContracts

public struct QuickTextReplacement {
    public let range: NSRange
    public let replacement: String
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
