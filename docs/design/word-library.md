# One word library per person

Version PF-WORDS-20261216-r1. The owner Duo release includes the approved library changes from [PR #11](https://github.com/lovelaceaml-hub/personal-flow/pull/11). The family build remains separate. The family overlay below describes the tested candidate and does not imply installation on the family phone.

## Using the library

In the app open **Library → Words**, search for the spelling and add it if missing. Enter the preferred spelling directly. Provide a misheard form only when a specific dictation correction is wanted. A spelling-only entry does not create a replacement rule. A correction keeps its own spelling and deletion identity. Several corrections can point to the same preferred word.

| Where a word is added | Where it goes |
| --- | --- |
| Mac or owner iPhone, encrypted library configured | Into that person's existing library. The encrypted sync service can carry it to other devices using that same vault. A device must actually complete sync to pick up remote changes. |
| Paired family iPhone | Into its separate family app group. Cloud dictation pairing has no credentials for the owner's encrypted library. This release keeps the family library local. |
| Keyboard with Full Access | Into the containing app's vocabulary. Explicit additions and deletions request sync if this person has configured it. |
| Keyboard without Full Access | Into the keyboard's local list. The next normal, nonprivate session with Full Access imports those deliberate additions into that person's library. |
| Private Typing | Pauses use of the personal keyboard list and the import of local entries. This preference does not change which service processes dictated audio. |

There are no tone-specific word profiles. Keyboard corrections, calibration and emoji recents remain independent of the vocabulary sync. Do not use an owner's setup code on another person's phone.

## Why one letter behaved badly

The old prefix matcher appended the first 64 vocabulary items before ordinary system suggestions. A saved name near the start of the alphabet could appear immediately. The revised matcher selects a short list of ordinary words for a single letter and keeps useful phrase context. It skips the personal list, system spelling and completion callbacks at that point.

| Typed example | Expected behavior |
| --- | --- |
| a | and, are |
| A | And, Are |
| I a | am first |
| thank y | you first |
| al, ald, with the fictional long word Alderwick saved | No premature library offer for Alderwick |
| alde | Alderwick may appear with its saved capitalization |

For a personal completion, a two- to four-character word needs two typed letters, a five- to seven-character word needs three, and longer terms need four. Exact matches are not offered again. The keyboard uses up to 256 active spellings for its prediction and swipe cache. The full library can still be searched in the app. A separate learned correction is never a blanket command to replace one letter.

## Matched iPhone rendering

The two simulator runs use fictional entries. The prior dictionary required a misheard form. The new library accepts a mixture of simple spellings and correction pairs. The family build has local storage and a separate cloud service for speech. No real dictionary or credential data was used.

| Typed input | Installed baseline logic | Review candidate |
| --- | --- | --- |
| a | ![Before typing one letter](word-evidence/before-single-letter.png) | ![After typing one letter](word-evidence/after-single-letter.png) |
| alde | ![Before distinctive prefix](word-evidence/before-specific-prefix.png) | ![After distinctive prefix](word-evidence/after-specific-prefix.png) |
| Library | ![Before](word-evidence/before-library-375-light.png) | ![After](word-evidence/after-library-375-light.png) |

[Dark appearance](word-evidence/after-library-390-dark.png) · [Enlarged text at 320 points](word-evidence/after-library-320-large.png)

## Verification and privacy

Use two temporary databases for the same encrypted vault and a third for a different user. Add the same word twice with different casing. Verify that the same-person copies merge without a duplicate, the other person's data stays distinct, and the other key cannot decrypt the snapshot. Delete the word, deliver an older snapshot, and verify the deletion persists. A deliberate later save must be able to restore it. Also verify stale removals, retry after partial migration and a saved correction rule with a pronunciation hint.

Test the actual suggestion bar using a fresh simulated field and a synthetic name. Check the one-letter case, a specific longer prefix and removal. Repeat on the family build. A simulator fixture proves presentation and storage logic. Live cross-device behavior still depends on the actual private account settings and a completed sync.


[Old keyboard capture](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49934341750) · [Family keyboard and library capture](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49933635043) · [Mac Hub diagnostic](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49934100721) · [Xcode 27.2 checks](https://github.com/lovelaceaml-hub/personal-flow/actions/runs/49934827563)

The family run includes the archived relay, pairing, offline speech and separate app identifiers. The named tests ordinarySingleLetter, specificPersonalPrefix and removedPersonalWord verify the actual mounted keyboard. A 100-swipe sequence and the warm latency gate also passed. The Mac diagnostic exercised a plain word, duplicate addition, deletion and a retained correction. The synthetic tests do not establish real account sync or on-device deployment of these changes.
