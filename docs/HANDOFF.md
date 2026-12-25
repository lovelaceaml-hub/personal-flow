# Personal Flow handoff

What is installed, how a dictation is kept safe, and what to watch at the providers.

## Installed

Checked December 24, 2026 against the installed app and the signing receipt. Update this table with each release.

| Device | Version | Notes |
| --- | --- | --- |
| Owner iPhone | 3.11 build 40 | Installed from `02ea245` on December 24, 2026. Not tried by hand yet. The rewriting styles are switched off in it (W-11). New: the wand, a cancelled recording kept for 14 days, and the same cleanup and safety check as on the Mac. Free Apple team, 7-day profiles. The Mac checks at 8:00 AM and 11:30 PM from the main checkout and renews about every other day. |
| Mac | 2.16 build 31 | `/Applications/Personal Flow.app`. Installed from `02ea245` on December 24, 2026. The window check passed on the installed app; no dictation tried in it yet. Three styles rewrite in it: Professional, Email and AI prompt (W-11). New: the wand, dictation with a mouse button, and the looser safety check for cleanups. The newest four versions it replaced are in `~/.personal-flow/previous-apps`. |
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

- OpenAI reasoning models take `max_completion_tokens` and reject `max_tokens` and temperature. Current Claude models reject any temperature except 1.
- Saved audio tries Groq, then OpenAI, then Deepgram. A rejected key moves on to the next service. Cancellation and confirmed silence stop.
- Saved legacy model selections still migrate to current defaults. [OpenAI deprecations](https://developers.openai.com/api/docs/deprecations)
