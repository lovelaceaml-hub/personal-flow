# Personal Flow User Manual

## Mac Controls

- **Hold `Fn` / Globe:** Dictate into the active text field with live streaming transcription (Deepgram Nova-3 / OpenAI Realtime) shown in the 3-line `LiveCaptionCard` above the `FlowBar` pill. Release to finish and paste.
- **Double-tap `Fn` / Globe:** Lock hands-free dictation (up to 20 minutes). Tap `Fn` again to finish, or press `Esc` to cancel.
- **Hold `Right Option` (with text selected):** Command Mode. Speak an instruction (for example, "make this shorter and friendlier") to rewrite the selected text in place.
- **Double-tap `Right Option` (when idle):** Paste the last dictation.
- **Double-tap `Right Option` again within 4 seconds:** Backtrack and replace the pasted polished text with the raw ASR transcript.
- **No editable field focused:** Dictated text is automatically saved to **Quick Notes** and copied to your clipboard so nothing is ever lost.
- **Speed & Providers (Settings):** **Live Realtime Streaming** uses Deepgram Nova-3 (`~81 ms` ASR) when configured, falling back to OpenAI Realtime (`gpt-4o-transcribe`). **Groq Turbo** (`qwen/qwen3.8-27b`, `reasoning_effort: "none"`) runs first for fast polish, with Claude (`claude-haiku-5-5` / `claude-sonnet-5-5`) and OpenAI (`gpt-6-luna` / `gpt-6.1-terra`) fallback, plus `0 ms` Smart Clean bypass for `auto`, `casual`, and `technical` tones.

## iPhone Controls

1. **Keyboard Dictation:** Switch to the **Personal Flow** keyboard in any app. On the current `main` release, if it shows **Start Flow**, tap it once (iPhone does not let keyboards use the microphone, so the Personal Flow app listens for them), then swipe back; Flow stays ready for an hour of idle time. On the in-keyboard build (`spike/keyboard-webmic`), tap the mic on the keyboard directly; this build is still being checked on a phone. If the mic is interrupted (a call, for example), Personal Flow says so and pastes nothing.
2. **Typing Features:**
   - Press and hold the spacebar to move the cursor like a trackpad.
   - Hold Backspace for accelerating word-by-word deletion.
   - Tap the `Tone` pill to switch writing styles (Smart Auto, Casual, Professional, Email, Code).
   - Tap **Undo** or **Use Raw** within 6 seconds after insertion to revert or swap to raw text.
3. **Quick Notes (Companion App):** Open **Personal Flow** anytime to record long **Quick Notes**, review History, or teach Dictionary terms.

## Cross-Device Sync & Privacy

- Dictionary words, Snippets, Tones, App Mappings, Saved Transforms, Quick Notes, and your latest 200 History items sync through your private Secret GitHub Gist, encrypted with AES-256-GCM before leaving your device.
- Audio recordings are saved locally before upload so offline or interrupted dictations can be retried later without losing a word.
