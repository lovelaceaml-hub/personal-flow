# Personal Flow Setup Guide

## 1. Mac Setup

1. Open `/Applications/Personal Flow.app`.
2. Allow **Microphone** and **Accessibility** when macOS asks.
3. Click the menu bar icon. If a permission is missing, the menu says **Allow Microphone Access…** or **Allow Accessibility Access…**. Then open the window: under **Needs attention**, Home lists a missing speech key, and a `Fn` / Globe key that opens the emoji picker, with **Fix**.
4. Add the keys (passwords) of your speech and writing services under **Settings → Providers**. The iPhone setup code needs an OpenAI key.
5. For sync, open **Settings → Devices**, paste a GitHub token with the gist permission, and choose **Create Private Gist**. That is an unlisted, encrypted file in your own GitHub account. It uploads the first copy and switches sync on.

All service keys are kept in the macOS Keychain (`com.anthony.personalflow.cloud`). If another dictation app should use the shortcut keys for a while, choose **Pause Hotkeys** in the menu bar. Home then offers **Resume**.

### If dictation copies instead of pasting

macOS has Secure Input switched on, usually because a password field is open. Personal Flow says so while you record and leaves the text on the clipboard. Click into an ordinary text field and press **⌘V** once. The app checks again for the next dictation and never pastes the previous one by itself.

If it keeps happening, close any password prompts and try a blank TextEdit document. If that works, save your work and reopen the app that failed. Leave password protections on.

## 2. iPhone Setup (Free Apple ID Personal Team)

1. Unlock the iPhone and connect it by USB or on the same Wi-Fi as the Mac.
2. On the Mac, choose **Settings → Devices → Renew Now**, or run `bash scripts/resign-iphone.sh --force`.
3. On the iPhone:
   - If asked, trust your developer certificate under **Settings → General → VPN & Device Management**.
   - In Personal Flow choose **Settings → Set up from Mac** and scan the code from **Settings → Devices → Show Setup Code** on the Mac. The code holds your keys, so show it only to your own phone.
   - Under **Settings → General → Keyboard → Keyboards → Add New Keyboard…** choose **Personal Flow**. Tap it and turn on **Allow Full Access**.
4. In any text field, switch to **Personal Flow** with the globe, tap the waveform at the upper right and wait for **Listening**.

How to use it: [the manual](USER-MANUAL.md#iphone-controls).

## 3. Automated 7-Day Renewal

The Mac checks at 8:00 AM and 11:30 PM, over Wi-Fi when the phone is on the same network. It renews about every other day, once fewer than 126 of the 168 hours are left. When `main` holds a newer build than the phone, it installs that at the next check and renews at the same time. For either, it checks the paired phone, builds the optimized release, and verifies all three signatures and profiles. It only records a successful install after the phone reports the expected app version and build.

A scheduled renewal stops, installs nothing and says why when:

- The Mac checkout holds an older build than the iPhone or the last signing receipt. Update the checkout.
- The checkout is not on `main`, or `ios`, `shared` or the signing scripts have uncommitted changes. This is checked again after the build.
- Apple returns a profile that ends no later than the current one. The next check tries again.

A renewal also installs the app from `main`, so the phone gets merged changes with it. If a try fails or the phone is away, the next check tries again without a notice. With fewer than 72 hours left, every scheduled run that fails sends one Mac notice. A run that stops because of the checkout always sends one. The title gives the time left and the text gives the cause:

| Notice | What to do |
| --- | --- |
| The iPhone app did not build | Fix the build on `main`. The phone is not the problem. |
| Apple account or signing failed | Check the account in Xcode Settings. |
| Apple did not extend the 7-day profile | Wait for the next check. If it repeats, open Xcode Settings and check the account. |
| Your iPhone is locked or away | Unlock it on Wi-Fi or plug it in. |
| Another renewal is still running | Look for an open prompt on the Mac. Do not stop the other run. It may be waiting for the keychain. |

The full output is in `~/.personal-flow/logs/iphone-signer.log`.

**Renew Now** and `--force` install from the checkout as it is, even with uncommitted changes or on another branch. They still refuse an older build. To go back to one on purpose, run `bash scripts/resign-iphone.sh --force --allow-older`. An older app may not read newer data, so back up first. Until the checkout catches up with the phone, scheduled renewals keep refusing.

`~/.personal-flow/iphone-signing-status.json` records the installed version, build, expiry and source commit. `source_dirty` is true when the build included uncommitted changes. Older receipts have no source commit.
