# Family iPhone Settings review

The overlay applies the owner branch’s Settings layout to a disposable export of `archive/iphone-family-cloud-2026-12-16`. Run it from the design branch checkout. Set the temporary directory outside any Git working tree.

```sh
set -euo pipefail
family_preview_root="$(mktemp -d)"
git archive archive/iphone-family-cloud-2026-12-16 | tar -x -C "$family_preview_root"
python3 docs/design/family-preview/apply_settings.py "$family_preview_root"
```

Point the existing comparison build at `$family_preview_root/ios/PersonalFlow.xcodeproj`. If needed, provide `--owner-settings` with the absolute path to the candidate `SettingsIOSTab.swift`. Start with a fresh export for each run. The script verifies the archived companion view and replaces only its Settings section. It leaves the archived bundle, entitlements, family panel, pairing code, keyboard, transport and offline English setup intact.

Live status describes the configured family route when a pairing and the archived streaming marker are present. The toggle updates only the existing streaming preference through the archived host save method. It is disabled when the family route is unavailable. The archived coordinator still controls connection and fallback. Use **Check connection** to verify actual reachability. Re-pairing follows the archived defaults.

Owner key editing, owner QR setup and encrypted sync are absent from the generated Settings screen. The overlay does not read device storage, credentials, recordings or real pairing codes.

## Simulator comparison

In a DEBUG iOS simulator runner use `SettingsDesignFixture.makeViewController()` at 375 × 812 points. The default is a configured family cloud route with English offline backup enabled. Use `isCloud: false` for home Wi-Fi, `providerConfigured: false` for unpaired, `offlineReady: false` for pending offline setup, and `liveStreaming: false` for streaming off. `colorScheme` and `dynamicTypeSize` match the owner fixture.

The fixture uses in-memory state and a fictional family panel. Connection, pairing and microphone actions require the live family app. No CI fixture needs access to a real family token.
