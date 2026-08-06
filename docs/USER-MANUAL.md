# User Manual — Personal Flow

Your private replacement for Wispr Flow. Hold a key, speak, and cleaned-up text appears
where your cursor is. Everything happens on this MacBook — your voice never leaves it.

**History and settings:** [http://127.0.0.1:8825](http://127.0.0.1:8825)

---

## The one thing to remember

**Hold Right Command. Speak. Let go.** The text appears about a second later.

Right Command is the key to the right of the space bar. Wispr Flow still owns the Fn key,
so the two do not fight while you are trying both.

---

## All four gestures

| You do this | What happens |
|---|---|
| **Hold** Right Command, speak, release | Records while held, then types the cleaned text |
| **Tap-tap** Right Command | Hands-free: keeps recording with your hands off the keys |
| **Tap** Right Command once (while hands-free) | Stops and types |
| **Press Esc** while recording | Cancels — nothing is typed |
| **Double-tap Right Option** | Types your last dictation again |

A single stray tap of Right Command does nothing — it is thrown away, because half a
second of room noise is not a dictation.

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

**Dictionary** — words the transcriber keeps getting wrong. Type what it hears on the left
and what you meant on the right. Good first entries: `anse hong` → `Ahnsahnghong`,
`optimal medicine` → `OptimuMedicine`, `zion` → `Zion`. These are applied exactly, whether
or not the AI cleanup runs.

**Settings** — the ones worth knowing:

| Setting | What it does |
|---|---|
| Clean up with AI | Turn off to get raw transcription only (faster) |
| Cleanup time limit | How long to wait before typing the raw text instead. Default 2.5 seconds |
| Keep history for | 7 days / 30 days / 3 months / forever. Default 30 days |
| Speech model | Switch to `whisper-turbo` if you dictate somewhere noisy — it handles background noise far better |
| Longest recording | Default 4 minutes |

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

---

## Not built yet

The iPhone keyboard, the phone recording page, voice snippets, one-tap dictionary
corrections from History, and Command Mode (select text, speak an instruction, have it
rewritten) are Phases 2 to 4.
