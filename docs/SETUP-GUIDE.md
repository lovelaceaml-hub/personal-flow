# Personal Flow Setup Guide

## 1. Mac Setup

1. Launch `/Applications/Personal Flow.app` (already installed and running).
2. Grant **Microphone** and **Accessibility** permissions when macOS prompts.
3. Open **Settings** in the Personal Flow Hub:
   - If `Fn` / Globe opens the Emoji picker, click the 1-click **Set Fn to Do Nothing** button in Home or Settings.
   - Use the **Pause Hotkeys** toggle in the menu bar or Hub anytime you want Wispr Flow to handle hotkeys without conflict.
   - Deepgram Nova-3, Groq Turbo, OpenAI, and Encrypted Gist sync keys are stored in macOS Keychain (`com.anthony.personalflow.cloud`) and editable in **Settings**.

## 2. iPhone Setup (Free Apple ID Personal Team)

1. Unlock your iPhone and connect it on the same Wi-Fi network or via USB.
2. Click **Refresh iPhone Now** in Mac Settings (or run `bash scripts/resign-iphone.sh --force`).
3. On iPhone:
   - Go to **Settings > General > VPN & Device Management** and trust your Apple ID developer certificate if prompted.
   - Open **Personal Flow**, tap **Scan Mac Setup QR Code** in **Settings**, and scan the QR code shown in Mac Settings.
   - Go to **Settings > General > Keyboard > Keyboards > Add New Keyboard... > Personal Flow**, then tap it and enable **Allow Full Access**.
4. In an editable field, switch to **Personal Flow** with the globe key. Swipe across the letters of an English word, or tap **Dictate** and wait for **Listening**. Open the companion app when you want to record a Quick Note.

## 3. Automated 7-Day Renewal

The Mac checks at 10:15 AM and 8:15 PM. With fewer than 72 hours left, it checks the paired phone, builds the optimized release, and verifies all three signatures and profiles. It only records a successful install after the phone reports the expected app version and build.

If Xcode returns the same expiration date, the automatic check skips the reinstall and reports that renewal is still pending. The next scheduled check tries again. A reminder appears if the phone is unreachable with under 48 hours left or if Xcode has not extended a profile with under 24 hours left. Unlock the phone and use **Refresh iPhone Now** to run a manual install. Check the displayed expiration date afterwards.
