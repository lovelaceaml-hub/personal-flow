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
4. Switch to the **Personal Flow** keyboard in any app. On the in-keyboard build (`spike/keyboard-webmic`), tap the mic button directly, with no screen switching. On the current `main` release, tap **Start Flow** once in the Personal Flow app first, then swipe back. The in-keyboard build is not yet device-verified (see `docs/HANDOFF.md`).

## 3. Automated 7-Day Renewal

The `com.anthony.personal-flow-signer` LaunchAgent checks your iPhone provisioning profile twice daily (10:15 AM and 8:15 PM). When under 72 hours remain and your iPhone is reachable, it rebuilds and installs automatically. If under 48 hours remain while unreachable, it sends a macOS notification reminding you to unlock your iPhone.
