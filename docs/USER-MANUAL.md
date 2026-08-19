# User Manual — Personal Flow

> **Current status:** Personal Flow is not release-ready or confidential-ready. The Mac
> dictation and Command Mode are historical builds Anthony uses at his own risk for
> non-confidential text; the iPhone app/keyboard expired 2026-08-12 and the direct-keyboard
> record path is unsupported. No PHI. See the relaunch plan and [AGENTS.md](../AGENTS.md)
> for the current contract and status.

Your private replacement for Wispr Flow. Hold a key, speak, and cleaned-up text appears
where your cursor is. Everything happens on this MacBook — your voice never leaves it.

**History and settings:** [http://127.0.0.1:8825](http://127.0.0.1:8825)

---

## The one thing to remember

**Hold Right Command. Speak. Let go.** The text appears about a second later.

Right Command is the key to the right of the space bar. Wispr Flow still owns the Fn key,
so the two do not fight while you are trying both.

---

## All the gestures

| You do this | What happens |
|---|---|
| **Hold** Right Command, speak, release | Records while held, then types the cleaned text |
| **Tap-tap** Right Command | Hands-free: keeps recording with your hands off the keys |
| **Tap** Right Command once (while hands-free) | Stops and types |
| **Press Esc** while recording | Cancels — nothing is typed |
| **Double-tap Right Option** | Types your last dictation again |
| **Hold** Right Option, say what to do, release | **Command Mode** — rewrites whatever you have selected |

A single stray tap of Right Command does nothing — it is thrown away, because half a
second of room noise is not a dictation.

Right Option does two different jobs and they do not clash: a quick **double-tap** pastes
your last dictation, and **holding** it starts Command Mode. Nothing happens at all until
you have held it for a quarter of a second, so a tap can never start a rewrite by accident.

---

## Command Mode — rewriting text you have already written

Select some text. **Hold Right Option**, say what you want done with it, and let go.
A moment later the selected text is replaced by the rewrite.

Things worth saying: *"make this more formal"*, *"turn this into three bullet points"*,
*"shorten this to one sentence"*, *"fix the grammar"*, *"make this friendlier"*.

**Nothing is speculative about your original text.** It is saved before the rewrite is even
started, so you can always get it back:

- **⌘Z** in whatever app you are in. The rewrite arrives as an ordinary paste, so the app's
  own undo puts your text straight back. This is the quickest and the most reliable way,
  and it is the one to reach for first.
- The menu bar → **Copy the Text Command Mode Replaced**, then ⌘V. This remembers only the
  most recent one, and only until Personal Flow quits.
- The history page → the command's card → **Copy your original text**. This is the one that
  lasts — unless you have turned **Keep history** off in Settings, in which case a command
  leaves no record at all and ⌘Z is your only way back.

**When it refuses.** If the rewrite comes back empty, cut off, far shorter than what you
selected, or far longer, Personal Flow **does not paste it** — your text is left exactly as
it was and the menu tells you what happened. Say the instruction differently and try again.
You can see the rewrite it refused on the history page, marked "Refused — never pasted".

**When nothing changes.** If the model decides the instruction cannot be applied, it hands
your text back unchanged, and Personal Flow says so rather than pasting your paragraph over
itself.

**A small pill appears** at the bottom of the screen while it is working: reading the
selection, listening, then rewriting, with the seconds counting up. Press **Esc** any time
to cancel. A command takes longer than a dictation — it uses the bigger model on all of the
text you selected — so a few seconds is normal, and the first one after an idle spell can
take fifteen.

**It never runs on a password field.** If macOS says a secure field has focus, Command Mode
reads nothing, records nothing and sends nothing.

**If you switch apps, or select something else** while it is thinking, the rewrite goes to
your clipboard instead of being pasted, and the menu tells you which happened. Neither is
what the command was about, and replacing text it was never given is the one mistake that
would leave you with nothing to undo to.

---

## What the menu bar icon tells you

| State | Meaning |
|---|---|
| Idle | Ready |
| Recording | Listening right now |
| Transcribing | Working on it |
| Error | Something went wrong — the menu says what, and your recording was kept |
| Missing permission | Microphone or Accessibility is switched off. The menu opens the right settings pane |

---

## What happens to what you said

1. Your voice is recorded to this Mac's disk **first**, before anything else. That is why
   a dictation is never lost, even if something fails afterwards.
2. It is transcribed here, by a model on this machine.
3. Your dictionary corrections are applied — exactly, every time.
4. "New line" and "new paragraph" become real line breaks.
5. A local AI tidies it: fillers out, self-corrections resolved, spoken lists turned into
   numbered lists.
6. The text is typed at your cursor.
7. The recording is deleted. Only the text stays.

**If the cleanup is slow**, you get the tidied-up raw text instead, right away — the cleaned
version finishes in the background and appears in History. What was already typed is never
silently changed underneath you.

---

## The page at [127.0.0.1:8825](http://127.0.0.1:8825)

**History** — every dictation, newest first. Each one shows what was typed, and "Raw" shows
exactly what was heard, so you can always check. Copy, delete, or press **Re-polish with
Claude**.

> "Re-polish with Claude" is the **only** thing in Personal Flow that sends anything off
> this Mac, and only when you press it. It adds a new version — it never replaces the
> original or the raw.

Each row also has **It misheard this**. Tap it, type what it heard and what you meant, and
that correction goes straight into the Dictionary — the next dictation gets it right. If
you select the wrong words in the text first, they are filled in for you.

**Dictionary** — words the transcriber keeps getting wrong. Type what it hears on the left
and what you meant on the right. Good first entries: `anse hong` → `Ahnsahnghong`,
`optimal medicine` → `OptimuMedicine`, `zion` → `Zion`. These are applied exactly, whether
or not the AI cleanup runs.

**Snippets** — say a phrase, get a block of text. Add `insert my signature` → your name and
church, and every time you say those words while dictating, the saved text appears in full.

> Snippets are inserted **exactly as you typed them** — the local cleanup never sees them,
> so an address, a signature or a set of numbers cannot be reworded. Pressing **Re-polish
> with Claude** on that dictation *does* send them, like everything else in it.
>
> Pick a trigger phrase you would not say by accident: "insert my signature" is safe, "my
> email" is not. Don't put "new line" or "new paragraph" in a trigger — those become real
> line breaks before the snippet is looked up, so it could never fire. Personal Flow
> refuses to save one.

**Phone** — see the next section.

**Settings** — the ones worth knowing:

| Setting | What it does |
|---|---|
| Clean up with AI | Turn off to get raw transcription only (faster) |
| Cleanup time limit | How long to wait before typing the raw text instead. Default 2.5 seconds |
| Keep history for | 7 days / 30 days / 3 months / forever. Default 30 days |
| Speech model | Switch to `whisper-turbo` if you dictate somewhere noisy — it handles background noise far better |
| Longest recording | Default 4 minutes |

---

## Dictating from your iPhone

Open **[https://anthonys-macbook-pro.tailb0b3c2.ts.net:8444/phone](https://anthonys-macbook-pro.tailb0b3c2.ts.net:8444/phone)**
on the phone. Tap the big microphone, speak, tap again. The text comes back cleaned up and
is copied ready to paste.

Your phone is talking to **this Mac**, over Tailscale, on your own private network. Nothing
is published to the internet, and your voice still never leaves your own hardware — the
Mac does all the transcription, exactly as it does for the keyboard.

**First time only** (about 6 minutes — the full steps are in
[Checklists](CHECKLISTS.md#phase-2--anthonys-phone-setup-about-6-minutes-all-on-the-iphone)):

1. On the Mac: **Phone** tab → **Show pairing code**.
2. On the iPhone: open the address above, type the six digits, tap **Pair**.
3. Safari → **Share** → **Add to Home Screen**, so it opens like an app.

The code works once and expires in ten minutes. The phone remembers its key afterwards; the
Mac's **Phone** tab lists every paired phone and **Unpair** cuts one off immediately.

On the phone you also get **Fix a word** (the same one-tap dictionary correction) and a
**Recent** list you can copy from.

Two honest limits: the Mac has to be awake — yours never sleeps — and Tailscale has to be
on. If the page will not load, that is almost always which one is off.

---

## When something goes wrong

**Nothing happens when I hold Right Command.** Open the menu bar icon. If it says a
permission is missing, click it — it opens the right pane. Otherwise check that the icon
is there at all; if not, open `/Applications/Personal Flow.app`.

**"Background service isn't answering."** It restarts itself within a few seconds. If it
does not, run this in Terminal:

```bash
bash /Users/anthony/Projects/personal-flow/scripts/install-daemon.sh
```

**It typed into the wrong app.** It types wherever your cursor is at that moment. Click
where you want the text before releasing the key.

**It refused to type into a password field.** That is deliberate. The text was copied to
your clipboard instead — paste it yourself when it is safe.

**A name keeps coming out wrong.** Add it to the Dictionary. That fix is exact and permanent.

**It was noisy and the transcript is nonsense.** Switch the speech model to `whisper-turbo`
in Settings. It is slower but far better with background noise.

**The phone says "This phone is not paired any more."** Someone tapped Unpair, or you did.
Get a fresh code from the Mac's **Phone** tab.

**The phone page will not load at all.** Tailscale is off on the phone or the Mac, or the
Mac is off. If Tailscale is fine, run this on the Mac and read the last two lines:

```bash
bash /Users/anthony/Projects/personal-flow/scripts/serve-phone.sh
```

**A snippet did not expand.** The cleanup occasionally rewords the trigger phrase before the
snippet can fire. Say the trigger as its own short sentence, or pick a more distinctive one.

**The phone says it couldn't reach the Mac.** Your recording is still there — tap **Try
sending it again**. It sends the same recording, so you never have to say it twice. (Don't
close the page first; the recording is only held while the page is open.)

---

## The iPhone keyboard

This is the one that removes the copying and pasting: dictate **straight into whatever app
you are typing in** — Messages, Mail, Notes, anything.

**First time only** (about 8 minutes — the full steps are in
[Checklists](CHECKLISTS.md#phase-3b--the-keyboard-on-its-own-about-8-minutes-all-on-the-iphone)):
open the **Personal Flow app** on the phone, pair it with the six-digit code from the Mac's
**Phone** tab, then Settings → General → Keyboard → Keyboards → **Add New Keyboard… →
Personal Flow**, and turn on **Allow Full Access**.

### Every time you want to dictate

1. In any app, switch to the Personal Flow keyboard with the globe key.
2. Tap **Start** — the white button above the letters.
3. Speak. Tap **Done**. The text types itself in.

That is all of it. **You do not open the app first.** There is no session to start and
nothing to keep alive; the keyboard records and sends on its own, and the app can be
completely closed.

While you are speaking, the keys are replaced by a panel that says **Listening**, names the
microphone it is using, and shows the sound level so you can see it is hearing you. **✕**
throws the dictation away; **Done** sends it.

The orange microphone dot in the status bar goes out the moment you tap Done — the keyboard
holds the microphone only while you are actually speaking. If music or a podcast is
playing, it dips while you dictate and comes back by itself.

### What the keyboard does besides dictate

It is a full QWERTY keyboard, so it works even when the Mac is off: capital letter at the
start of a sentence, double-space for a full stop, double-tap shift for caps lock, hold
backspace to keep deleting, numbers and symbols, and the return key says whatever the field
needs ("go", "send", "search").

It deliberately **does not appear in password fields** — iOS shows its own keyboard there
and Personal Flow never sees what you type.

### Insert, rather than typing it in for you

If you switch apps or fields while a dictation is still coming back, the keyboard will not
type it in on its own — it shows an **Insert** button instead. That is on purpose: text
appearing in the wrong message a minute later would be much worse than one extra tap.

### When the Mac is not reachable

**From the keyboard**, it tells you it could not reach the Mac and that the recording was
**saved**. Open Personal Flow when you are back on the network and it sends it — the words
land in your History rather than in the field you were typing in. The keyboard never runs a
speech model itself; that is a deliberate rule, because a model inside a keyboard gets shut
down by iOS mid-sentence.

**From the app's own dictate button**, the phone writes the text out itself and labels it
**"Written on this iPhone"**. That
version has no dictionary, no snippets and no cleanup — it is the rough one. The recording
stays on the phone, and the moment the Mac is reachable it is sent over properly and lands
in your history. Nothing is ever lost: **"Waiting for the Mac"** in the app tells you how
many are queued, and it clears itself.

Turn the phone's own speech model on in **Settings → Download the English speech model**.
Without it, an unreachable Mac simply means "saved, try again later".

---

## Not built yet

**Saved commands.** Command Mode takes whatever you say each time. Naming a few rewrites
you use often — "Formal email", "Bullet points", "Prompt Engineer" — and giving them their
own shortcuts is the next step after this one, and the daemon route was built ready for it.

**Command Mode on the iPhone.** The keyboard dictates; it does not yet rewrite a selection.
