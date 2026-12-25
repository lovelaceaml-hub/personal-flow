"""Logs only times: when a keyboard loads, appears and has its word lists, and each key from lift to insertion."""
import sys
from pathlib import Path
root = Path(sys.argv[1])
core = "ios/KeyboardCore/Sources/KeyboardCore/"
now = "ProcessInfo.processInfo.systemUptime"


def change(name, *pairs):
    path = root / name
    text = path.read_text()
    for old, new in pairs:
        if text.count(old) != 1:
            sys.exit(f"{name}: {text.count(old)} times: {old[:60]}")
        text = text.replace(old, new)
    path.write_text(text)


change("ios/Keyboard/KeyboardViewController.swift",
       ("        super.viewDidLoad()\n", f'        super.viewDidLoad()\n        NSLog("PFOPEN load %.4f", {now})\n'),
       ("        super.viewDidAppear(animated)\n", f'        super.viewDidAppear(animated)\n        NSLog("PFOPEN appear %.4f", {now})\n'),
       ("        textDocumentProxy.insertText(text)\n", f'        textDocumentProxy.insertText(text)\n        NSLog("PFOPEN insert %.4f", {now})\n'))
change(core + "KeyboardRootView.swift",
       ("            TypingLexicon.prepare()\n", f'            NSLog("PFOPEN lists %.4f", {now})\n            TypingLexicon.prepare()\n'),
       ("            _ = SwipeDecoder.english\n        }\n", f'            _ = SwipeDecoder.english\n            NSLog("PFOPEN ready %.4f", {now})\n        }}\n'))
change(core + "SwipeTouchSurface.swift",
       ("                guard let tracking = touches.end(touch, at: point) else { continue }\n",
        '                guard let tracking = touches.end(touch, at: point) else { continue }\n                NSLog("PFOPEN lift %.4f", touch.timestamp)\n'))
