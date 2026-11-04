# User Journeys

## Journey: Dictate into a Mac app

- **User:** Anthony.
- **Starting situation:** Cursor is in an ordinary editable field; Personal Flow may be cold or warm.
- **Goal:** Speak up to 20 minutes and receive faithful final text in the original field.
- **Success is observable when:** The temporary pill shows capture state/input route/time, Stop and Cancel work, the field is revalidated, and the final text is inserted once.
- **Steps the product must make clear:**
  1. Start via a rebindable key/mouse hold or toggle.
  2. Speak while the nonactivating pill shows local capture and elapsed/cap.
  3. Stop, review only when needed, and receive one acknowledged insertion; if the app dies in the irreducible post-insert/pre-acknowledgement window, reconcile the retained result manually instead of auto-replaying it.
- **Empty / loading / error / success behavior:** No target or secure target gives a copy-only explanation; model loading shows the exact stage; failure preserves audio and offers Retry/Copy/Discard; success dismisses the pill and records the delivered variant.
- **Recovery or Undo:** Local audio/raw text remain available; automatic insertion is at-most-once; an `insertion-uncertain` result is manually reconciled, and retries never blindly insert twice or require re-speaking.
- **Phone-specific consideration:** None.
- **Keyboard / assistive-technology consideration:** Rebindable triggers, VoiceOver status, no focus theft, Escape/click cancel, and later switch/foot-pedal compatibility.

## Journey: Dictate while using the iPhone keyboard

- **User:** Anthony in Messages, Mail, Notes, Slack, or another ordinary field.
- **Starting situation:** Personal Flow keyboard is selected; iOS prevents the extension from using the microphone or generally opening the containing app directly.
- **Goal:** Invoke the approved public capture entry, return to the original app, and insert final text with minimal hand movement.
- **Success is observable when:** The chosen app/Action Button/Control Center/Shortcut entry opens host capture reliably; automatic return works when iOS permits, otherwise one clearly explained swipe/tap returns to the host field and the retained result inserts once.
- **Steps the product must make clear:**
  1. Arm capture from the full keyboard if useful, then invoke the Anthony-approved public app/Action Button/Control Center/Shortcut entry; the containing app opens to capture locally.
  2. Speak and tap Done/Cancel with visible time, input route, and recovery state.
  3. Return automatically or with one accepted manual action; tap Insert if the target is still valid.
- **Empty / loading / error / success behavior:** Full Access/model/signing/network/device limitations are named before capture; failed work remains locally retryable; the keyboard remains useful for ordinary typing without microphone access.
- **Recovery or Undo:** The host app owns encrypted audio/results; closing, locking, switching, or relaunching cannot lose an accepted recording.
- **Phone-specific consideration:** Step 10 must prototype supported initiation options and record Anthony's choice. Secure/phone fields may force the system keyboard; the product must say so without implying universal coverage.
- **Keyboard / assistive-technology consideration:** Working Return/Send semantics, VoiceOver, autocapitalization/correction policy, cursor trackpad, word deletion, haptics, reduced motion, and large controls.

## Journey: Correct and teach Personal Flow

- **User:** Anthony after a result contains an error.
- **Starting situation:** Raw, corrected, and delivered variants are available locally.
- **Goal:** Fix the current text and optionally teach a stable vocabulary/snippet/profile rule.
- **Success is observable when:** The original is immutable, the diff is legible, learning is explicit/reversible, and unrelated later edits are not captured.
- **Steps the product must make clear:**
  1. Open the history item or brief post-insertion correction surface.
  2. Compare raw/corrected/delivered and make or select the intended correction.
  3. Save a vocabulary, phonetic, snippet, profile, or transform rule only with visible confirmation.
