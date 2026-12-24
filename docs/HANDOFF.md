# Personal Flow handoff

What is installed, how a dictation is kept safe, and what to watch at the providers.

## Installed

Checked December 24, 2026 against the installed app and the signing receipt. Update this table with each release.

| Device | Version | Notes |
| --- | --- | --- |
| Owner iPhone | 3.10 build 39 | Installed from `cd4bb05` on December 24, 2026. Not tried by hand yet. The rewriting styles are switched off in it (W-11). New: silent services and the shared sync (D-7, D-8). Free Apple team, 7-day profiles. The Mac renews them at 10:15 AM and 8:15 PM from the main checkout. |
| Mac | 2.15 build 30 | `/Applications/Personal Flow.app`. Installed from `f6aef94` on December 24, 2026. Two dictations came through right after. Three styles rewrite in it: Professional, Email and AI prompt (W-11). New: silent services and the shared sync (D-7, D-8), Backtrack (D-10), the correction watcher (D-14) and snippets kept in memory (D-13). The newest four versions it replaced are in `~/.personal-flow/previous-apps`. |
| Family iPhone | Its own build and renewal job | Lives on the `codex/family-signing-refresh` branch. Its library is local and never joins the owner's vault. |

`~/.personal-flow/iphone-signing-status.json` holds the current profile expiry. If a renewal fails, or a device, key or database is lost, see [Recovery](RECOVERY.md).

## How a dictation stays safe

- Recording starts before any lookup, and the audio is on disk before anything is sent.
- A failed, interrupted or timed-out dictation stays in Records with **Retry**. Hiding the keyboard or taking a call saves the speech there too.
- **Continuous dictation** (iPhone, off by default): a recording goes on when the keyboard hides. There are two ways to start one.
  - **In the keyboard.** The keyboard records by itself, as always. When it hides, the recording can stay alive in the keyboard's process (`HiddenCapture`). How long iOS allows that is not known yet: [CHECKLISTS](CHECKLISTS.md#continuous-dictation) has the phone test. It ends at the keyboard's normal limit, 234 seconds. A keyboard cannot show a Live Activity, so without any keyboard on screen only the orange dot shows it, and there is no Stop. If no audio arrives for 2 seconds, or only silence without any noise for 10, it closes and saves. `hidden-sound.json` keeps the last 20 times away, as numbers only. If the microphone does not start within 3 seconds, or then gives no sound for 3 more, the keyboard offers to open the app, which then records.
  - **With the Dictate control** (Action Button, Control Center, Lock Screen). The app records in the background through an [`AudioRecordingIntent`](https://developer.apple.com/documentation/appintents/audiorecordingintent), which needs a Live Activity the whole time. A button in the keyboard cannot do this: iOS runs it in the keyboard's process.
  - Whoever records and the keyboards meet in `continuous-dictation.json` in the App Group. It holds no words. A link to the app opens the microphone only for a request a keyboard left there in the last 15 seconds.
  - The recorder closes the file and adds it to Records before any keyboard hears about it. Then one keyboard can claim it, once. Only the check mark types text. A call, the time limit, Stop in the Live Activity or a stopped process leaves it in Records, and the next keyboard offers **Retry**.
- On the Mac, text is pasted into the app in front. If that is a different app from where the dictation began and more than 5 seconds have passed since the recording ended, or a password field is active, it goes to the clipboard.
- On the keyboard, any host callback showing the same text around the cursor confirms an edit. Replacing text needs the exact live suffix.
- A delivered history record means Personal Flow sent the paste. It does not prove that the receiving app accepted it.

For keyboard recording problems, read `Library/Caches/webmic-stats.json` in the App Group. It holds coverage, chunk gaps, mutes and silence gates, and no speech.

## Provider maintenance

- OpenAI Realtime runs only on a device without a Deepgram key and still uses `gpt-4o-transcribe`, which retires on February 26, 2027. The recommendation is to remove it (G-32). If it stays, the successor uses explicit commits and changes live audio handling and pricing. Test quiet short phrases, long capture, silence, reconnects and the saved-file fallback before moving the default. [OpenAI Realtime transcription](https://developers.openai.com/api/docs/guides/realtime-transcription)
- OpenAI reasoning models take `max_completion_tokens` and reject `max_tokens` and temperature. Current Claude models reject any temperature except 1.
- Saved audio tries Groq, then OpenAI, then Deepgram. A rejected key moves on to the next service. Cancellation and confirmed silence stop.
- Saved legacy model selections still migrate to current defaults. [OpenAI deprecations](https://developers.openai.com/api/docs/deprecations)
