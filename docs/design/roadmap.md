# iPhone priorities for Personal Flow

Review means a change is in the design candidate. Today is a migration step. Next and Explore are proposals. Preserve the release behavior listed in the [Apple comparison](iphone-research.md) and [Wispr Flow analysis](wispr-research.md).

## Live dictation

Make it obvious when words will appear.

| Order | Change | Stage | Recommendation and test |
| --- | --- | --- | --- |
| 01 | Show the selected speech service | Review | Show the streaming switch beside the configured speech provider. A saved key alone must never produce a “Connected” label. |
| 02 | Separate recording from live text | Review | Show “Words appear after you tap Done” for a recording without a stream. Keep the waveform for audio level and four lines for actual interim words. |
| 03 | Handle corrections in the live preview | Review | Replace provisional text in order. Clear words that the provider withdrew, keep confirmed words and ignore late events after Cancel. |
| 04 | Identify delayed or interrupted streams | Next | Use a confirmed socket event for “Connected” and first text for “Live”. If streaming drops, say that the recording is safe and explain the next step. |
| 05 | Compare the two phones | Next | Offer the same neutral eight-second phrase and report mic readiness, first word, final result and retry counts. Keep the phrase and transcript out of analytics. |

## Controls and settings

Put common actions within reach.

| Order | Change | Stage | Recommendation and test |
| --- | --- | --- | --- |
| 06 | Give speech a distinctive button | Review | Use the five-bar waveform on deep teal with a 44-point target and the spoken label “Dictate”. Preserve suggestion space and the wide spacebar. |
| 07 | Simplify the keyboard gear | Review | Keep writing tone first. Put Typing, Swipe, Privacy and Layout one tap away, with descriptive VoiceOver labels and a scrollable large-text alternative. |
| 08 | Separate setup from writing | Review | Keep keyboard practice, speech and microphone checks near the top. Move credential and sync controls behind a deliberate action. |
| 09 | Adapt settings to the account | Review | Keep owner keys and encrypted sync in owner settings. Family settings should show pairing, connection check, offline support and disconnect only. |
| 10 | Resolve one setup problem at a time | Next | Detect missing keyboard, Full Access, microphone, signing or pairing separately. Offer one appropriate repair link, then retest in a regular text field. |

## Typing and correction

Reduce fixes without rewriting deliberate choices.

| Order | Change | Stage | Recommendation and test |
| --- | --- | --- | --- |
| 11 | Guard continuous swiping | Next | Replay 100 consecutive words at mixed speeds, including a slow host app. Preserve exactly one result per intentional lift and no accidental extra letters. |
| 12 | Use the next word cautiously | Next | Reconsider just the previous automatic choice when the second word gives strong evidence. Lock selected alternatives and offer exact Undo. |
| 13 | Make predictions fit the sentence | Next | Rank common words, the surrounding phrase and personal preferences. Test with novel sentences, deliberate names and punctuation on both sides of the cursor. |
| 14 | Offer a literal spelling | Next | Keep a route to preserve the exact typed word. After Undo, block a second automatic correction of that token until the next edit. |
| 15 | Protect important values | Next | Build regression examples for dates, doses, currency, negations, initials, URLs and email addresses. Require unchanged values through correction and cleanup. |

## Gesture and language

Respect the way people already type.

| Order | Change | Stage | Recommendation and test |
| --- | --- | --- | --- |
| 16 | Keep learned offsets stable | Next | Use separate profiles for meaningfully different geometries. Require repeated evidence, bound each adjustment and roll back learning on Undo. |
| 17 | Add long-press alternatives | Next | Offer accented letters and punctuation variants with discoverable press feedback. Cancel the popup as soon as a swipe is recognized. |
| 18 | Refine space and cursor movement | Next | Test tap-to-swipe spacing, contractions, double-space period and emoji boundaries. A spacebar drag should move by grapheme, including joined emoji. |
| 19 | Explain emoji insertion | Next | Keep word replacement on the suggestion bar and insertion in the picker. Make skin tone and recents easy to reset, with no recents in private mode. |
| 20 | Separate language choices | Explore | Offer speech language independently from keyboard layout. Start with tested locales and show which models are installed, available or cloud-only. |

## iPhone Duo

Design for the space the app actually receives.

| Order | Change | Stage | Recommendation and test |
| --- | --- | --- | --- |
| 21 | Install the owner build first | Today | Use the owner identifier and team, target the new phone explicitly and verify renewal points to it. Preserve the 16 Pro Max as a recovery option. |
| 22 | Adapt the keyboard width | Next | Base key shapes and hit testing on the extension’s real bounds. Check outer, open, rotated and narrow multitasking widths without assuming a fold position. |
| 23 | Test posture changes mid-input | Next | During recording or swiping, change posture. Keep the recording and never insert into a different field. Cancel a gesture if its key geometry is no longer valid. |
| 24 | Separate wide and landscape learning | Next | A wide portrait screen need not mean landscape. Compare held-out accuracy before sharing a calibration profile across the two displays. |
| 25 | Support reach on the inner screen | Explore | Prototype centered, one-handed and split layouts. Keep the globe, backspace, voice and Undo reachable. Only ship a split layout after two-thumb testing. |

## Writing and recovery

Keep speaking faster than editing.

| Order | Change | Stage | Recommendation and test |
| --- | --- | --- | --- |
| 26 | Choose cleanup strength | Next | Separate literal transcription, punctuation-only and polished output. Show the current choice before capture and keep it fixed during that recording. |
| 27 | Preserve interruptions | Next | After a call, network drop or keyboard dismissal, keep a partial result for review where permitted. Never auto-paste a truncated recording. |
| 28 | Offer retry once | Next | Present Retry, Copy and Use Raw together when applicable. Prevent duplicate requests, stale insertions and a second billable upload after the user cancels. |
| 29 | Teach names and phrases explicitly | Next | Offer “Remember spelling” for confirmed corrections. Distinguish a recognition hint from a reusable phrase. Let the user review and remove either. |
| 30 | Add selection editing carefully | Explore | Start with an explicit Mac action and a preview of the proposed change. Test cancellation, no selection and stale selection before considering mobile. |

## Privacy and accessibility

Make sharing, cost and control understandable.

| Order | Change | Stage | Recommendation and test |
| --- | --- | --- | --- |
| 31 | Explain private typing | Next | Show exactly what stops learning. State when speech can leave the phone, and separate local recents, dictionary changes and cloud processing. |
| 32 | Separate storage policies | Next | Let people choose history, recording retention, sync and cleanup independently. Offer per-item deletion with a clear explanation of what remains on other devices. |
| 33 | Clarify family costs | Next | Display estimates, retries and current limits separately from invoices. Show the last successful connection check and the consequence of revoking a phone. |
| 34 | Improve accessible feedback | Next | Announce recording state changes once. Avoid reading every provisional word. Check larger text, reduced motion, high contrast and VoiceOver focus return. |
| 35 | Measure the complete experience | Next | Track time to first word and final insertion, memory peaks, interruptions, misses and duplicates. Use matched test phrases and unplugged runs for battery claims. |
