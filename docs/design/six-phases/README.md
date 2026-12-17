# Six-phase design review

Open [index.html](index.html) for an offline preview. This file needs no account, microphone, calendar or production data. It makes no external requests. Notes in this mode remain in page memory. Export review downloads a local JSON copy.

Compare Recovery workspace and Compact inbox on Phone and Mac. Use Review step to inspect writing, recovery, protected snippets, insights, meetings and selective meeting access. All actions are simulated. Sharing grants access to the selected meeting in the example. Revoke removes that access.

## Optional private local feedback

Run the loopback server with an existing owner-only directory outside the checkout:

```sh
python3 docs/design/six-phases/preview.py /path/to/private/review-directory
```

Open the printed 127.0.0.1 address. Save step note writes to the private directory. Decisions are scoped by layout, surface and step. The page reads saved decisions on reload. To read the persisted record directly:

```sh
python3 docs/design/six-phases/preview.py /path/to/private/review-directory --read
```

The server binds only to loopback, accepts same-origin writes and checks revisions. Concurrent edits require a reload after a conflict. Stop the server with Control-C. No public hosting or external service is used. Keep notes free of personal data. Design approval does not authorize release.

## Verification

Headless Chrome checked navigation at 320, 375, 390, 430, 768 and 1100 pixels. Phone dock and Mac sidebar screenshots were inspected. Local feedback save, reload, direct readback and meeting access revocation were exercised. Browser emulation leaves native device and assistive technology checks open.

## Review record

The existing five-bar waveform, tone selector and neutral key layout carry forward. The native candidate uses recovery-first navigation. The offline board also presents an inbox-first alternative. The board is a fictional interaction model. The executable is the reference for actual permissions, data handling and system behavior.

| Step | Native decision | Check |
| --- | --- | --- |
| Writing | Show the proposed replacement, preserve the original and verify focus before applying | Switch the target field before applying |
| Recovery | Keep the original history item and save edits separately | Compare the saved copy with the original |
| Snippets | Explicit triggers and preview before replacing existing entries | Repeat the same import and verify exact Undo |
| Insights | Separate recorded speech from saved notes and Mac edits | Try a short sample, no sample and no timed words |
| Meetings | Separate manual recording from a reminder | Decline recording and interrupt a test session |
| Connections | Scope sharing to selected transcript snapshots | Revoke one meeting and verify a subsequent read is denied |

The desktop fixture produced all eight sections in narrow dark and larger light windows. The offline preview passed 48 navigation combinations and an additional 108 width and text-size checks after the navigation wrapping fix. These checks do not establish native VoiceOver or hardware behavior. Real credentials, account permissions and review feedback are excluded from source control.
