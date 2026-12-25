"""Prints why the two in-place microphone checks fail. Counts, times and phases only."""
import sys
from pathlib import Path
path = Path("ios/KeyboardCore/Sources/KeyboardCore/KeyboardSelfTest.swift")
text = path.read_text()
now = "ProcessInfo.processInfo.systemUptime"


def change(old, new, count=1):
    global text
    if text.count(old) != count:
        sys.exit(f"{text.count(old)} times: {old[:70]}")
    text = text.replace(old, new)


say = '''fputs("MIC \\(NAME) \\(String(format: "%.2f", ProcessInfo.processInfo.systemUptime - micBegan))s ready \\(input.isMicrophoneReady) phase \\(String(describing: input.phase).prefix(60)) heard \\(String(format: "%.2f", input.recordedSeconds)) app \\(String(describing: app.current?.phase)) live \\(HiddenCapture.live != nil)\\n", stderr)'''
item = '''fputs("MIC \\(NAME) item \\(database.historyItem(id: own).map { "\\($0.state) retry \\($0.canRetry) needs \\($0.needsRetry)" } ?? "none")\\n", stderr)'''


def line(name, form=say):
    return form.replace("\\(NAME)", name)


for check in ("inPlaceCancelKeeps", "inPlaceControl"):
    change(f'        checks["{check}"] = false\n', f'        checks["{check}"] = false\n        let micBegan{check} = {now}\n        defer {{ _ = micBegan{check} }}\n')
    change(f'            checks["{check}"] = await waitFor {{\n',
           f'            {line(check + " asked").replace("micBegan", "micBegan" + check)}\n            checks["{check}"] = await waitFor {{\n')
change('''            let shown = input.continuousID == own
''', f'''            let shown = input.continuousID == own
            {line("inPlaceCancelKeeps before").replace("micBegan", "micBeganinPlaceCancelKeeps")}
''')
change('''&& shown && app.current == nil && database.historyItem(id: own)?.needsRetry == false
''', f'''&& shown && app.current == nil && database.historyItem(id: own)?.needsRetry == false
            {line("inPlaceCancelKeeps after shown " + chr(92) + "(shown)").replace("micBegan", "micBeganinPlaceCancelKeeps")}
            {line("inPlaceCancelKeeps", item)}
''')
change('''            } && asked && app.current == nil
            input.clearFailure()
''', f'''            }} && asked && app.current == nil
            {line("inPlaceControl after asked " + chr(92) + "(asked)").replace("micBegan", "micBeganinPlaceControl")}
            {line("inPlaceControl", item)}
            input.clearFailure()
''')
change('''        // The Dictate control ends the keyboard's own recording''', f'''        {line("keeps over").replace("micBegan", "micBeganinPlaceCancelKeeps")}
        // The Dictate control ends the keyboard's own recording''')
change('''        // Switched off while no keyboard shows it''', f'''        {line("control over").replace("micBegan", "micBeganinPlaceControl")}
        // Switched off while no keyboard shows it''')
path.write_text(text)
