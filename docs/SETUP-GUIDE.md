# Personal Flow Setup Guide

## 1. Mac Setup

1. Launch `/Applications/Personal Flow.app` (already installed and running).
2. Grant **Microphone** and **Accessibility** permissions when macOS prompts.
3. Open **Settings** in the Personal Flow Hub:
   - If `Fn` / Globe opens the Emoji picker, click the 1-click **Set Fn to Do Nothing** button in Home or Settings.
   - Use the **Pause Hotkeys** toggle in the menu bar or Hub anytime you want Wispr Flow to handle hotkeys without conflict.
   - Optionally paste your `ANTHROPIC_API_KEY` in Settings (OpenAI key and Encrypted Gist sync are already provisioned in Keychain).

## 2. iPhone Setup (Free Apple ID Personal Team)

1. Ensure Xcode's iOS 26.5 platform component is installed (`Xcode > Settings > Components`, or `xcodebuild -downloadPlatform iOS`).
2. Unlock your iPhone and connect it to the same Wi-Fi network or via USB.
3. Click **Refresh iPhone Now** in Mac Settings (or run `bash scripts/resign-iphone.sh --force`).
4. On iPhone:
   - Go to **Settings > General > VPN & Device Management** and trust your Apple ID developer certificate if prompted.
   - Open **Personal Flow**, tap **Scan Setup QR**, and scan the QR code shown in Mac Settings.
   - Go to **Settings > General > Keyboard > Keyboards > Add New Keyboard... > Personal Flow**, then tap it and enable **Allow Full Access**.
5. Optional convenience: bind your iPhone **Action Button** or **Control Center** control to **Start Flow** so you can start a 1-hour warm Flow Session from anywhere.

## 3. Automated 7-Day Renewal

The `com.anthony.personal-flow-signer` LaunchAgent checks your iPhone provisioning profile twice daily (10:15 AM and 8:15 PM). When under 72 hours remain and your iPhone is reachable, it rebuilds and installs automatically. If under 48 hours remain while unreachable, it sends a macOS notification reminding you to unlock your iPhone.
