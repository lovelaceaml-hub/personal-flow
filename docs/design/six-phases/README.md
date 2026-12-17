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
