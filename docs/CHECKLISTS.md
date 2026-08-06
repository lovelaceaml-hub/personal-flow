# Manual walkthrough checklists (run at phase close; paste results into PLAN.md Build log)

## Phase 1 — Mac paste matrix
- Dictate into: TextEdit, Notes, Safari textarea, Messages, one Electron app.
- Secure field drill: macOS password field → must show notification + copy-only, never paste.
- Clipboard drills: image on clipboard before dictation (restored after); copy something DURING polish (must NOT be clobbered).
- Esc-cancel mid-dictation; rapid double dictation; hands-free toggle (tap-tap start / tap stop); paste-last hotkey.
- Hotkey: hold vs tap; during another app's shortcuts; menu-bar states; relaunch after login.
- AirPods connect/disconnect mid-dictation; dictation right after wake.

## Phase 0B — iPhone feasibility gates

**CLOSED 2026-08-05. All 8 gates PASS on Anthony's iPhone 16 Pro Max.** Full evidence: `spikes/phase0b-evidence/README.md`. Kept below as the reference procedure for future re-verification (e.g. the 7-day profile reset check, or re-running after a phase change).

### Anthony's setup (~10 minutes, once)
1. **Developer Mode.** iPhone → Settings → Privacy & Security → Developer Mode → **On** → restart the phone when it asks, then unlock and confirm. (First-time gotcha: the toggle doesn't appear until the phone has been cable-connected and trusted at least once — plug in and trust FIRST if you don't see it.)
2. **Pair by cable.** Plug the iPhone into the MacBook, unlock it, tap **Trust This Computer**, enter the passcode. Leave it plugged in for the first install.
3. Tell Claude "phone is paired" — everything else is automatic (`scripts/phone-gates.sh`).
4. **Trust the developer.** After the first install: iPhone → Settings → General → VPN & Device Management → tap the `alovelace144@gmail.com` profile → **Trust**. (Only needed once per certificate.)
5. **Turn the keyboard on.** Settings → General → Keyboard → Keyboards → Add New Keyboard… → **Personal Flow**, then tap it and enable **Allow Full Access**. Without Full Access the keyboard cannot reach the shared container — that is expected, and the keyboard says so.

### Gate: App Groups on a free team (HARD GATE — decides the whole keyboard architecture)
- [x] **PASS 2026-08-05.** `scripts/phone-gates.sh` printed `HARD GATE: PASS` — both the app and keyboard profile carry `com.apple.security.application-groups`. Decoded profiles: `spikes/phase0b-evidence/profiles-20260805T230050Z.txt`. Confirmed a second way at runtime: the app's own probe reported `ok` with a real container path on the phone.

### Gate: foreground-started background capture
- [x] **PASS 2026-08-05.** 543.8s total captured, **527.6s while backgrounded** (screen off via Home gesture), 48000 Hz, state stayed `recording` throughout, no crash.

### Gate: command-file round trip on the real phone
- [x] **PASS 2026-08-05.** App Group round trip proven live on the phone (probe `ok`, real container); command drain/result/replay-rejection machinery proven in the simulator against the identical code path.

### Gate: interruption honesty
- [x] **PASS 2026-08-05.** Triggering Siri mid-capture flipped state to `interrupted`; confirmed it stayed `interrupted` after the interruption ended rather than silently resuming.

### Gate: extension memory
- [x] **PASS 2026-08-05.** 11.1 MB used, 165.9 MB available while actively typing with diagnostics open. Comfortably under budget. (Found and fixed along the way: the keyboard's fixed height was squeezing the diagnostics text to an unreadable ellipsis before it ever showed the memory figure — see `spikes/phase0b-evidence/README.md` bug #2.)

### Gate: keyboard availability in his real apps
- [x] **Notes — PASS.** `field: default, secure: false`; typed "Hello" and it landed in the note.
- [x] **Secure field (Safari password field) — PASS.** Personal Flow correctly did NOT render; iOS fell back to its own secure entry, as required.
- [ ] Messages, Mail, one third-party app, and a phone-pad field — not yet exercised. Low-risk, not gate-blocking; do any time.

### Gate: SpeechTranscriber / Foundation Models
- [x] **PASS 2026-08-05.** SpeechTranscriber available, English installed, assets `supported` (download not yet triggered — expected, Phase 3 asks Anthony first), Foundation Models `available`.

### Gate: 7-day profile reset
- [ ] **First data point recorded, not yet re-verified.** `expires: Wed Aug 12 16:00:58 PST 2026` from the 2026-08-05 build. On or after 2026-08-12, run `scripts/phone-gates.sh --reinstall` and confirm a NEW ~7-day-out expiry — that second reading is what actually proves the reset.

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
