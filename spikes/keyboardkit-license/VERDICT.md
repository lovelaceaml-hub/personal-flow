# KeyboardKit: not used

Decided August 5, 2026. The English keyboard is our own, built on Apple's `UIInputViewController`, in `ios/Keyboard` and `ios/KeyboardCore`. No third-party keyboard code.

The rule was: use KeyboardKit only if the license of the exact version clearly permits this app. Version 10.7.3, the newest then, does not.

1. **It is not open source.** Summaries on the web still call it MIT. The license at that tag is titled "Closed Source License", from Kankoda Sweden AB.
2. **It never clearly grants use.** It says the software "is free to start using" and that pro features need a license. That is not a grant.
3. **The terms change between versions.** The old `master` branch has another licensor and asks for a key and a written agreement for any use.
4. **It cannot be read.** The package downloads a binary and needs LicenseKit 2.1.3, which would check a license inside the keyboard. Nobody could verify what that code does with typed text.

Points 2 and 3 decide it. Point 4 would speak against it even with a good license.

**Look again only if** a fixed version has a real open source license and ships its source. Record that in the [register](../../docs/intelligence/register.jsonl).

## Evidence

Fetched from `raw.githubusercontent.com/KeyboardKit/KeyboardKit` on August 5, 2026.

| File | What it is | SHA-256 |
| --- | --- | --- |
| `LICENSE-10.7.3.txt` | License at tag `10.7.3`, the same as `main` that day | `28c8a69341aa6a524637f65dbc5932c35c6220fce2008f63b38f66e4ef2b3fcc` |
| `Package-10.7.3.swift` | `Package.swift` at tag `10.7.3` | `62601116d3bf3b0850c0d7686bfc5d588112993e28c6a8f0620ff975702d8224` |
| `LICENSE-master-branch-2016-2025-saidi.txt` | License on the old `master` branch | `21bab845cf7aeb55a112847de6b77eb9c7a983b7d8169152a99c707d9e942b59` |
