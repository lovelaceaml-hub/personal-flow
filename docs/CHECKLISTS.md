# Manual walkthrough checklists (run at phase close; paste results into PLAN.md Build log)

## Phase 1 — Mac paste matrix
- Dictate into: TextEdit, Notes, Safari textarea, Messages, one Electron app.
- Secure field drill: macOS password field → must show notification + copy-only, never paste.
- Clipboard drills: image on clipboard before dictation (restored after); copy something DURING polish (must NOT be clobbered).
- Esc-cancel mid-dictation; rapid double dictation; hands-free toggle (tap-tap start / tap stop); paste-last hotkey.
- Hotkey: hold vs tap; during another app's shortcuts; menu-bar states; relaunch after login.
- AirPods connect/disconnect mid-dictation; dictation right after wake.

## Phase 0B — iPhone feasibility gates

### Anthony's setup (~10 minutes, once)
1. **Developer Mode.** iPhone → Settings → Privacy & Security → Developer Mode → **On** → restart the phone when it asks, then unlock and confirm.
2. **Pair by cable.** Plug the iPhone into the MacBook, unlock it, tap **Trust This Computer**, enter the passcode. Leave it plugged in for the first install.
3. Tell Claude "phone is paired" — everything else is automatic (`scripts/phone-gates.sh`).
4. **Trust the developer.** After the first install: iPhone → Settings → General → VPN & Device Management → tap the `alovelace144@gmail.com` profile → **Trust**. (Only needed once per certificate.)
5. **Turn the keyboard on.** Settings → General → Keyboard → Keyboards → Add New Keyboard… → **Personal Flow**, then tap it and enable **Allow Full Access**. Without Full Access the keyboard cannot reach the shared container — that is expected, and the keyboard says so.

### Gate: App Groups on a free team (HARD GATE — decides the whole keyboard architecture)
- [ ] `scripts/phone-gates.sh` prints `HARD GATE: PASS` (both the app and the keyboard profile carry `com.apple.security.application-groups`).
- [ ] Decoded profiles archived under `spikes/phase0b-evidence/profiles-*.txt`.
- **If it fails:** stop. The keyboard architecture is dead on a free team. Fallback = web app + Shortcut + paste-helper keyboard; Anthony re-decides whether $99/year revives it. Do not start Phase 3.

### Gate: foreground-started background capture
- [ ] Open Personal Flow, tap **Start capture**. "Captured" starts climbing.
- [ ] Press the Home gesture to send the app to the background. Wait 30 seconds. Reopen.
- [ ] **"…while backgrounded" is greater than 0** and roughly matches the time off screen. That is the gate.
- [ ] Lock the screen for 30 s and reopen — capture still running.

### Gate: command-file round trip on the real phone
- [ ] With a session open, switch to Notes, choose the Personal Flow keyboard, tap the **mic** key.
- [ ] The app processes the command ("Commands processed" increments) and the keyboard leaves "Starting…".
- [ ] Kill the app from the app switcher, then tap the mic again → keyboard shows **"Open Personal Flow to start a session"** within ~1.5 s. It must NOT hang or pretend.

### Gate: interruption honesty
- [ ] Start capture, then get a phone call (or trigger Siri).
- [ ] App state becomes `interrupted` and stays there — nothing silently resumes.
- [ ] Keyboard shows the dead-session message rather than a spinner.

### Gate: extension memory
- [ ] In the keyboard, tap the ⓘ button. Note `memory:` used / available.
- [ ] Type a few sentences, switch planes (123 / #+=), dictate once, re-check. Record the peak.
- [ ] Peak must stay comfortably under the available figure. If it is close, SwiftUI in the keyboard is the suspect — record it and raise it before Phase 3.

### Gate: keyboard availability in his real apps
Check the keyboard appears, and record what the ⓘ `field:` line says, in each:
- [ ] Messages  - [ ] Notes  - [ ] Safari (a normal text field)  - [ ] Mail  - [ ] one third-party app he actually uses
- [ ] **Secure field** (any password field): expect iOS to swap to the system keyboard — custom keyboards are blocked there. Record what actually happens.
- [ ] **Phone-pad field** (Phone app keypad, or a phone-number field): record what appears.

### Gate: SpeechTranscriber / Foundation Models
- [ ] In the app, tap **Collect capability report**, then the share button → save/send the text.
- [ ] Record: SpeechTranscriber available?, English installed?, asset status, Foundation Models availability.

### Gate: 7-day profile reset
- [ ] Note `expires:` from the first run of `scripts/phone-gates.sh`.
- [ ] Later, run `scripts/phone-gates.sh` again (over Wi-Fi, no cable) and confirm a NEW `expires:` roughly 7 days out. This is what Phase 5's re-sign automation depends on; if it does not reset, say so before building that automation.

## Phase 3 — iPhone keyboard
- Typing feel: latency, autocapitalize, double-space period, globe switch, dark mode.
- Dictation into iMessage, Notes, Safari field, one third-party app.
- All three insert scenarios: same-instance auto-insert, changed-field "Insert" button, dead-session state.
- Phone-call interruption mid-session → honest dead-session state. Airplane mode → offline fallback text (marked unpolished).
- Session expiry → "needs session" pill. Memory gauge under cap.

## Phase 4 — Command Mode
- Rewrite drills in TextEdit/Notes/Safari; Esc cancels; empty selection → notify; secure field → refuses.

(Boxes get checked with dates + notes in the Build log, not here.)
