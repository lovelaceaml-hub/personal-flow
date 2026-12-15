# Personal Flow release checks

Run [the verifier](../scripts/verify.sh) before every merge. It links the iPhone app and both extensions and reports unsigned Debug bundle sizes in KiB. Compare size readings from the same build configuration and Xcode version. Run the device checks for changes to capture, swipe input, text insertion, hotkeys, signing, or permissions.

For recording changes, run `bash scripts/verify.sh --simulator UDID` against a dedicated test simulator. It installs the Debug app, records an offline synthetic tone through WebKit, and checks WAV integrity, duration, and cancel/restart. This test opens a dedicated view and skips the normal app’s startup work.

## Cloud release check

The **Verify** workflow can run manually with the release option. It creates a dedicated simulator, checks the synthetic recording and builds unsigned Apple silicon and iPhone releases. The compatibility option uses the macOS 26 runner and its default Xcode when the Xcode 27 queue is unavailable. Pull request checks still use Xcode 27.

Download only a successful run for the intended commit. Compare each SHA-256 digest with its build step before local signing. The private release artifact expires after one day. Keep all provisioning profiles and signing identities on the Mac. The normal local build commands remain available.

## Mac

- Dictate into Notes, a browser text field, and an app that re-formats pasted text. Confirm a single insertion and restoration of an existing clipboard item.
- Check hold-to-dictate, hands-free, cancel, paste last, and Backtrack. A password field must receive no dictated text.
- Rewrite a selected test sentence with Right Option. Change the selection while processing and confirm protection against replacing the wrong text. If the host cannot verify the selection, expect the rewrite on the clipboard.
- Dictate with no editable field and confirm the Quick Note is saved. Test one interrupted recording against the local retry path.

## iPhone

1. Run `bash scripts/resign-iphone.sh --force`. Confirm the installed version in Settings or with `devicectl`. The installer checks the app, keyboard, and widget provisioning profiles.
2. In a disposable text field, mix taps and swipes. Correct a word via its suggestions, use the spacebar cursor gesture, and switch keyboards using the globe. Try common-word swipes with Full Access disabled. Move between two identical paragraphs and confirm an older suggestion or Undo cannot change the second paragraph.
3. With Full Access enabled, dictate a short quiet sentence and a longer passage. Confirm one insertion per result, silence inserts nothing, and the mic stops when dismissed.
4. Cancel while starting, while listening, and while processing. Verify a new recording starts after each cancellation. Move the cursor while processing and verify **Review dictation** offers manual insertion.
5. In the companion app, record a Quick Note. Confirm finishing or cancelling releases the microphone. Check the widget and the keyboard’s settings link on the signed device.

## Keep the repository lean

- On each change, remove superseded code and generated outputs, search production and test callers, and verify dynamic entry points, resources, and compatibility readers.
- Keep small commits by behavior. Include a regression check when fixing a bug. Preserve historical benchmark results and generate test inputs when needed.
- Monthly, check provider retirement dates, stable Xcode availability, and CI dependency updates. Compare latency, text accuracy, and cost before changing a provider default.
