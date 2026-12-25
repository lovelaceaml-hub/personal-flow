# Personal Flow handoff

What is installed, how a dictation is kept safe, and what to watch at the providers.

## Installed

Checked December 25, 2026 against the installed app and the signing receipt. Update this table with each release.

| Device | Version | Notes |
| --- | --- | --- |
| Owner iPhone | 3.16 build 45 | Installed from `98dbeff1` on December 25, 2026 at 1:33 PM, and the phone confirmed the version. **Released without the full check, at Anthony's request**: 121 focused tests ran on this code, but not the whole suite, the keyboard self-test, the held-out messages, the memory test or an independent review. Not tried by hand yet. New: autocorrect with one search for every kind of slip (D-52), correction in the middle of a text (D-57), and no more "Personalize taps". The way back is `40953ff2`, 3.15. The rewriting styles are switched off in it (W-11). **Continuous dictation** (W-19) and **Leave out distant voices** (W-20) are off at first. Free Apple team, 7-day profiles. The Mac checks at 8:00 AM and 11:30 PM from the main checkout and renews about every other day. |
| Mac | 2.21 build 36 | `/Applications/Personal Flow.app`. Installed from `98dbeff1` on December 25, 2026 at 1:33 PM, without the full check, like the phone. No dictation tried in it yet. Three styles rewrite in it: Professional, Email and AI prompt (W-11). Control the Mac with a double click and a spoken command (W-15). Leaving out distant voices is off at first. The newest four versions it replaced are in `~/.personal-flow/previous-apps`. |
| Family iPhone | 3.1 build 30, its own build and renewal job | Built from the `codex/family-signing-refresh` branch. Renewed on December 25, 2026; its profile ends January 1, 2027. From 3.17 on `main` holds the family connection, so this phone can get the same app as the owner's. Moving it over is one step by hand and not done yet: [Family iPhones](SETUP-GUIDE.md#3-family-iphones). Its library is local and never joins the owner's vault. |

`~/.personal-flow/iphone-signing-status.json` holds the current profile expiry. If a renewal fails, or a device, key or database is lost, see [Recovery](RECOVERY.md).

## How a dictation stays safe

- Recording starts before any lookup, and the audio is on disk before anything is sent.
- A failed, interrupted or timed-out dictation stays in Records on the Mac and in Today on the iPhone, with **Retry**. Hiding the keyboard or taking a call saves the speech there too.
- **Continuous dictation** (iPhone, off by default): a recording goes on when the keyboard hides. There are two ways to start one.
  - **In the keyboard.** The keyboard records by itself, as always. When it hides, the recording can stay alive in the keyboard's process (`HiddenCapture`). How long iOS allows that is not known yet: [CHECKLISTS](CHECKLISTS.md#continuous-dictation) has the phone test. It ends at the keyboard's normal limit, 234 seconds. A keyboard cannot show a Live Activity, so without any keyboard on screen only the orange dot shows it. The app shows it with Stop when it is opened, and switching the setting off ends it (`isSwitchedOff`, which the recorder also looks at once a second). If no audio arrives for 2 seconds, or only silence without any noise for 10, it closes and saves. `hidden-sound.json` keeps the last 20 times away, as numbers only. If the microphone does not start within 5 seconds, or then gives no sound for 3 more, the keyboard offers to open the app, which then records.
  - **With the Dictate control** (Action Button, Control Center, Lock Screen). The app records in the background through an [`AudioRecordingIntent`](https://developer.apple.com/documentation/appintents/audiorecordingintent), which needs a Live Activity the whole time. A button in the keyboard cannot do this: iOS runs it in the keyboard's process.
  - Whoever records and the keyboards meet in `continuous-dictation.json` in the App Group. It holds no words. A link to the app opens the microphone only for a request a keyboard left there in the last 15 seconds.
  - The recorder closes the file and saves it in Today before any keyboard hears about it. Then one keyboard can claim it, once. Only the check mark types text. A call, the time limit, Stop in the Live Activity or a stopped process leaves it in Today, and the next keyboard offers **Retry**.
- On the Mac, text is pasted into the app in front. If that is a different app from where the dictation began and more than 5 seconds have passed since the recording ended, or a password field is active, it goes to the clipboard.
- On the keyboard, any host callback showing the same text around the cursor confirms an edit. Replacing text needs the exact live suffix.
- A delivered history record means Personal Flow sent the paste. It does not prove that the receiving app accepted it.

For keyboard recording problems, read `Library/Caches/webmic-stats.json` in the App Group. It holds coverage, chunk gaps, mutes and silence gates, and no speech.

## Provider maintenance

- OpenAI reasoning models take `max_completion_tokens` and reject `max_tokens` and temperature. Current Claude models reject any temperature except 1.
- Saved audio tries Groq, then OpenAI, then Deepgram. A rejected key moves on to the next service. Cancellation and confirmed silence stop.
- The models are part of each version and are not saved with the keys, so changing one in `CloudConfig` reaches every device with the update. [OpenAI deprecations](https://developers.openai.com/api/docs/deprecations)
