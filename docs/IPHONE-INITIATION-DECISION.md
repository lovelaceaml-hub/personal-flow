# iPhone initiation decision record

## Decision

A custom keyboard extension cannot use the microphone and has no supported public API to
launch or foreground its containing app. Personal Flow will not rely on
`NSExtensionContext.openURL`, responder-chain walking, private API, or any undocumented
escape (plan Rule 9). The keyboard may at most arm a request through the App Group and show
the user a one-action manual return.

## Evidence

Evidence captured 2026-08-19 from Xcode 26.6, build 17F113, iPhoneOS 26.5 SDK:

- `/Applications/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS26.5.sdk/System/Library/Frameworks/AppIntents.framework/Modules/AppIntents.swiftmodule/arm64e-apple-ios.swiftinterface:971` — `public protocol AudioRecordingIntent : AppIntents.SystemIntent`.
- The same AppIntents swiftinterface has `static var openAppWhenRun` at line 560,
  `public protocol ControlConfigurationIntent : AppIntents.AppIntent` at line 87,
  `public protocol AppShortcutsProvider` at line 2174, and `public protocol OpenIntent`
  at line 9970.
- `/Applications/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS26.5.sdk/System/Library/Frameworks/WidgetKit.framework/Modules/WidgetKit.swiftmodule/arm64e-apple-ios.swiftinterface:1271` — `public struct ControlWidgetButton`; line 607 — `func widgetURL(_:)`.
- `/Applications/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS26.5.sdk/System/Library/Frameworks/UIKit.framework/Headers/UIInputViewController.h:56` declares `hasFullAccess` and no open-app API.
- `/Applications/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS26.5.sdk/System/Library/Frameworks/Foundation.framework/Headers/NSExtensionContext.h:25` declares `openURL:completionHandler:`; its availability is extension-point restricted and the keyboard extension point does not support general app launch.
- `docs/RESEARCH-VOICE-DICTATION-2026-08-16.md:62–64` records the keyboard microphone/open-app boundary and the approved public-entry approach.
- `docs/USER-JOURNEYS.md:21–25` records that iOS prevents direct keyboard initiation and requires an approved public entry.

## Inventory of supported public entry points

| Entry point | Public API | OS floor | Who triggers | Starts capture immediately? | What the public API proves |
|---|---|---:|---|---|---|
| Open the app directly | Home Screen/App Library/Spotlight/Siri “Open Personal Flow” | iOS 14 | User | No | Opens/foregrounds the app through a supported API; capture then starts in-app — behavior to prototype. |
| Action Button → App Shortcut | `AppShortcutsProvider` + `AppIntent` with `openAppWhenRun` | iOS 16 | User | No | `openAppWhenRun` is public; capture then starts in-app — behavior to prototype. |
| Action Button/Control Center → recording | `AudioRecordingIntent` | iOS 18+ | User | Unproven | The protocol exists in the SDK; whether capture can start without foregrounding is UNPROVEN and must be measured on device. |
| Control Center control | `ControlWidgetButton` + `ControlConfigurationIntent` with `openAppWhenRun` | iOS 18+ | User | No | `openAppWhenRun` is public; capture then starts in-app — behavior to prototype. |
| Lock Screen/Home Screen widget deep link | `widgetURL`, WidgetKit | iOS 14 | User | No | Opens/foregrounds the app through a supported API; capture then starts in-app — behavior to prototype. |
| Shortcuts app / Siri phrase | App Shortcuts | iOS 16 | User | No | Opens/foregrounds the app through a supported API; capture then starts in-app — behavior to prototype. |
| Keyboard “arm + manual switch” | App Group request/arm state | iOS 14 | User, then one manual switch | No | Not a launch. |

## Viable journeys for Step 10 to prototype

1. **Action Button → App Shortcut** (`openAppWhenRun`) then in-app capture — `viable — prototype in Step 10`. Verify iOS version on Anthony's iPhone 16 Pro Max, Action Button availability, and capture timing.
2. **Control Center control** (`openAppWhenRun`, iOS 18+) then in-app capture — `viable — prototype in Step 10`. Verify control install UX and capture timing on the real device.
3. **Lock Screen/Home Screen widget deep link** then in-app capture — `viable — prototype in Step 10`. Verify widget behavior and capture timing on the real device.

`AudioRecordingIntent` — candidate only; prototype after (1)–(3) and only if its background-capture behavior is proven on device.

Keyboard arm + manual switch — fallback handoff, not a launch.

## What is forbidden

- The unsupported promise that the keyboard can launch or foreground the containing app; the keyboard cannot do either through a supported public API.
- Auto-capture without a user gesture.
- Responder-chain walking, private API, or any undocumented escape.

## Carry-forward

Step 10 must show Anthony these options and record his choice. Steps 12/13 implement only
the frozen choice.
