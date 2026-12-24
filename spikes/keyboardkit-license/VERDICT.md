# Phase 0B Gate 1 — KeyboardKit license verdict

**Decision: DO NOT USE KeyboardKit. Build the English QWERTY natively on Apple's `UIInputViewController` APIs.**

Decided 2026-08-05. The plan's rule (Decisions log #2) is: *"use KeyboardKit only if the exact pinned version's license clearly permits this private app; otherwise build the English QWERTY directly on Apple's keyboard APIs."* The exact pinned version evaluated is the then-latest release, **10.7.3**.

## Evidence archived here

| File | What it is | SHA-256 |
|---|---|---|
| `LICENSE-10.7.3.txt` | LICENSE at tag `10.7.3` (byte-identical to `main`) | `28c8a69341aa6a524637f65dbc5932c35c6220fce2008f63b38f66e4ef2b3fcc` |
| `Package-10.7.3.swift` | `Package.swift` at tag `10.7.3` | `62601116d3bf3b0850c0d7686bfc5d588112993e28c6a8f0620ff975702d8224` |
| `LICENSE-master-branch-2016-2025-saidi.txt` | LICENSE on the stale `master` branch (older, different licensor) | `21bab845cf7aeb55a112847de6b77eb9c7a983b7d8169152a99c707d9e942b59` |

Retrieved from `raw.githubusercontent.com/KeyboardKit/KeyboardKit` on 2026-08-05.

## Why it fails the rule

1. **It is not MIT.** Third-party summaries (including web search results) still describe KeyboardKit as MIT — that is stale. The actual `LICENSE` at 10.7.3 is titled **"Closed Source License"**, © 2016-2026 Kankoda Sweden AB. Any decision made from the search-result summary would have been wrong; this is why the license was read at the pinned tag.
2. **No clear grant of use.** The license states the software "is free to start using" and that pro features "require a valid license" — but it never grants an explicit, unambiguous right to use the library in an application. "Free to start using" is marketing phrasing, not a license grant. The rule requires the license to *clearly permit* this app. It does not.
3. **The terms are not stable across versions.** The `master` branch carries a materially stricter license under a different licensor (Daniel Saidi, © 2016-2025) requiring "a valid license key and a prior mutual and written agreement" for *any* use. A dependency whose license text changes licensor and permissions between refs is a poor foundation for a long-lived pin.
4. **It is a closed binary that ships a license-enforcement runtime.** `Package.swift` at 10.7.3 resolves to a `binaryTarget` (`KeyboardKit.zip` XCFramework) plus a required dependency on **LicenseKit 2.1.3**. Two consequences:
   - The source cannot be audited, so "no telemetry" cannot be verified — directly against this project's core promise that speech and typing never leave Anthony's hardware.
   - License-validation code would run **inside the keyboard extension**, which has the tightest memory budget and the most sensitive privacy posture in the whole system (Full Access). Adding an unauditable, network-capable dependency there is unjustifiable for a private personal app.

Points 2 and 3 alone decide it under the plan's rule. Point 4 means that even a permissive license would have argued against adopting it here.

## Consequence for the build

- No third-party keyboard dependency. `ios/KeyboardCore/` — described in the plan skeleton as "the local package pinning the keyboard dependency" — instead becomes **the local package holding our own native QWERTY implementation**. Same location, same freeze rules; only its contents change.
- Scope impact: none beyond what was already budgeted. The plan's risk register already carried "KeyboardKit license unusable → fallback = native QWERTY on Apple APIs (scope already budgeted)", and Decisions log #2 already accepted lighter-than-Apple autocorrect either way.
- Phase 3's checkpoint ladder is unchanged: shared contracts package → stock QWERTY types → keyboard behaviors → …

## Re-opening this decision

Only re-open if Kankoda publishes an unambiguous grant (e.g. a real OSI license) for a specific pinned version **and** ships auditable source rather than a binary target. Record any such change in `docs/intelligence/register.jsonl` — do not swap the dependency in mid-phase.
