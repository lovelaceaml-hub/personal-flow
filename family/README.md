# Personal Flow Family • cloud edition

The family tag contains Mac 2.1 build 10, iPhone family 3.0 build 18, and a Cloudflare Worker. The owner phone and its weekly renewal job use the original app from main. Do not use the family bundle ID to refresh the owner's phone.

## Setup

Open the Mac Hub and go to Settings & iPhone > Family dictation. Choose Set up Cloudflare and approve Wrangler for a single free account with an active workers.dev subdomain. Setup uses the bundled worker, the existing provider keys and a generated management credential in the owner's Keychain. It never sends the owner's sync vault credentials. The bundled Python launcher uses Node, npm and Wrangler on the Mac. If approval expires, click setup again. The deployment is ready when the Hub can read the authenticated status.

Install the family iPhone project as described in [the iPhone guide](iphone/start.txt). The first install needs the family's second Apple Account and iPhone. Enable the Apple English speech asset in the containing app for offline fallback on supported devices. Pair using Show family code in the Hub. A cloud code uses the pf-cloud-v1 format. The older Personal Flow Family desktop helper remains available for home Wi-Fi operation. Its local code does not activate remote service.

## Operations

Only the Mac management token can issue a new pairing, inspect family usage, change the monthly estimate limit or revoke a phone. A single SQLite Durable Object serializes invitations and usage for this household. A one-use invitation lasts five minutes. After a successful claim the prior credential is invalidated. Activity counts and estimated spend survive revocation. Requests use authenticated HTTPS and WSS, fixed provider URLs, no redirects, bounded payloads, a model allowlist and per-minute throttling. Runtime observability is disabled. The application stores invitation and credential digests plus aggregate counts, not audio, transcripts, full request URLs or raw credentials in SQLite.

The meter resets on the first request of each UTC month. It applies only to the paired phone. The default estimate limit is $5. Live audio reserves 15 seconds at a time at $0.006 per minute and refunds unused seconds when the socket closes. File and writing estimates reserve before submission. Compressed recordings count as 600 seconds and text estimates include a fixed margin and the allowed output size. A retry can count again. This is an admission control estimate, not an invoice or provider-wide spending cap. Use $0 to pause or Revoke to remove access.

## Tests and release notes

The private [build check](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49913361505) verifies Swift packages, app and extension linking and simulator checks. The cloud test harness uses Miniflare from Wrangler 4.175.0, a temporary SQLite object and synthetic upstream services. Run test-worker.mjs with its module resolution set to that Wrangler installation. Run test-deploy.py with Python 3 for isolated deployment handoff tests. The local Worker runtime also passed streaming, saved-file transcription and polishing using synthetic speech and real Deepgram and Groq endpoints.

Before accepting live service, authenticate the permanent free account, verify the Hub sees the paired state, then confirm the phone passes Check connection over cellular with the Mac asleep. Dictate a new sentence and check it appears once. Disable networking and repeat after installing the offline English model. Verify the family usage counters on return. A temporary deployment or local fixture result is insufficient to certify those checks.
