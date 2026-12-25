"""Changes the checked out keyboard for one version of the comparison."""
import sys
from pathlib import Path
core = Path("ios/KeyboardCore/Sources/KeyboardCore")


def change(name, *pairs):
    path = core / name
    text = path.read_text()
    for old, new in pairs:
        if text.count(old) != 1:
            sys.exit(f"{name}: {text.count(old)} times: {old[:60]}")
        text = text.replace(old, new)
    path.write_text(text)


version = sys.argv[1]
if version != "main":
    change("LateHost.swift", ("    private var unsureUntil = -TimeInterval.infinity\n", '''    private var unsureUntil = -TimeInterval.infinity
    func trace(_ live: KeyboardDocument, _ edits: Int, _ word: String?, _ key: String) {
        let now = ProcessInfo.processInfo.systemUptime
        fputs("TRACE \\(key) at \\(String(format: "%.3f", now)) shows [\\(live.before)] expects [\\(expected(at: live, edits: edits).before)] word [\\(word ?? "none")] behind \\(isBehind(at: live, edits: edits)) unsure \\(now < unsureUntil) old \\(past.filter { $0.until >= now }.map { "[\\($0.document.before)]\\($0.isOver ? " over" : "") \\(String(format: "%.2f", now - $0.until + Self.patience))" })\\n", stderr)
    }
'''))
    change("KeyboardRootView.swift",
           ("        if punctuation && expandQuickText(boundary: ch) { return }\n",
            "        if let shown = currentDocument { lateHost.trace(shown, target?.editCount ?? 0, typedToken?.literal, ch) }\n"
            "        if punctuation && expandQuickText(boundary: ch) { return }\n"),
           ('        if expandQuickText(boundary: " ") { return }\n',
            '        if let shown = currentDocument { lateHost.trace(shown, target.editCount, typedToken?.literal, "Space") }\n'
            '        if expandQuickText(boundary: " ") { return }\n'))
    change("KeyboardRootView.swift",
           ("    private func replaceSuffix(_ old: String, with new: String) -> KeyboardEditReceipt? {\n",
            "    private func replaceSuffix(_ old: String, with new: String) -> KeyboardEditReceipt? {\n"
            "        if let shown = currentDocument { lateHost.trace(shown, target?.editCount ?? 0, old + \">\" + new, \"replace\") }\n"),
           ("    private func undoCorrection() {\n",
            "    private func undoCorrection() {\n"
            "        fputs(\"UNDO has \\(pending.correction != nil) remove [\\(pending.correction?.remove ?? \"\")] text [\\(target?.textBeforeCursor ?? \"\")]\\n\", stderr)\n"),
           ("    private func dismissCorrection() {\n",
            "    private func dismissCorrection() {\n"
            "        if pending.correction != nil { fputs(\"DISMISS\\n\" + Thread.callStackSymbols[1...4].joined(separator: \"\\n\") + \"\\n\", stderr) }\n"))
