# Personal Flow Setup Guide

## 1. Mac Setup

1. Launch `/Applications/Personal Flow.app` .
2. Grant **Microphone** and **Accessibility** permissions when macOS prompts.
3. Open **Settings** in the Personal Flow Hub:
   - If `Fn` / Globe opens the Emoji picker, click the 1-click **Set Fn to Do Nothing** button in Home or Settings.
   - Use the **Pause Hotkeys** toggle in the menu bar or Hub anytime you want Wispr Flow to handle hotkeys without conflict.
   - Provider and sync keys are stored in macOS Keychain (`com.anthony.personalflow.cloud`). Change them under **Settings > Provider keys** and **Settings > Sync and iPhone setup**.

### If dictation copies instead of pasting

When macOS Secure Input is active, Personal Flow displays a clipboard-only warning while recording. The result stays on the clipboard. Move to an ordinary text field and press **⌘V** once. The app checks again for the next dictation and never pastes the previous one on its own.

If it keeps happening, close any password prompts, click into a blank TextEdit document and try a new dictation. If that works, return to the original app and focus its regular text field. An app that keeps Secure Input active can be relaunched after saving your work. Leave password protections enabled.

## 2. iPhone Setup (Free Apple ID Personal Team)

1. Unlock your iPhone and connect it on the same Wi-Fi network or via USB.
2. Click **Renew Now** under **Settings > iPhone app renewal** on the Mac (or run `bash scripts/resign-iphone.sh --force`).
3. On iPhone:
   - Go to **Settings > General > VPN & Device Management** and trust your Apple ID developer certificate if prompted.
   - Open **Personal Flow**, tap **Set Up from Mac** in **Settings**, and scan the code from **Show Setup Code** in Mac Settings.
   - Go to **Settings > General > Keyboard > Keyboards > Add New Keyboard... > Personal Flow**, then tap it and enable **Allow Full Access**.
4. In an editable field, switch to **Personal Flow** with the globe key. Swipe across the letters of an English word, or tap the microphone at the upper right and wait for **Listening**. Choose a writing style under **Gear > Writing tone**. Open the companion app when you want to record a Quick Note.

### Emoji

Type `I love` and tap ❤️ in the suggestion bar to get `I ❤️`. Choose a heart in the full picker when you want to keep the word. Toggle **Emoji suggestions** under the gear. For the full picker, tap the smiley beside **space**. Browse the categories or search by English keyword. Tap the hand to choose a skin tone, the clock for recent emoji or **ABC** to return to typing. The emoji picker works offline. Dictation still requires Full Access.

## 3. Automated 7-Day Renewal

The Mac checks at 10:15 AM and 8:15 PM. With fewer than 72 hours left, it checks the paired phone, builds the optimized release, and verifies all three signatures and profiles. It only records a successful install after the phone reports the expected app version and build.

A scheduled renewal stops, installs nothing and says why when:

- The Mac checkout holds an older build than the iPhone or the last signing receipt. Update the checkout.
- The checkout is not on `main`, or `ios`, `shared` or the signing scripts have uncommitted changes. This is checked again after the build.
- Apple returns a profile that ends no later than the current one. The next check tries again.

With fewer than 72 hours left, every scheduled run that fails sends one Mac notice. The title gives the time left and the text gives the cause:

| Notice | What to do |
| --- | --- |
| The iPhone app did not build | Fix the build on `main`. The phone is not the problem. |
| Apple account or signing failed | Check the account in Xcode Settings. |
| Apple did not extend the 7-day profile | Wait for the next check. If it repeats, open Xcode Settings and check the account. |
| Your iPhone is locked or away | Unlock it on Wi-Fi or plug it in. |
| Another renewal is still running | Look for an open prompt on the Mac. Do not stop the other run. It may be waiting for the keychain. |

The full output is in `~/.personal-flow/logs/iphone-signer.log`.

**Renew Now** and `--force` install from the checkout as it is, even with uncommitted changes or on another branch. They still refuse an older build. To go back to one on purpose, run `bash scripts/resign-iphone.sh --force --allow-older`. An older app may not read newer data, so back up first. Until the checkout catches up with the phone, scheduled renewals keep refusing.

`~/.personal-flow/iphone-signing-status.json` records the installed version, build, expiry and source commit. `source_dirty` is true when the build included uncommitted changes. Older receipts and staged updates have no source commit.