- **Empty / loading / error / success behavior:** No inferred correction means no learning; ambiguous entity changes are highlighted; success names the local rule created.
- **Recovery or Undo:** Every learned item has provenance, disable/delete/undo, and conflict-safe Mac-authoritative sync.
- **Phone-specific consideration:** Manual profile picker remembers the last selection; offline replica supports correction without the Mac.
- **Keyboard / assistive-technology consideration:** Corrections do not require switching to a numeric keyboard or precise gestures.

## Journey: Voice Edit selected text

- **User:** Anthony with selected text on Mac or a chosen text range in the native history/window.
- **Starting situation:** A saved or spoken transform is chosen; cloud providers are optional.
- **Goal:** Produce a safe rewrite without losing the selection or silently changing intent.
- **Success is observable when:** Original and candidate are preserved, a diff identifies semantic changes, and Accept/Undo/Copy/Retry are available.
- **Steps the product must make clear:**
  1. Capture and durably save the original plus target identity.
  2. Choose a local saved transform or explicitly confirmed Anthropic/OpenAI action.
  3. Review the diff and accept only after the target remains valid.
- **Empty / loading / error / success behavior:** No/changed selection refuses replacement; timeout preserves the original; clipboard fallback is explicit; success stores the accepted variant.
- **Recovery or Undo:** Original selection is one click away; late results never auto-apply.
- **Phone-specific consideration:** Initial relaunch focuses this journey on Mac and native history, not universal iPhone selection replacement.
- **Keyboard / assistive-technology consideration:** Full keyboard navigation, screen-reader diff summary, and no color-only change meaning.

## Journey: Recover from a failure

- **User:** Anthony after interruption, crash, full disk, model failure, lost focus, expired signing, or no network.
- **Starting situation:** One request is in a known durable state.
- **Goal:** Know exactly what happened and finish, copy, or discard without re-speaking.
- **Success is observable when:** The request appears once with a typed state and only valid actions; no automatic duplicate delivery occurs, and an uncertain insertion is named instead of guessed.
- **Steps the product must make clear:**
  1. Identify capture/transcribe/cleanup/insertion/signing failure.
  2. Retry locally, choose a smaller/offline model, copy a safe variant, or discard.
  3. Confirm acknowledgement or content purge according to the retention policy.
- **Empty / loading / error / success behavior:** Content-free status remains available even when History is off; signing expiry names the manual fallback; no generic “something went wrong.”
- **Recovery or Undo:** Durable request ledger, retry lease, acknowledgement, `insertion-uncertain` Compare/Copy/Mark inserted/Insert anyway actions, tombstone, and encrypted recovery grace.
- **Phone-specific consideration:** Emergency phone web remains off until explicitly enabled and paired.
- **Keyboard / assistive-technology consideration:** Errors are announced; focus lands on the recovery action; motion/timeout never carries the only meaning.

## Target journey: Use confidential-ready mode after Step 15A

This journey is unavailable in the current build. The product must not show a production confidential-ready badge until Step 15A installs and independently verifies the exact storage, authentication, backup, and network controls.

- **User:** Anthony handling ordinary confidential personal/company text, never PHI.
- **Starting situation:** Device is trusted and unlocked; local-only is default.
- **Goal:** Dictate and retain content with a clear local boundary.
- **Success is observable when:** App unlocks with device authentication, data is encrypted/owner-only, context and retention are visible, and network verification shows no unapproved egress.
- **Steps the product must make clear:**
  1. Authenticate and see the active privacy/retention profile.
  2. Dictate locally with visible context boundaries.
  3. Confirm any Anthropic/OpenAI payload or remain fully local.
- **Empty / loading / error / success behavior:** Missing encryption/FileVault/Data Protection state blocks the confidential-ready badge; cloud provider failure does not affect local dictation.
- **Recovery or Undo:** Encrypted backup/restore covers personalization only; all-content purge is testable; cloud audit events contain no content.
- **Phone-specific consideration:** Face ID/device passcode, protected App Group files, no iCloud history/audio.
- **Keyboard / assistive-technology consideration:** Privacy state is semantic text, not only an icon.
