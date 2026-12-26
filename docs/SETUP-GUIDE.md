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

## 3. Family iPhones

Everyone in the family gets the same app and the same version as you, with a library of their own. Their history, words, styles and settings stay on their iPhone and never join yours. Your provider keys and your sync never reach it: it dictates through the family service in your own Cloudflare account, with a monthly limit for each person.

**Once, on the Mac:** save the Deepgram and Groq keys, then choose **Settings → Devices → Family iPhones → Set Up Family Service** and approve it in the browser. After an update that changes the service, the same place has **Update Service**.

**For each person:**

1. Connect their iPhone with a cable, unlock it and tap **Trust**. Only one new iPhone may be connected.
2. In **Family iPhones** type a name and choose **Add iPhone**. The same without the Mac app: `bash scripts/add-family-phone.sh NAME`. It builds the app, signs it and installs it.
3. On their iPhone, trust the developer certificate and add the keyboard, as in [iPhone setup](#2-iphone-setup-free-apple-id-personal-team). If iOS asks for **Developer Mode**, turn it on under **Settings → Privacy & Security** and choose **Add iPhone** again.
4. The Mac then shows a code. In Personal Flow on their iPhone choose **Settings → Family connection → Scan Code**. The code works once, for five minutes. **Manage → Show Code** makes a new one.

From then on the renewal below does every phone: yours first, then each family iPhone. One that fails does not stop the others. **Manage** has the monthly limit, an update right now, and **Remove**.

The names and the phones are only in `~/.personal-flow/phones.json` on this Mac, and each phone's receipt is in `~/.personal-flow/phones`. All family iPhones share one set of app ids, because a free Apple team may make only a few. A free team also has room for a limited number of iPhones and for three apps on each.

**The iPhone that had a family app of its own** goes first, before **Add iPhone** for anyone else. Do not delete the old app. That would delete its library.

1. Choose **Update Service**. The list must then show a **Family phone** with an amount for this month. If it says **Needs a code**, stop: the service does not know that iPhone any more.
2. With that iPhone near the Mac, run `bash scripts/add-family-phone.sh --move NAME`. It installs this app over the old one under the same ids, so the history, words, settings and connection stay.
3. On that iPhone, make one live dictation first. Then look at its history and words.

## 4. Automated 7-Day Renewal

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
| Your iPhone, or a family iPhone, is locked or away | Unlock it on Wi-Fi or plug it in. |
| Another renewal is still running | Look for an open prompt on the Mac. Do not stop the other run. It may be waiting for the keychain. |

The full output is in `~/.personal-flow/logs/iphone-signer.log`.

**Renew Now** and `--force` install from the checkout as it is, even with uncommitted changes or on another branch. They still refuse an older build. To go back to one on purpose, run `bash scripts/resign-iphone.sh --force --allow-older`. An older app may not read newer data, so back up first. Until the checkout catches up with the phone, scheduled renewals keep refusing.

`~/.personal-flow/iphone-signing-status.json` records the installed version, build, expiry and source commit. `source_dirty` is true when the build included uncommitted changes. Older receipts have no source commit.
