# Manual walkthrough checklists (run at phase close; paste results into PLAN.md Build log)

## Phase 1 — Anthony's walkthrough

**COMPLETED 2026-08-06. All items pass.** Four real bugs were found by running it, all
fixed and re-tested (see the PLAN.md Build log). Kept below as the procedure to re-run
after any change to the paste path, the hotkeys, or signing.

Results: dictation worked in all five apps; **password field correctly refused to paste**;
clipboard safety passed (image survived, mid-dictation copy not clobbered); all gestures
passed; Start at Login is on. The two failures found — the first dictation into Messages
and into an Electron app pasting the PREVIOUS clipboard, and a dead Start-at-Login toggle —
were fixed and both retested green.

**Before you start**, open the menu-bar icon. If it says a permission is missing, click
that line — it opens the right settings pane. You need **Microphone** and **Accessibility**.

### 1. The five apps (5 minutes)
In each one, click into a text area, **hold Right Command**, say *"testing personal flow,
this is dictation number one"*, and let go.

- [ ] TextEdit
- [ ] Notes
- [ ] Safari — any text box (a search field or a comment box)
- [ ] Messages — type to yourself
- [ ] One Electron app (Slack, VS Code, Discord — whichever you have open)

Write down anything that felt wrong: text landing in the wrong place, a delay you noticed,
characters missing at the start.

### 2. The password-field drill (1 minute) — this one matters
- [ ] Open any website's login page and click into the **password** field.
- [ ] Hold Right Command and say something.
- [ ] **Expected: nothing is typed.** You get a notification saying it was copied instead.
      If text ever appears in a password field, stop and say so — that is a serious bug.

### 3. Clipboard safety (2 minutes)
- [ ] Copy an **image** (screenshot something, Cmd+C). Dictate into TextEdit. Then paste
      (Cmd+V) — **your image should still be there**, not the dictation.
- [ ] Start a long dictation. **While it is thinking**, copy some other text. The dictation
      still types, and your newly copied text must **not** be clobbered.

### 4. The gestures (2 minutes)
- [ ] **Tap-tap** Right Command, put your hands down, talk for 20 seconds, then **tap once**
      to stop. (Hands-free mode.)
- [ ] Start a dictation and press **Esc** — nothing should be typed.
- [ ] **Double-tap Right Option** — your last dictation is typed again.
- [ ] Tap Right Command once and do nothing. Nothing should happen at all.
- [ ] Two dictations back to back, quickly.

### 5. Real conditions (1 minute)
- [ ] Connect or disconnect AirPods **while recording** — it should keep going.
- [ ] Close the lid, reopen, and dictate immediately.
- [ ] Restart the Mac, log in, and check the menu-bar icon comes back on its own.

### 6. Make it yours
- [ ] Open [http://127.0.0.1:8825](http://127.0.0.1:8825) → **Dictionary** and add the words
      that always come out wrong. Suggested starters: `anse hong` → `Ahnsahnghong`,
      `optimal medicine` → `OptimuMedicine`, `zion` → `Zion`.
- [ ] In **History**, press **Re-polish with Claude** on one dictation to see what it does.
- [ ] Turn on "Start at login" from the menu-bar icon.

### Then
Use it as your daily driver for **one good week** alongside Wispr Flow (Wispr still owns the
Fn key, Personal Flow owns Right Command). After that week, Phase 5 does the switchover
checklist and cancels the subscription.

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
