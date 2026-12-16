# Personal Flow iPhone app icon

| Review item | Version | Decision | Date |
| --- | --- | --- | --- |
| iPhone home screen, search and Settings icon | Waveform v1 | Integrated proposal, pending Anthony’s approval | 2026-12-16 |

The five turquoise bars carry the voice waveform from the proposed dictation control onto a deep teal field. Wide gaps preserve the silhouette at small sizes. The full-bleed square source leaves corner masking to iOS. Build 16 and the archived family build 18 both lack a bundled custom icon in source.

## Implementation and review

- The iPhone companion app uses [AppIcon.png](../../ios/App/Assets.xcassets/AppIcon.appiconset/AppIcon.png) as a single-size universal iOS icon. The asset catalog lives in the app target’s synchronized group and App.xcconfig selects `AppIcon`. [Apple asset catalog documentation](https://developer.apple.com/documentation/xcode/configuring-your-app-icon)
- Reviewed the image at large scale and at 20, 40 and 60 pt using 3× previews on light and dark backgrounds. The five bars and their gaps are visually distinct at all three sizes. The rounded corners shown in the previews are approximate. Device rendering and system-tinted icon styles still need review.
- Xcode’s asset compiler produced the catalog and primary icon metadata for both device and simulator. The source is an opaque 1024 × 1024 sRGB PNG.
- The owner-only Drive copy matches the source SHA-256 `f7bc742e3fa06e62bda2fcfc829d53cb1b5ca890f204360ebe1b6ca9592b903e`. [Private PNG](https://drive.google.com/file/d/192HbzJ-YQYDPHpe3HnpYrtRcocOAhAMX/view)
- Design approval and device rollout are pending.

## Artwork generation

Media Studio used its included Codex image generation quota. The generated 1254 × 1254 artwork was resampled to 1024 × 1024 and saved as RGB in sRGB.

> Create an original production-ready iPhone app icon artwork for Personal Flow, a calm voice input and writing app. 1024 × 1024 square, opaque full-bleed art to all four hard square corners. Rich deep ink-teal background with a subtle central pool of teal and nearly black blue-green corners. At the exact center, a single unmistakable voice wave of exactly five separate thick vertical rounded capsules, all the same width, with clearly open and evenly spaced gaps. The heights create a loose arch: short, medium, tallest, slightly shorter than the second, short. Center each bar on the same horizontal axis. The mark spans around 58 percent of the canvas width, with the tallest bar around 49 percent of canvas height. Pale luminous turquoise, satin polished enamel with soft dimensional side shading and restrained shallow shadow. Strong silhouette and uniform strong contrast at 20 pt. The composition is elegant, clear, still and iconic. Avoid tiny details, hairlines, visual noise, decorative specks and glow spill. No mic silhouette, no glyphs, no letters, no text, no borders, no frames, no tile inside the tile, no rounded-square shape, no perspective, no mockup, no white or transparent areas. Generate the flat final square artwork only.
