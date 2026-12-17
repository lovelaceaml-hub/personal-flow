# Temporary owner transfer on iPhone Duo

This is a separate executable for the coordinator's one-time migration. Keep it outside the normal app targets. It has no network, sync, Keychain, recording, or retention code. It runs only on physical iPhone19,4 hardware with phone idiom and the owner app bundle ID. It has no interactive controls. The coordinator must independently match the intended Duo and the owner signing team before any installation.

Compile with the selected iPhoneOS SDK in private temporary storage.

```sh
sdk="$(xcrun --sdk iphoneos --show-sdk-path)"
xcrun --sdk iphoneos swiftc -parse-as-library -swift-version 5 \
  -target arm64-apple-ios26.0 -sdk "$sdk" scripts/duo/TransferMain.swift \
  -o "$PRIVATE_WORK/TransferMain"
```

The coordinator handles signing and installation using the owner identity, bundle `com.anthony.personalflow` and group `group.com.anthony.personalflow`. Verify a recovery build and backup before replacing the binary in place. Keep the keyboard, widgets and other group writers inactive. Keep the phone unlocked. A normal launch can trigger the 14-day recording and 30-day history cleanup. Keep cleanup and automatic sync suspended in the destination release until preserved records are protected.

## Launch and receipt

Use a fresh process per step. For example, after setting a private target variable, pass exactly one flag after the argument separator.

```sh
xcrun devicectl device process launch --device "$DUO_DEVICE" --terminate-existing \
  com.anthony.personalflow -- --pf-inspect
```

Read `Documents/PFTransfer/receipt.json` through the owner app data container. Before a retry, discard the previous receipt or check for a fresh modification time. Wait for the matching `mode` (inspect, import, verify or cleanup) and `status` equal to `ok`. A launch acknowledgment, stale receipt, missing receipt or `running` is insufficient. Wrong hardware, identity, unavailable group or invalid arguments can produce no receipt. The receipt contains aggregate table and audio counts, overall hashes and practice presence. Keep all manifests private because their paths contain recording names.

1. **`--pf-inspect`** creates `Documents/PFTransfer/snapshot/`. Copy it out privately and verify `Checksums.json` before merging. It contains `flow-data/recordings/`, an SQLite online backup at `flow-data/personal-flow.db` when present, and the two persistent preference domains in `Companion.plist` and `App Group.plist`. An absent database has no database hash. Inspect preserves orphan audio and reports missing audio references. The keyboard's separate defaults domain is outside this app's sandbox. The group retains a baseline of the original database, WAL and recording hashes. A repeat inspection requires the incoming directory to be absent and replaces the previous inspection snapshot.
2. **`--pf-import`** consumes the coordinator's reconciled folder at `Documents/PFTransfer/incoming/`. Put the files below directly inside it. Preserve the Duo's current rows, settings, deletions, local audio paths and files when merging. Resolve same-key conflicts and verify the chosen values locally. The tool rejects missing target keys, older update timestamps, replaced target audio, unresolved audio references, malformed databases and target changes since inspection. It leaves equal-timestamp content and settings conflict decisions to the coordinator.
3. **`--pf-verify`** reopens the real group, checks the database and recordings against the imported hashes, runs SQLite integrity checks, counts rows, and verifies the pending keyboard payload and companion practice value. Compare both successful receipts with the intended merged data. Check `history_items`, `quick_notes`, `vocabulary_items`, `recordings`, `audioReferences`, `missingAudio` and `unlinkedAudio`. A receipt confirms the staged keyboard handoff. The real extension must independently confirm consumption.
4. **`--pf-cleanup`** requires a successful separate verify. It rechecks live content and the parked target before removing snapshot, incoming and the group's private rollback state. Retain a verified external copy of the pre-import snapshot first. Cleanup keeps the receipt, the live data and the keyboard handoff. Complete this step before activating the keyboard or launching the official app.
5. Restore the official owner app in place. Verify playback, older records, keyboard preferences and practice history before QR provisioning and sync. Confirm the extension applied only missing values and removed the handoff. Verify the owner signer route and renewal separately.

## Local retention protection for build 19

Only on a private standalone copy of the reconciled owner database, mark the transferred records before computing incoming checksums. Do this once. The standard app skips automatic age cleanup for these active records. The marker is local to the device. New recordings retain normal cleanup, and explicit deletion still works.

```sql
BEGIN IMMEDIATE;
CREATE TABLE pf_transfer_keep (id TEXT PRIMARY KEY);
INSERT INTO pf_transfer_keep SELECT id FROM history_items WHERE deleted_at IS NULL;
COMMIT;
PRAGMA integrity_check;
```

Close the standalone database in DELETE journal mode. Verify that every active transferred history ID is marked and every stored audio path resolves. Recalculate all file checksums after closing the database. Verify the database, recording and manifest hashes independently on import and on the subsequent fresh-process readback. After the official keyboard runs with Full Access, inspect only its aggregate receipt in `Library/PFKeyboardTransfer-v1-receipt.json`. A successful app import alone does not prove keyboard preferences were consumed.

## Incoming format

```text
Documents/PFTransfer/incoming/
  Checksums.json
  Companion.plist
  App Group.plist
  Keyboard.plist
  flow-data/
    personal-flow.db
    recordings/
```

Use a standalone SQLite database in DELETE journal mode with no sidecars. Keep the recordings directory even when empty. Use regular files with original relative basenames, no nested recording directories or symlinks. Supply the three property-list dictionaries, using empty dictionaries for absent settings. `Checksums.json` is a flat JSON object mapping every required file and recording path relative to incoming to lowercase SHA-256 hex. Exclude the manifest itself and unrelated archive notes. Recompute after merging. The receipt's manifest digest covers Swift's sorted-key JSON encoding of that map, so compare individual file digests if the coordinator's JSON formatting differs. The recording digest covers the sorted map with `recordings/` prefixes. The keyboard digest covers the filtered binary plist.

Only missing `swipePracticeAggregateHistory` data is restored in companion defaults. Current owner source defines no portable App Group defaults, so the shared allowlist is empty. Group data lives in `flow-data`. The filtered keyboard dictionary is written directly as a binary plist at the real group root, `PFKeyboardTransfer-v1.plist`. Its keys are the original extension defaults names with original plist value types. The extension owns validation, preservation of target values, word-library migration and acknowledgment.

## Interruption and recovery

The staged folder and original data share a volume. Import uses an atomic directory exchange or an exclusive rename for a fresh target. The previous folder stays at `PFTransferState-v1/swap` in the group until cleanup. A caught failure rolls back the swap when the new live folder still matches the staged files. If another writer changes that folder, the tool preserves both versions for manual reconciliation. Unexpected termination can leave a staged or exchanged folder. Keep the phone and group intact. Avoid deleting the state or opening the normal app. If a valid commit record exists, retry verify. Otherwise inspect the private recovery state with an owner-signed recovery build and compare the baseline and both copies before continuing. A changed target before import requires a new snapshot and merge. The tool never uninstalls an app.
