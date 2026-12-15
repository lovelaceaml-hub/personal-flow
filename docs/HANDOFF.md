# Personal Flow handoff

Updated December 15, 2026.

## Current build

Personal Flow 2.1 (build 5) adds a smiley key, offline keyword search, nine categories, skin tones and 32 clearable recent selections. [Keyboard controls](USER-MANUAL.md#iphone-controls) cover switching, search and one-off tone choices. The picker loads its catalog on first use. Recent selections and tone settings stay in the keyboard’s local preferences. No permission changes are needed.

The Mac defers history and statistics reads until the Hub opens. Reopening reloads changes made while closed. The iPhone companion updates its whole-second recording clock once per second. Audio duration still comes from captured frames. Dictionary and snippet saves reload only their own list. The swipe decoder now requests up to 256 preferred spellings and skips this read when Full Access or swipe typing is off.

### Keyboard data and platform design

The picker uses [Unicode Emoji 17](https://unicode.org/emoji/charts-17.0/) and [CLDR English annotations](https://cldr.unicode.org/translation/characters/short-names-and-keywords). The keyboard carries the [Unicode license](../ios/KeyboardCore/Sources/KeyboardCore/Resources/Unicode-LICENSE.txt). On [iOS 26.4 and newer](https://blog.emojipedia.org/apple-ios-26-4-emoji-changelog/), the catalog has 1,914 base entries and 2,030 variants. Earlier iOS 26 releases hide the Emoji 17 additions. The extension uses UIKit’s keyboard switcher when iOS requests it. See [Apple’s keyboard guidance](https://developer.apple.com/documentation/uikit/creating-a-custom-keyboard) and [SwiftUI performance guidance](https://developer.apple.com/documentation/xcode/understanding-and-improving-swiftui-performance).

### Previous changes

Personal Flow 2.1 (build 4) includes the offline swipe keyboard from [PR #8](https://github.com/lovelaceaml-hub/personal-flow/pull/8). It reuses a per-gesture distance buffer, calculates statistics without loading whole transcripts for counted rows, and wakes socket callers when a send completes. A failed provider stream stops taking audio. OpenAI streaming uses one deadline for the finish sequence.

Mac Quick Notes enter hands-free mode directly. Retrying keeps the note destination and the original duration. The iPhone app suspends the idle timer during capture and releases a microphone opened just for that recording. The keyboard refreshes shared credentials when it appears. Sync now rejects missing and incomplete vault responses and strips local audio paths during pairing and import.

The Hub opens when you launch Personal Flow again. Individual edits refresh only the affected collection. The dictionary importer commits a batch together so a failed import can be retried. The Mac recording meter keeps the waveform live and refreshes its timer once a second. The keyboard rechecks Full Access and tone settings when it returns. The Quick Note writer finishes pending audio before closing and rejects incomplete recordings.

See the [release checks](CHECKLISTS.md) for verification and [setup guide](SETUP-GUIDE.md) for renewal behavior.

The keyboard records through `WebMicRecorder` and its WebKit AudioWorklet. A November 30 device run captured 72.1 seconds of a 72.5-second read-aloud passage. That run established long-capture coverage on the November build. The companion app uses `SessionHost` and releases an audio session opened only for a Quick Note when the note ends.

For audio diagnostics, check the App Group’s `Library/Caches/webmic-stats.json` for coverage, chunk gaps, mutes, and silence gates. Run `bash scripts/verify.sh --simulator UDID` on a dedicated test simulator. Its DEBUG launch runs the recorder with a synthetic tone and checks the resulting `Documents/webmic-selftest.json` without opening the normal app session. The historical phase notes and benchmarks are available in Git and [PLAN.md](../PLAN.md).

## Audit outcomes

Four Opus reviews covered Mac interaction, iOS and keyboard, shared processing and storage, and release tooling. Astra independently reviewed the changes for regressions. The fixes preserve Mac history audio, keep modifier shortcuts out of dictation, complete saved transforms, enforce cursor revisions for deferred keyboard edits, and preserve tombstones during retries. Quick Notes and their history now commit together. Sync applies only newer remote rows and compares snapshots at the timestamp precision it writes. The retired HTTP fixtures and duplicate provisioning utility are available in Git history.

## December 15 release verification

The [first release check](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49627280206) verified build 3. After iOS accepted the launch, the owner confirmed swipe typing and spoken text appeared together in a note. The keyboard recorded 10.64 seconds without mutes, interruptions or file errors. The transcription finished in 1.735 seconds. That result and a separate Quick Note appeared on the Mac after encrypted sync.

Two physical Mac dictations on build 3 used live transcription. Recognition finished in 90 ms and 119 ms. ChatGPT held Secure Input and both results went to the clipboard. Do not interpret a delivered history record as proof that the host accepted a paste. See [Secure Input guidance](SETUP-GUIDE.md#if-dictation-copies-instead-of-pasting).

The [first build 4 check](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49631460327) passed all 279 tests and the keyboard simulator scenarios. With the signed Mac executable, the Hub displayed all six sections and passed edit, delete and reopen checks. The configured providers returned nine caption updates and retained the five target words through polishing on a 7.17-second synthetic clip. Stop to final text took 312 ms in that run.

The [final build 4 check](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49632974629) passed 280 tests using Xcode 26.6 on macOS 26. The simulator verified the WebKit tone capture and WAV header, cancel and restart, swipe, automatic insertion, Undo, cursor movement with manual insertion, Full Access revocation and Quick Note audio conversion. The final release also passed the six-section Hub check and a private AppKit text view insertion and clipboard restoration test.

Both devices reported 2.1 build 4 after installation. The Mac logged hotkey readiness, synced successfully and passed SQLite integrity checks. The installed app completed another synthetic speech check with nine captions, all five target words and 357 ms from stop to final text. The iPhone accepted launch and stayed running. All three iPhone signatures, profiles and entitlements matched Xcode. The automatic signer is loaded and skipped reinstalling a fresh profile. The next actual profile extension remains to be verified.

The owner later confirmed that Mac paste worked. While macOS reports Secure Input, the result stays on the clipboard.

### Build 5 verification

The [build 5 release check](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49639754986) used macOS 26 and Xcode 26.6. All 288 tests passed across the shared engine (116), Mac (125), keyboard (44) and companion (3). A previous run timed out during simulator installation. The verifier now starts the simulator during compilation and retries installation once. The successful run captured a 21.32-second tone without interruption. It checked swipe, dictation insertion, Undo, review after a cursor move, cancellation, restart and Quick Note audio. With Full Access revoked, the mounted keyboard kept the search query local, inserted and deleted 👍🏽, returned to letters and swiped again. The simulator used a fixed local transcript.

The signed Mac build passed six Hub sections, edit, delete, reopen, deferred history refresh while the Hub was closed, insertion into a private field and clipboard restoration. On the installed app a 7.168-second synthetic speech check through the configured providers returned nine live captions. All five target words survived transcription and polishing. The result arrived 344 ms after stop, including 190 ms for polishing. This was one run. Mac hotkeys, encrypted sync and SQLite integrity checks passed.

Both installations reported version 2.1 build 5. The iPhone app, widget and keyboard had matching signing identities, profiles and entitlements. iOS accepted launch and the app stayed running. The automatic signing check skipped the fresh profile, and eight offline renewal scenarios passed. An actual future extension of the profile remains unverified.

### Build 5 performance checks

Three rounds compared the median of 456 lookups per implementation, using optimized Swift builds on the same Mac at background priority. Each round repeated 76 English search prefixes six times and produced 51,006 matches per implementation. The median of the three round medians went from 14.41 ms to 0.29 ms. This measures searching an already loaded catalog, excluding first load, layout and the physical iPhone.

The unsigned release keyboard grew from 3,151,270 to 3,694,498 bytes. The full iPhone bundle including both extensions grew from 9,429,631 to 10,559,199 bytes. These file totals exclude signatures and provisioning profiles. They do not measure runtime memory or battery life.

The retry benchmark ran the shared SQLite query in memory on 20,000 synthetic history rows. Each timing is the median of three nine-query medians, with and without the partial index in alternating order. Every result matched, including order. These are database query timings only.

| Retry query | Previous | Build 5 |
| --- | ---: | ---: |
| 10 pending recordings | 66.71 ms | 0.093 ms |
| 9 pending after excluding deleted rows | 52.45 ms | 0.055 ms |

### Earlier local performance checks

Two paired rounds on this Mac used optimized binaries under the same background scheduling policy. Each round took the median of nine measurements. The reported values average the two medians. The synthetic database had 5,000 completed dictations with 60 words each. The swipe checks used the same 16 traces repeated ten times per measurement. Result counts matched. These measurements exclude actual speech handling and provider response times.

| Operation | Previous build source | 2.1 |
| --- | ---: | ---: |
| Calculate statistics for 5,000 records | 3,650 ms | 241 ms |
| Match one swipe | 6.27 ms | 0.79 ms |

The signing script also passed offline fixture checks for skipping a fresh profile, detecting an unchanged expiry, confirming an extended expiry, handling an expired phone offline, refusing the wrong phone, rejecting a mismatched version, forcing an install, and running in build-only mode. The scheduled launcher calls the same verified signing script.

## Provider maintenance

- OpenAI file transcription uses `gpt-transcribe` for the existing default configuration. The request sends `languages[]` and reads the JSON transcript. Custom file models keep their configured value. [OpenAI file transcription](https://developers.openai.com/api/docs/guides/speech-to-text)
- The OpenAI Realtime fallback still uses `gpt-4o-transcribe`, which retires on February 26, 2027. The successor uses explicit commits and changes live audio handling and pricing. Test quiet short phrases, long capture, silence, reconnects, and the saved-file fallback before moving the default. [OpenAI Realtime transcription](https://developers.openai.com/api/docs/guides/realtime-transcription)
- A successful Deepgram stream stays with Deepgram. Groq saved-audio failures can route to OpenAI if configured, while cancellation and confirmed silence stop processing. The OpenAI command retry uses `gpt-6-luna` if `gpt-6.1-terra` is unavailable. Saved legacy text model selections still migrate to current defaults. [OpenAI deprecations](https://developers.openai.com/api/docs/deprecations)
