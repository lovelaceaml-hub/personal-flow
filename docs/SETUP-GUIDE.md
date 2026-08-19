# Setup Guide — Personal Flow

> **Current status:** “What is installed” below reflects the historical Phase 4 install.
> Production must not be reinstalled before Step 15A; the quality-parity worktree and
> dependency-only toolchain are the only development surface. `scripts/install-daemon.sh`,
> `scripts/serve-phone.sh`, and `scripts/build-macapp.sh` now refuse outside the Step 15A
> cutover.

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
| Phone access | `tailscale serve --https=8444` → `127.0.0.1:8825` | Lets the iPhone reach the service over the tailnet |
| iPhone app + keyboard | `Personal Flow` on the phone, bundle `com.anthony.personalflow` | The custom keyboard and the app that holds the microphone session |

Nothing runs as root. **The service still binds `127.0.0.1` only** — Tailscale terminates
the connection on your private network and forwards it to loopback, so nothing is exposed
to the internet, and every phone request needs a device token.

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

**5. Phone access** (only needed once, or if it ever stops working).

```bash
bash /Users/anthony/Projects/personal-flow/scripts/serve-phone.sh
```

It refuses to touch port 8444 if another project is already using it, and it prints the
exact address to open on the iPhone. To stop sharing:
`bash /Users/anthony/Projects/personal-flow/scripts/serve-phone.sh --off`

Then pair the phone: Mac → [http://127.0.0.1:8825](http://127.0.0.1:8825) → **Phone** →
**Show pairing code**, and type the six digits on the phone. Full steps in
[CHECKLISTS.md](CHECKLISTS.md#phase-2--anthonys-phone-setup-about-6-minutes-all-on-the-iphone).

**6. The iPhone app and keyboard.** Plug the iPhone in (or leave it on the same Wi-Fi once
it has been paired to Xcode at least once), then:

```bash
bash /Users/anthony/Projects/personal-flow/scripts/phone-gates.sh
```

That builds both targets, decodes the provisioning profiles so the App Group entitlement is
verified rather than assumed, and installs the app. Setup on the phone itself — pairing,
adding the keyboard, Full Access — is in
[CHECKLISTS.md](CHECKLISTS.md#phase-3--anthonys-iphone-walkthrough-about-12-minutes-all-on-the-iphone).

**The free Apple account gives seven-day profiles.** When the app suddenly refuses to open,
that is why. Re-run the command above with `--reinstall`; automating it is Phase 5.

---

## Checking it works

```bash
bash /Users/anthony/Projects/personal-flow/scripts/smoke.sh
```

Under a minute. Green means the whole chain works, including one real dictation.

For the iPhone's networking specifically — pairing, the token gate, the upload, the
idempotent retry, all against the real service over the real tailnet:

```bash
bash /Users/anthony/Projects/personal-flow/scripts/verify-iphone-path.sh
```

It creates a throwaway paired device and one dictation, then deletes both. It does not
touch the phone; the microphone, the keyboard and the shared container are only provable on
the device itself, which is what the Phase 3 checklist covers.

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

**The phone can't reach the Mac.** Check Tailscale is on and running on both devices, then:

```bash
bash /Users/anthony/Projects/personal-flow/scripts/serve-phone.sh
```

It prints the real address, and `smoke.sh` checks the same thing every session (it verifies
the page answers over the tailnet *and* that the door is still shut without a token).

**The phone shows an old version of the page.** It should not — the daemon now tells the
browser to revalidate. If it happens anyway, on the iPhone: Settings → Apps → Safari →
Clear History and Website Data, then reopen the page and pair again.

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
