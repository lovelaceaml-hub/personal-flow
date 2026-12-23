import Foundation

/// Text that must stay exactly as typed. Tap correction, missing spaces,
/// sentence repairs and smart punctuation all share this one check.
enum LiteralContext {
    /// `before` ends with the token in question. An address, path or symbol
    /// protects its own token only. Open code protects the rest of its line.
    static func protects(before: String, after: String? = nil) -> Bool {
        let line = before.suffix(160).reversed().prefix(while: { !$0.isNewline })
        // `line` is reversed, so the token comes first.
        let token = String(line.prefix(while: { !$0.isWhitespace }).reversed())
            + (after ?? "").prefix(while: { !$0.isWhitespace })
        if token.contains(where: { "`{}=<>/\\@#_".contains($0) }) || token.lowercased().contains("www.") { return true }
        guard line.contains(where: { "`{=<".contains($0) }) else { return false }
        return isOpenCode(String(line.reversed()))
    }

    private static func isOpenCode(_ line: String) -> Bool {
        if line.filter({ $0 == "`" }).count % 2 == 1 { return true }
        if let open = line.lastIndex(of: "{"), !line[open...].contains("}") { return true }
        // An unfinished tag, not an emoticon such as <3.
        if let open = line.lastIndex(of: "<"), let next = line[open...].dropFirst().first,
           next.isLetter || next == "/", !line[open...].contains(">") { return true }
        return line.split(whereSeparator: \.isWhitespace).contains { word in
            word.contains("=") && word.allSatisfy { "=:!+-<>".contains($0) }
        }
    }
}
