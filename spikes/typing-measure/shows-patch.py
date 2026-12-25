"""Logs only lengths: what the text proxy shows around each edit and in each report."""
import sys
from pathlib import Path
path = Path(sys.argv[1])
text = path.read_text()
show = '(textDocumentProxy.documentContextBeforeInput ?? "").utf16.count'
for old, new in [
    ("        textDocumentProxy.insertText(text)\n",
     f"        let was = {show}\n        textDocumentProxy.insertText(text)\n"
     f'        NSLog("PFSHOW insert %d %d %d %.3f", text.utf16.count, was, {show}, ProcessInfo.processInfo.systemUptime)\n'),
    ("        super.textDidChange(textInput)\n",
     f'        super.textDidChange(textInput)\n        NSLog("PFSHOW report 0 0 %d %.3f", {show}, ProcessInfo.processInfo.systemUptime)\n')]:
    if text.count(old) != 1:
        sys.exit("The keyboard's text calls have moved.")
    text = text.replace(old, new)
path.write_text(text)
