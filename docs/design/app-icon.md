# Personal Flow iPhone app icon

| Review item | Version | Decision | Date |
| --- | --- | --- | --- |
| Default | Waveform v1 | Original five-bar artwork retained as the default source | 2026-12-16 |
| Dark | Midnight v1 | Pending appearance review | 2026-12-16 |
| Clear Light and Clear Dark | Waveform Mono v1 | Pending appearance review | 2026-12-16 |
| Tinted Light and Tinted Dark | Waveform Mono v1 | Pending appearance review | 2026-12-16 |

Five turquoise bars connect the Home Screen icon to the proposed dictation control. The Midnight appearance lowers the glare with a darker field and a softer mint. Clear and Tinted use the same five-bar silhouette, with the material and color set by iOS. The preview’s violet tint is one example. [Apple Home Screen appearance settings](https://support.apple.com/en-gb/guide/iphone/iph385473442/26/ios/26)

## Implementation and verification

- The iPhone companion app uses [AppIcon.icon](../../ios/App/AppIcon.icon) in the app target’s synchronized group. App.xcconfig selects `AppIcon`, and the previous single-image asset catalog was removed. [Apple Icon Composer documentation](https://developer.apple.com/documentation/xcode/creating-your-app-icon-using-icon-composer)
- [The comparison sheet](./icon-themes.png) shows Apple Icon Composer’s iOS 26 renders at 20, 40 and 60 pt using 3× samples. Five distinct bars remain visible in every sample.
- The packaged Default artwork matches the original opaque 1024 × 1024 sRGB PNG byte for byte. SHA-256 `f7bc742e3fa06e62bda2fcfc829d53cb1b5ca890f204360ebe1b6ca9592b903e`. [Private original PNG](https://drive.google.com/file/d/192HbzJ-YQYDPHpe3HnpYrtRcocOAhAMX/view)
- The asset compiler emitted no warnings or notices for the device and simulator. Both compiled catalogs passed catalog validation and identified `AppIcon` as the primary icon.
- Full cloud verification, physical iPhone appearance checks, and device rollout are tracked by the review coordinator. [Private comparison](https://drive.google.com/file/d/1r5qe0KEFKJ6rn_SeWVI7k_4sN14eHcj_/view) · [Editable package](https://drive.google.com/file/d/1alwef6ngCTtmx1ankYQOf2SYHvyXW_eu/view)

## Artwork generation

Media Studio used its included Codex image generation quota for both color appearances. Each generated 1254 × 1254 image was resampled to 1024 × 1024 and saved as RGB in sRGB. The mono layer uses five scalable white bars drawn to match the original silhouette.

### Default prompt

> Create an original production-ready iPhone app icon artwork for Personal Flow, a calm voice input and writing app. 1024 × 1024 square, opaque full-bleed art to all four hard square corners. Rich deep ink-teal background with a subtle central pool of teal and nearly black blue-green corners. At the exact center, a single unmistakable voice wave of exactly five separate thick vertical rounded capsules, all the same width, with clearly open and evenly spaced gaps. The heights create a loose arch: short, medium, tallest, slightly shorter than the second, short. Center each bar on the same horizontal axis. The mark spans around 58 percent of the canvas width, with the tallest bar around 49 percent of canvas height. Pale luminous turquoise, satin polished enamel with soft dimensional side shading and restrained shallow shadow. Strong silhouette and uniform strong contrast at 20 pt. The composition is elegant, clear, still and iconic. Avoid tiny details, hairlines, visual noise, decorative specks and glow spill. No mic silhouette, no glyphs, no letters, no text, no borders, no frames, no tile inside the tile, no rounded-square shape, no perspective, no mockup, no white or transparent areas. Generate the flat final square artwork only.

### Dark prompt

> Create a single square full bleed iPhone app icon for Personal Flow, as the midnight Dark appearance in a coordinated brand family. Its existing core mark is five distinct, evenly spaced, rounded vertical capsules centered across the tile: short, medium-tall, tallest, medium (slightly shorter than the second), short. Relative silhouette: the outer edges of the five bars sit at 19.5% and 80.5% across the tile, each bar is about 9% of the full tile wide, tallest bar spans roughly 44% of the full tile height, five bars' vertical centers sit near the middle. Keep the five gaps spacious. A blackened petroleum-teal backdrop fades into dark blue-green-black at all square corners, with at most subtle depth. Capsules are clear soothing glacier mint enamel (#62D8D0), matte-satin front faces with very subtle subdued sheen. The effect is professional, calm and lower glare for Dark mode, with strong small-size silhouette. No blur or halo, no outlined shapes, no borders, no text, no markings, no inner tile, no premasked rounded corners, no transparency, no mockup. Artwork only, 1024 × 1024.
