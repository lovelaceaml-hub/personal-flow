# iPhone keyboard comparison

This test project uses an empty text view in a disposable iPhone Simulator. XCTest sends touches to the Apple English software keyboard and the actual Personal Flow keyboard view mounted with the app’s simulator callbacks. The latter bypasses installation as an extension. No test target or synthesized event API is part of the shipping app.

Run on a Mac with Xcode and a fresh, English-language iPhone simulator. Disconnect the hardware keyboard in Simulator and enable Auto-Correction and Slide to Type.

```bash
device="$(xcrun simctl create PersonalFlowTest com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro-Max)"
bash bench/KeyboardComparison/run.sh "$device"
```

The script prints its working folder. Open the result bundle there for screenshots and the JSON attachments. Delete only the disposable simulator after reviewing the results.

## Reading a run

- The input is synthetic. Each case starts empty. Typed examples end with a tap on Space. Swipe phrases use one gesture per word, without adding spaces or selecting suggestions.
- Four practice words at four speeds set the timing. Apple’s best practice timing applies to both keyboards. In a tie, the first pace wins. Six straight slides are diagnostic checks. None of these practice words count toward the scores.
- The original set covers 30 typos, 12 correctly spelled controls, 24 single words and six phrases. Swipes run through the key centers and with fixed offsets. The separate set adds 12 typos and 12 curves with rounded turns. The paths are scaled to each keyboard’s key centers.
- The scorer compares the final field with the expected text after ignoring surrounding whitespace, case and the difference between straight and curly apostrophes. Each phrase counts as one case. The log includes each intermediate phrase result under `PF_WORD`.
- Check `PF_PROBE`, `PF_DETAIL`, `PF_SCORE` and screenshots together. A test that never recognizes ordinary swipe words is unsuitable for ranking keyboards. A successful score check confirms the run produced usable results. It imposes no accuracy target.

These examples include development cases. Touches on a physical phone, surrounding text, a personal dictionary, recognition of spoken words and the installed extension’s interaction with a host app can all change the result.
