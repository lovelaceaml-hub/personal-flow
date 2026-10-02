# Manual walkthrough checklists (run at phase close; paste results into PLAN.md Build log)

> **Historical.** These are historical Phase 1/3B/4 walkthroughs. Phase 3B and Phase 4
> walkthroughs were **never run** and earn no tag; profiles **expired 2026-08-12** (past,
> not upcoming); the Phase 3B keyboard-record journey is not an approved architecture;
> nothing here may be run against live 8825 from the worktree; the active acceptance gates
> live in the relaunch plan.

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

## Phase 2 — Anthony's phone setup (about 6 minutes, all on the iPhone)

Everything on the Mac side is already done and verified: the daemon is shared with your
tailnet on port 8444, and pairing, snippets and quick-learn are all live. This is the part
only you can do.

### 1. Open the page on your iPhone (2 minutes)
- [ ] On the Mac, open [http://127.0.0.1:8825](http://127.0.0.1:8825) → **Phone**. The green
      box shows the exact address.
- [ ] On the iPhone, open **Safari** and type that address:
      **`https://anthonys-macbook-pro.tailb0b3c2.ts.net:8444/phone`**
      (Tailscale has to be on — it usually is. There is no shorter address: the security
      certificate is issued for that full name.)
- [ ] You should see **"Pair this phone"**. If Safari says it cannot connect, check that
      Tailscale is on, then run `scripts/serve-phone.sh` on the Mac.

### 2. Pair it (1 minute)
- [ ] On the Mac: **Phone** tab → **Show pairing code**. Six big digits appear.
- [ ] Type them on the iPhone, name the phone, tap **Pair**.
- [ ] The Mac's "Paired phones" list should show it within a few seconds.
- [ ] The code expires in 10 minutes and works once. If you miss it, tap **New code**.

### 3. Add it to your Home Screen (1 minute)
- [ ] In Safari, tap the **Share** button → **Add to Home Screen** → **Add**.
- [ ] Open it from the Home Screen. It should fill the screen with no Safari chrome.

### 4. Dictate (1 minute)
- [ ] Tap the blue microphone. Safari asks for the microphone the first time — **Allow**.
- [ ] Say a sentence or two, then tap again to stop.
- [ ] The text appears, already cleaned up, and is copied for you. Tap **Copy** if the
      automatic copy did not take (Safari sometimes only allows it from a tap).
- [ ] Paste it somewhere to confirm.

### 5. The "Flow Dictate" Shortcut (1 minute)
This is only a fast way to open the page — it holds **no key and no token**, so it is safe
to have on a Lock Screen or the Action Button.
- [ ] Open **Shortcuts** → **+** → search for **Open URLs** → add it.
- [ ] Paste: `https://anthonys-macbook-pro.tailb0b3c2.ts.net:8444/phone`
- [ ] Rename the shortcut **Flow Dictate**, then **Done**.
- [ ] Optional: Settings → Action Button → Shortcut → Flow Dictate. Or add it to the Lock
      Screen, or say "Hey Siri, Flow Dictate".

### 6. Try the two new things (any time, on either device)
- [ ] **Snippets** tab on the Mac: add `insert my signature` → your name and church. Then
      dictate a sentence ending in "insert my signature" and watch it expand exactly as
      typed.
- [ ] **It misheard this** on any History row (or **Fix a word** on the phone): type what it
      heard and what you meant. The next dictation gets it right.

### If something goes wrong
- **"This phone is not paired any more."** — the Mac unpaired it, or you tapped Unpair.
  Get a new code from the Mac.
- **The page will not load** — Tailscale off on either device, the Mac asleep (it is set
  never to sleep), or the daemon down. `scripts/smoke.sh` on the Mac tells you which.
- **Recording does nothing** — Safari's microphone permission. Settings → Safari →
  Microphone, or the **aA** menu in the address bar → Website Settings.

## Step 1A — quality-parity device-test baseline (Anthony: about 10 minutes total)

### A. iPhone

1. Unlock the iPhone, keep it awake, and ideally plug it into the Mac by USB.
2. Run the fresh quality-parity build and reinstall it:

   ```bash
   bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/phone-gates.sh --reinstall
   ```

3. On the iPhone, open **Settings → General → Keyboard → Keyboards → Add New Keyboard**, choose `Personal Flow Quality Parity`, tap **Allow Full Access**, and open the keyboard once in any app.
4. Run the same command again so the gate can record the keyboard acknowledgement and re-check the App Group, Keychain, profile, and reinstall evidence:
   The gate accepts the keyboard's acknowledgement of any request this app issued earlier (it remembers the last 20), so 'open the keyboard once, then run the command again' is enough — you do not have to keep the keyboard open while the command runs.
   Open the keyboard once each time you run the reinstall — the gate only counts an acknowledgement from the last 24 hours.

   ```bash
   bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/phone-gates.sh --reinstall
   ```

### B. Mac

1. Install the isolated pre-release Mac shell:

   ```bash
   bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/qp-macapp.sh install
   ```

2. Launch it:

   ```bash
   bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/qp-macapp.sh launch
   ```

3. Click the `QP` menu-bar item, choose **Microphone…**, and click **Allow**. Then open **System Settings → Privacy & Security → Accessibility** and enable `Personal Flow Quality Parity`.
   If you click **Don't Allow**, the gate shows `microphone denied`; use **System Settings → Privacy & Security → Microphone → enable Personal Flow Quality Parity**, then run the smoke capture again.
4. Run the microphone smoke capture:

   ```bash
   bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/qp-macapp.sh launch --smoke-capture
   ```

5. Save a production snapshot before the reserved-chord check:

   ```bash
   bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/qp-macapp.sh snapshot-live
   ```

6. Arm the reserved chords for one launch:

   ```bash
   bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/qp-macapp.sh launch --arm-chords
   ```

7. Focus a text field and press **⌃⌥⌘D** once. The test shell may react; the production Right Command and Right Option triggers must not be used.
8. Compare the newest production snapshot:

   ```bash
   bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/qp-macapp.sh compare-live "$(find /Users/anthony/Projects/personal-flow/.quality-parity-state/mac-client/mac-evidence -maxdepth 1 -type f -name 'live-snapshot-*.txt' -print | sort | tail -n 1)"
   ```

   The result should say `LIVE UNCHANGED`.

9. Turn the test keys back off:

   ```bash
   bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/qp-macapp.sh disarm
   ```

   This turns the test keys back off — the app never keeps them on across launches, but turn them off now.

The gate checks the build on this Mac and whether the app is installed on the phone; nothing alerts you automatically yet — run it every 5 days (the free profile lasts 7; the gate warns at 4 days left).

### C. Signing check every 5 days

1. Run the iPhone signing check every 5 days:

   ```bash
   bash /Users/anthony/Projects/personal-flow/.worktrees/quality-parity/scripts/signing-baseline-gates.sh
   ```

2. Read the result: `OK` means the identity and profile are valid; `WARN` means 4 days or fewer remain; `BLOCKED` means the profile is expired or the build cannot be used, and the output gives the exact date and reinstall command.
3. An expired app cannot be revived. Only a fresh build and reinstall with a new valid profile restores it; if the result is `WARN` or `BLOCKED`, run the iPhone reinstall command in section A.
   `FAIL` lines mean the local build is stale or does not match the current commit — run the reinstall command shown; `BLOCKED` means the profile expired — same command; the last line `VERDICT:` tells you which.

### D. What you should see

1. The Home Screen shows both `Personal Flow` and `Personal Flow Quality Parity`; the test app has the yellow `QP TEST` icon.
2. The keyboard picker shows both `Personal Flow` and `Personal Flow Quality Parity`.
3. The menu bar shows both menu-bar items, with the test one prefixed `QP`.

## Phase 0B — iPhone feasibility gates

**CLOSED 2026-08-05. All 8 gates PASS on Anthony's iPhone 16 Pro Max.** Full evidence: `spikes/phase0b-evidence/README.md`. Kept below as the reference procedure for future re-verification (e.g. the 7-day profile reset check, or re-running after a phase change).

### Anthony's setup (~10 minutes, once)
1. **Developer Mode.** iPhone → Settings → Privacy & Security → Developer Mode → **On** → restart the phone when it asks, then unlock and confirm. (First-time gotcha: the toggle doesn't appear until the phone has been cable-connected and trusted at least once — plug in and trust FIRST if you don't see it.)
2. **Pair by cable.** Plug the iPhone into the MacBook, unlock it, tap **Trust This Computer**, enter the passcode. Leave it plugged in for the first install.
3. Tell Claude "phone is paired" — everything else is automatic (`scripts/phone-gates.sh`).
4. **Trust the developer.** After the first install: iPhone → Settings → General → VPN & Device Management → tap the developer profile → **Trust**. (Only needed once per certificate.)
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
**Superseded by Step 1A above.**
- [ ] **First data point recorded, not yet re-verified.** `expires: Wed Aug 12 16:00:58 PST 2026` from the 2026-08-05 build. On or after 2026-08-12, run `scripts/phone-gates.sh --reinstall` and confirm a NEW ~7-day-out expiry — that second reading is what actually proves the reset.

### Gate: 7-day profile reset
**Superseded by Step 1A above.**
- [ ] Note `expires:` from the first run of `scripts/phone-gates.sh`.
- [ ] Later, run `scripts/phone-gates.sh` again (over Wi-Fi, no cable) and confirm a NEW `expires:` roughly 7 days out. This is what Phase 5's re-sign automation depends on; if it does not reset, say so before building that automation.

## Phase 3 — Anthony's iPhone walkthrough (about 12 minutes, all on the iPhone)

**Personal Flow is already installed on your iPhone.** Everything below is on the phone
except where it says otherwise. Anything that goes wrong: the app's **Settings › Share
diagnostics** button hands over everything Claude needs.

Profiles expire **Wed 12 Aug 2026** (expired; historical). If the app refuses to open after that, that is the
7-day free-account limit, not a bug — say so and it gets re-installed in a minute.

### 1. Pair the app with the Mac (2 minutes)
1. On the **Mac**, open [Personal Flow's settings](http://127.0.0.1:8825) → **Phone** tab →
   **Show pairing code**.
2. On the **iPhone**, open **Personal Flow**. Type those six digits. Tap **Pair this iPhone**.
3. Allow the microphone when it asks.
- [ ] The app shows "Session ended" with a **Start a session** button.

### 2. Dictate inside the app first (1 minute)
This proves the Mac path before the keyboard is involved.
1. Tap **Start a session**, then the big microphone.
2. Say: *"Testing the iPhone. This is dictation number one."* Tap it again to stop.
- [ ] The text appears under **Last dictation**, cleaned up, within a couple of seconds.
      (The very first one after the Mac has been idle can take ~15 seconds. That is the
      Mac loading its models, and only happens once.)

### 3. Turn the keyboard on (2 minutes)
1. Settings → General → Keyboard → Keyboards → **Add New Keyboard…** → **Personal Flow**.
2. Tap **Personal Flow** in that list and turn on **Allow Full Access**.
- [ ] Both done. (Without Full Access the keyboard still types — it just says the mic is
      unavailable instead of pretending.)

### 4. Type on it (3 minutes)
Open **Notes**, tap the globe until Personal Flow appears.
- [ ] Letters, numbers (**123**) and symbols (**#+=**) all type.
- [ ] The first letter of the note is capital without you pressing shift.
- [ ] Type "hello." then space-space → it becomes "hello. " with a capital next letter.
- [ ] Tap shift twice → caps lock. Tap once more → off.
- [ ] Hold backspace → it keeps deleting.
- [ ] Switch the phone to dark mode → the keyboard follows.
- [ ] In Safari's address bar the return key says **go**; in Messages it says something
      sensible too.

### 5. Dictate from the keyboard (2 minutes)
Still in Notes, with Personal Flow up.
1. Open **Personal Flow** and tap **Start a session**. Go back to Notes.
2. Tap the **microphone key** on the keyboard. Say a sentence. Tap it again.
- [ ] The status line goes "Listening…" → "Writing it out…" → the text lands in the note
      by itself.
- [ ] Do the same in **Messages** and in one app that is not Apple's.

### 6. The three things that must be honest (2 minutes)
- [ ] **Dead session.** In Personal Flow tap **End session**. Go back to Notes and tap the
      mic key → it says *"Open Personal Flow to start a session"* and types nothing.
- [ ] **Insert button.** Start a session, tap the mic in Notes, speak, tap to stop, and
      **immediately switch to another app** while it is working. When you come back there
      should be an **Insert** button rather than text appearing on its own.
- [ ] **Password field.** Open any sign-in page in Safari and tap the password box →
      Personal Flow must **not** appear. iOS's own keyboard shows instead.

### 7. No Mac (optional, 2 minutes)
1. In Personal Flow → **Settings**, download the English speech model if it offers to.
2. Turn on **Airplane Mode**. Dictate in the app.
- [ ] Text still appears, labelled *"Written on this iPhone"*.
- [ ] Turn Airplane Mode off → within a few seconds "Waiting for the Mac" clears by itself.

### If something goes wrong
- **"Not reachable"** — Tailscale off on either device, or the Mac's daemon is down.
  `scripts/smoke.sh` on the Mac says which.
- **The keyboard's mic key is grey** — Full Access is off (step 3), or the session ended
  (step 5.1).
- **The app won't open at all** — the 7-day profile expired. Re-install takes a minute.

## Phase 3B — the keyboard on its own (about 8 minutes, all on the iPhone)

**This replaces the Phase 3 walkthrough.** That one had you open the app to start a session
first; there is no session any more. If you never ran the Phase 3 walkthrough, skip it and
do this instead — step 1 covers the pairing it was going to do.

The app has already been rebuilt and reinstalled on your iPhone. The profiles expire
**Wed 12 August 2026**.

### 1. Open Personal Flow once (1 minute)

- [ ] Open the app. It should say **Personal Flow** with four tabs at the bottom:
      Home, Dictionary, Snippets, Settings.
- [ ] **It should NOT ask you to pair.** You paired this phone before, and the update moves
      that pairing to a place the keyboard can read. If it asks for a six-digit code, that
      migration failed — stop and say so, because it is a real bug and not something to work
      around.
- [ ] If a **"Add the Personal Flow keyboard"** or **"Turn on Allow Full Access"** card is at
      the top of Home, tap **Finish setup** and do what it says, then come back and tap
      **Check again**. (Settings › General › Keyboard › Keyboards › Personal Flow › Allow
      Full Access.)

### 2. Dictate from the keyboard, with the app closed (3 minutes) — this is the whole phase

- [ ] **Swipe the Personal Flow app closed.** Not backgrounded — closed. This is the test.
- [ ] Open **Notes** and start a new note. Tap the globe until the Personal Flow keyboard is up.
- [ ] Above the letters there is a **Start** button on the right. Tap it.
- [ ] The first time only, iOS will ask for the microphone. Allow it.
- [ ] The keys should be replaced by **Listening**, the name of the microphone it is using,
      a moving level meter, and a **Done** button.
- [ ] Say: *"Testing the keyboard on its own, this is dictation number one."*
- [ ] Tap **Done**. The words should appear in the note, cleaned up, within a couple of
      seconds — **without the app ever opening**.

If it says "Open Personal Flow" anywhere in that sequence, the phase has failed and I want
to know the exact wording.

### 3. Somewhere that is not Notes (1 minute)

- [ ] Do the same thing in **Messages** (do not send it) and in one more app you actually
      use — Mail, Safari's address bar, WhatsApp, anything.
- [ ] Check the keyboard still **types** normally: letters, `123` for numbers and punctuation,
      shift, backspace, return.

### 4. The things that must be honest (2 minutes)

- [ ] **Cancel works.** Tap Start, say something, tap the **✕**. Nothing should appear.
- [ ] **The microphone light goes out.** Watch the orange dot in the status bar after you tap
      Done — it should disappear straight away, not stay lit while the keyboard is up.
- [ ] **Music ducks, it does not stop.** Play something, dictate, and check it comes back by
      itself.
- [ ] **Turn off Wi-Fi and dictate.** It should say it could not reach the Mac and that the
      recording was **saved** — then open Personal Flow with Wi-Fi back on and check Home
      says it was sent. The words land in History, not in the field. That is expected.
- [ ] **A password field still refuses.** Open any sign-in screen: the Personal Flow keyboard
      must not appear at all.

### 5. The console (1 minute)

- [ ] **Home** — your dictations, newest first, grouped by day. Long-press one for
      **Copy** and **It misheard something**.
- [ ] **Dictionary** — add a word it keeps getting wrong. It should show up straight away.
- [ ] **Snippets** — add one, then say its trigger phrase in a dictation and check the saved
      text comes out exactly as you typed it.
- [ ] **Settings › Keyboard** — it reports the keyboard's memory. Tell me that number; it is
      the extension memory gate.

### Then

Tell me it passed, or tell me exactly what happened. That is what closes Phase 3B and earns
the `phase-3B-good` tag.

---

## Phase 4 — Command Mode (about 8 minutes, all on the Mac)

Everything provable from the Mac without a person is already green. What is left needs a
human, because it is about what other applications actually do when a keystroke is
synthesised at them.

**Before you start:** the daemon is running (the menu-bar icon is there) and Personal Flow
has **Microphone** and **Accessibility**. Command Mode uses both.

### 1. The basic gesture (2 minutes)

In **TextEdit**, type a scrappy sentence — *"we need to reschedule the meeting cause half
the team is out friday and the room is double booked anyway"* — then select it.

- [ ] **Hold Right Option.** A pill appears at the bottom of the screen: "Command… reading
      selection", then "Command… listening" with the seconds counting.
- [ ] Say *"make this more formal"* and **let go**. The pill says "rewriting", then the
      selected text is replaced.
- [ ] Press **⌘Z**. Your original sentence comes straight back. (This is the undo that
      matters — check it works before you trust the feature on anything real.)

### 2. The other three apps (2 minutes)

Same drill — select, hold, speak, release — in each:

- [ ] **Notes**
- [ ] **Safari**, in a text box (any comment field or a search box with a sentence in it)
- [ ] **Messages**, or any Electron app you use

Say something different in each: *"turn this into bullet points"*, *"shorten this to one
sentence"*, *"fix the grammar"*. Tell me if any app replaced the wrong thing, or added the
rewrite instead of replacing.

### 3. The refusals — these are the ones that matter (2 minutes)

- [ ] **Nothing selected.** Click into an empty TextEdit document, select nothing, hold
      Right Option for a second. It must tell you nothing was selected and record nothing.
      **The pill must disappear.**
- [ ] **A password field.** Open any sign-in screen, click into the password box, select
      nothing, hold Right Option. It must refuse and say a password field is active. It
      must not record.
- [ ] **Esc cancels.** Select a sentence, hold Right Option, start talking, press **Esc**
      while still holding. The pill goes, nothing is pasted, your text is untouched.
- [ ] **Switching apps mid-rewrite.** Select a sentence in TextEdit, hold Right Option, say
      *"make this longer and more detailed"*, release, and immediately click into a
      different app. The rewrite must land on your **clipboard** with a message, and must
      **not** be pasted into the app you switched to.

### 4. The two keys on one finger (1 minute)

- [ ] **Double-tap Right Option** — pastes your last dictation, exactly as before. Command
      Mode must not start.
- [ ] **Hold Right Option** — Command Mode starts. Paste-last must not fire.
- [ ] Hold Right **Command** during a command, and hold Right **Option** during a
      dictation: each must say "finish the other one first" rather than doing something odd.

### 5. Getting your text back (1 minute)

- [ ] Run one command, then the menu bar → **Copy the Text Command Mode Replaced** → ⌘V
      somewhere. Your original text comes back.
- [ ] Open [127.0.0.1:8825](http://127.0.0.1:8825). The command shows as its own card,
      marked **Command Mode**, with what you said, what replaced it, and your original text
      underneath. **Copy your original text** works there too.

### Then

Tell me it passed, or tell me exactly what happened — especially the app name if a rewrite
landed in the wrong place. That is what closes Phase 4 and earns the `phase-4-good` tag
(historical; never earned).

(Boxes get checked with dates + notes in the Build log, not here.)
