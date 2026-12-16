# One word library per person

Review version PF-WORDS-20261216-r1. This change is in the private review branch. The owner and family phones remain on their installed releases until separately updated.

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

## Verification and privacy

Use two temporary databases for the same encrypted vault and a third for a different user. Add the same word twice with different casing. Verify that the same-person copies merge without a duplicate, the other person's data stays distinct, and the other key cannot decrypt the snapshot. Delete the word, deliver an older snapshot, and verify the deletion persists. A deliberate later save must be able to restore it. Also verify stale removals, retry after partial migration and a saved correction rule with a pronunciation hint.

Test the actual suggestion bar using a fresh simulated field and a synthetic name. Check the one-letter case, a specific longer prefix and removal. Repeat on the family build. A simulator fixture proves presentation and storage logic. Live cross-device behavior still depends on the actual private account settings and a completed sync.
