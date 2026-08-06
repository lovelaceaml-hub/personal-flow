# Setup Guide — Personal Flow

How to install, reinstall, or repair Personal Flow on this MacBook. Everything below uses
full paths so it can be pasted anywhere.

---

## What is installed

| Piece | Where | What it is |
|---|---|---|
| Background service | LaunchAgent `com.anthony.personal-flow` on port 8825 | Does the transcription and cleanup |
| Menu-bar app | `/Applications/Personal Flow.app` | The hotkey, the microphone, the typing |
| Your data | `~/.personal-flow/` | History database, logs, in-flight recordings |
| Models | Hugging Face cache | ~7.6 GB, pinned to exact revisions |

Nothing runs as root. Nothing listens on the network — the service binds `127.0.0.1` only.

---

## Install or reinstall (2 minutes)

**1. The background service.**

```bash
bash /Users/anthony/Projects/personal-flow/scripts/install-daemon.sh
```

It re-checks everything it depends on and refuses to finish if the service does not
actually answer. Safe to run as often as you like.

**2. The menu-bar app.**

```bash
bash /Users/anthony/Projects/personal-flow/scripts/build-macapp.sh
```

**3. Open it once.** `/Applications/Personal Flow.app`. macOS will ask for:

- **Microphone** — say yes. Without it there is no dictation.
- **Accessibility** — System Settings → Privacy & Security → Accessibility → add
  **Personal Flow**. Without it the hotkey cannot be seen and text cannot be typed.
- **Notifications** — optional; used to tell you when a password field blocked a paste.

**4. Start at login.** Use the menu-bar icon's "Start at login" toggle.

---

## Checking it works

```bash
bash /Users/anthony/Projects/personal-flow/scripts/smoke.sh
```

Under a minute. Green means the whole chain works, including one real dictation.

Or just open [http://127.0.0.1:8825](http://127.0.0.1:8825) — the pill at the top right
says **Ready** when everything is fine.

---

## If it stops working

**Service not answering:**

```bash
tail -50 ~/.personal-flow/logs/daemon.log
```

then re-run `install-daemon.sh`. The service restarts itself automatically; it deliberately
exits if a transcription ever wedges, because a restart is the only reliable way out.

**Hotkey stopped being seen:** macOS sometimes drops the Accessibility grant after an
update. Remove Personal Flow from System Settings → Privacy & Security → Accessibility,
then add it again.

**Personal Flow isn't listed under Privacy & Security → Microphone.** macOS only lists apps
it has actually asked about. If the app is missing from that list entirely, it was denied
before any prompt could happen — rebuild it, which re-applies the microphone entitlement:

```bash
bash /Users/anthony/Projects/personal-flow/scripts/build-macapp.sh
```

If it is still missing after that, clear the stale record and reopen the app:

```bash
tccutil reset Microphone com.anthony.personal-flow-menubar
```

**Models missing:**

```bash
bash /Users/anthony/Projects/personal-flow/scripts/fetch-models.sh
```

---

## For whoever works on this next

```bash
bash /Users/anthony/Projects/personal-flow/scripts/dev-daemon.sh
```

Development runs on port 8826 with its own database at `~/.personal-flow-dev`, so it can
never touch the live history. **Only launchd may bind 8825**, and nothing anywhere may
touch 8823 — that belongs to a different project.

Full check before finishing a piece of work:

```bash
bash /Users/anthony/Projects/personal-flow/scripts/verify.sh
```

---

## Removing it

```bash
launchctl bootout gui/$(id -u)/com.anthony.personal-flow
rm ~/Library/LaunchAgents/com.anthony.personal-flow.plist
rm -rf "/Applications/Personal Flow.app"
```

Your history stays in `~/.personal-flow/` until you delete that folder yourself.
