# Hosting Decision

Historical record. The daemon, HTTP fixtures, and associated tooling are retired.

## Status

- **Decision:** Approved for local deployment only
- **Provider and plan:** Anthony's Mac and iPhone; Tailscale Serve for scoped authenticated personalization sync plus a narrow Mac-initiated single-use pairing bootstrap, with emergency phone web access separately disabled by default and explicitly time-enabled. No public cloud host.
- **Architecture:** Loopback FastAPI daemon, native Mac client/window, native iPhone app/keyboard, encrypted local stores, Mac-authoritative personalization replica over Tailscale.
- **Pre-release isolation:** Quality-parity work uses only launchd `com.anthony.personal-flow.quality-parity`, loopback 8827, tailnet HTTPS 9444, and ignored `.quality-parity-state`; production 8825/8444 remain unchanged until final cutover.
- **Reason this fits the app:** Single-person, local-private, ML-heavy dictation with a hard no-silent-egress boundary.
- **Reviewed on:** 2026-08-16

## Questionnaire summary

- **Application type:** Offline-first, AI-heavy, local-private.
- **Access:** Single-person.
- **Authentication / roles:** Device authentication plus scoped local/device credentials; no roles.
- **Database / real-time data:** Encrypted local database; typed request ledger; no hosted database.
- **Uploads / media:** Local microphone/audio only. Phone web upload is emergency-only over the tailnet.
- **Background jobs / email / AI:** Local serialized model jobs. Anthropic/OpenAI BYOK actions are explicit and confirmed.
- **Daily visits:** One user, frequent sessions.
- **Peak simultaneous users:** One person; multiple local clients must still be race-safe.
- **Scheduled bursts:** None.
- **Main user location:** Anthony's devices in the United States.
- **Important secondary regions:** None.
- **Data sensitivity:** Ordinary confidential personal/company text; no PHI.
- **Availability requirement:** Dictation baseline must continue without internet; iPhone free signing has an honest emergency fallback.
- **Cold-start tolerance:** Measure-then-warm; instant-first smart warm target.
- **Public-content freshness:** None.
- **Custom domain:** Existing tailnet hostname only; never public Funnel.
- **Monthly budget:** $0 infrastructure; optional user-owned model/API spend only after confirmation.
- **Existing hosting and migration benefit:** Existing LaunchAgent/loopback daemon and tailnet can be hardened instead of migrated.

## Recommended services and settings

| Area | Decision |
| --- | --- |
| Hosting | Local LaunchAgent on Mac; native installed clients |
| Authentication | Touch ID/Face ID/device passcode + Keychain credentials; Mac-initiated, rate-limited, short-lived single-use claim for first/re-pair only |
| Database | Encrypted local SQLite or equivalent after benchmark |
| Storage | Owner-only encrypted local files; personalization-only encrypted backup |
| Region / co-location | On Anthony's devices |
| Memory | Bound model residency; one ASR plus small cleanup model after device benchmark |
| Concurrency | One model owner; transactional multi-client request ledger |
| Minimum instances | One local daemon while enabled |
| Maximum instances | One production daemon/model consumer |
| Static asset caching | Local packaged assets only |
| Public content caching | None |
| Private content caching | No browser caching of sensitive responses |
| Deployment route | Signed Mac/iPhone packages; free-profile re-sign automation; loopback daemon |
| Production route | Tailnet `8444 → 127.0.0.1:8825`; normal policy exposes scoped authenticated personalization replica APIs plus the narrow pairing claim; emergency web/recording/static/history routes are disabled by default |
| Test route | Temporary tailnet `9444 → 127.0.0.1:8827`; snapshot, verify no Funnel, test normal/emergency policy, then remove only 9444 |
| Expected monthly cost band | $0 local infrastructure; explicit BYOK spend varies |

## Performance acceptance targets

Web-vitals targets are not the primary gate for native/local software. Applicable targets are:

- Native/window first useful state ≤1.5 seconds warm and clearly staged cold.
- Representative cleaned dictation delivered within 3 seconds for at least 90% of the frozen trial set.
- Capture start must retain quiet/numeric first words and headset wake pre-roll.
- UI actions should acknowledge within 100 ms; local data views within 500 ms at p95 on the target Mac/iPhone.
- No material degradation across 40 ordinary dictations or a 20-minute session.
- Emergency phone web: ≤2.5-second LCP, ≤200 ms INP, ≤0.1 CLS on the tailnet.

## Cost controls

- **Budget alerts:** Provider-side user setting for Anthropic/OpenAI; no app-owned cloud account.
- **Manual review threshold:** Every BYOK request is previewed and confirmed; monthly usage summary remains local.
- **Expected monthly band:** $0 local baseline.
- **Provider calculator / pricing links checked:** Deferred until BYOK implementation because current pricing is time-sensitive.
- **Automatic shutdown:** Model lifecycle uses memory-pressure and idle policies. Emergency web is disabled by default; its time-bounded route policy/credential closes after use while the API-only production sync route remains available.

## Upgrade triggers and exceptions

- **Upgrade when:** Anthony deliberately chooses Apple Developer Program or different hardware after the parity trial; neither is required by this plan.
- **Keep one warm instance when:** Recent dictation activity predicts another request and memory pressure is acceptable.
- **Raise maximum instances when:** Never for ML execution; pre-release ML gates temporarily stop and then restore production under the active plan's approved maintenance protocol. Non-model I/O may be concurrent with tested bounds.
- **Approved performance or cost exceptions:** Free weekly iPhone re-signing is an accepted availability compromise with alerts and emergency fallback.
- **Deployment approval and date:** Local-only direction approved by interview on 2026-08-16; each signed release remains gated by the active plan.
