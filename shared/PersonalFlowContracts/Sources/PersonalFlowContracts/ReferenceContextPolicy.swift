import Foundation

/// What nearby field text may leave this Mac as `FieldContext.surroundingText`.
///
/// That text goes into the cloud polisher's system prompt as spelling/continuation
/// reference. Before 2026-11-30 the AX reader sent the WHOLE selection plus 300 characters
/// either side, uncapped: select a 40 KB config file full of keys, dictate, and all of it
/// was uploaded (adversarial review, 2026-11-30). Now:
///  - the total is hard-capped at `maxCharacters`,
///  - a long selection is left out (the dictation replaces it, so it is not context for
///    what comes next anyway); only text around it is kept,
///  - anything that looks like a credential is replaced with `[redacted]` before it leaves.
public enum ReferenceContextPolicy {

    /// Characters kept on each side of the insertion point / selection.
    public static let sideCharacters = 300
    /// A selection longer than this is not sent at all.
    public static let maxSelectionCharacters = 200
    /// Hard ceiling on the text we return, whatever the inputs.
    public static let maxCharacters = 700
    public static let redactionMarker = "[redacted]"

    /// - Parameters:
    ///   - text: the focused field's full value.
    ///   - selection: the selected range in UTF-16 units (AX `CFRange`), or nil if unknown.
    public static func window(text: String, selection: NSRange?) -> String {
        let ns = text as NSString
        let length = ns.length
        guard length > 0 else { return "" }

        let joined: String
        if let selection, selection.location != NSNotFound,
           selection.location >= 0, selection.location <= length {
            let selStart = selection.location
            let selEnd = min(length, selStart + max(0, selection.length))
            let before = substring(ns, from: max(0, selStart - sideCharacters), to: selStart)
            let after = substring(ns, from: selEnd, to: min(length, selEnd + sideCharacters))
            if selEnd - selStart <= maxSelectionCharacters {
                joined = before + substring(ns, from: selStart, to: selEnd) + after
            } else {
                joined = [before, "…", after].filter { !$0.isEmpty }.joined(separator: "\n")
            }
        } else {
            joined = substring(ns, from: max(0, length - 2 * sideCharacters), to: length)
        }
        return cap(redactSecrets(joined))
    }

    /// The iPhone keyboard's view of the field: text just before and after the cursor, which is
    /// all a keyboard can read. Same caps and redaction as the Mac window.
    public static func keyboardWindow(before: String?, after: String?) -> String {
        let b = String((before ?? "").suffix(sideCharacters))
        let a = String((after ?? "").prefix(sideCharacters))
        let joined = (b + a).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !joined.isEmpty else { return "" }
        return cap(redactSecrets(joined))
    }

    /// Replace anything that looks like a credential. Deliberately greedy: a false positive
    /// costs a spelling hint, a false negative uploads a key.
    public static func redactSecrets(_ input: String) -> String {
        var out = input
        // PEM blocks as a whole (they span lines); an unterminated one runs to the end.
        out = replace(#"-----BEGIN [A-Z0-9 ]+-----[\s\S]*?(?:-----END [A-Z0-9 ]+-----|\z)"#, in: out)
        // `api_key = value`, `"password": "value"`, `TOKEN=value`, `Authorization: Bearer x`.
        out = replace(
            #"(?i)((?:api[_-]?key|secret|token|passw(?:or)?d|pwd|authorization|bearer|credential|private[_-]?key|access[_-]?key)[A-Za-z0-9_\-]*["']?\s*[:=]\s*["']?)(?:bearer\s+)?[^\s"',;]{4,}"#,
            in: out, template: "$1" + redactionMarker
        )
        // Well-known key shapes, wherever they appear.
        let shapes = [
            #"sk-(?:ant-|proj-)?[A-Za-z0-9_\-]{16,}"#,        // Anthropic / OpenAI
            #"gh[pousr]_[A-Za-z0-9]{20,}"#,                    // GitHub
            #"github_pat_[A-Za-z0-9_]{20,}"#,
            #"gsk_[A-Za-z0-9]{20,}"#,                          // Groq
            #"xox[abprs]-[A-Za-z0-9\-]{10,}"#,                 // Slack
            #"AKIA[0-9A-Z]{16}"#,                              // AWS access key id
            #"AIza[0-9A-Za-z_\-]{30,}"#,                       // Google API key
            #"eyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{5,}"#, // JWT
            // Long unbroken hex runs (raw keys, AES keys, hashes).
            #"(?<![A-Za-z0-9])[A-Fa-f0-9]{32,}(?![A-Za-z0-9])"#,
            // Long mixed-case-plus-digit base64-ish runs. Ordinary words never qualify.
            #"(?<![A-Za-z0-9+/=_\-])(?=[A-Za-z0-9+/_\-]*[0-9])(?=[A-Za-z0-9+/_\-]*[A-Z])(?=[A-Za-z0-9+/_\-]*[a-z])[A-Za-z0-9+/_\-]{32,}={0,2}"#,
        ]
        for shape in shapes { out = replace(shape, in: out) }
        return out
    }

    private static func cap(_ s: String) -> String {
        let ns = s as NSString
        guard ns.length > maxCharacters else { return s }
        // Cut on a composed-character boundary at or before the limit.
        var end = maxCharacters
        let r = ns.rangeOfComposedCharacterSequence(at: end)
        if r.location < end { end = r.location }
        return ns.substring(to: end)
    }

    private static func substring(_ ns: NSString, from: Int, to: Int) -> String {
        guard to > from else { return "" }
        let range = ns.rangeOfComposedCharacterSequences(for: NSRange(location: from, length: to - from))
        return ns.substring(with: range)
    }

    private static func replace(_ pattern: String, in s: String, template: String = redactionMarker) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return s }
        return regex.stringByReplacingMatches(
            in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: template
        )
    }
}
