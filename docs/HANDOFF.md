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
- On the Mac, text is pasted into the app in front. If that is a different app from where the dictation began and more than 5 seconds have passed since the recording ended, or a password field is active, it goes to the clipboard.
- On the keyboard, any host callback showing the same text around the cursor confirms an edit. Replacing text needs the exact live suffix.
- A delivered history record means Personal Flow sent the paste. It does not prove that the receiving app accepted it.

For keyboard recording problems, read `Library/Caches/webmic-stats.json` in the App Group. It holds coverage, chunk gaps, mutes and silence gates, and no speech.

## Provider maintenance

- OpenAI Realtime runs only on a device without a Deepgram key and still uses `gpt-4o-transcribe`, which retires on February 26, 2027. The recommendation is to remove it (G-32). If it stays, the successor uses explicit commits and changes live audio handling and pricing. Test quiet short phrases, long capture, silence, reconnects and the saved-file fallback before moving the default. [OpenAI Realtime transcription](https://developers.openai.com/api/docs/guides/realtime-transcription)
- OpenAI reasoning models take `max_completion_tokens` and reject `max_tokens` and temperature. Current Claude models reject any temperature except 1.
- Saved audio tries Groq, then OpenAI, then Deepgram. A rejected key moves on to the next service. Cancellation and confirmed silence stop.
- Saved legacy model selections still migrate to current defaults. [OpenAI deprecations](https://developers.openai.com/api/docs/deprecations)
