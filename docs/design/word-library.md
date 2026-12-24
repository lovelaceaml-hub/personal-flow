# One word library per person

Approved December 16, 2026. How to add words is in [the manual](../USER-MANUAL.md#your-own-words).

A word needs only the spelling you want. Give a misheard form only for a specific correction. A spelling alone replaces nothing, and several corrections can point to the same word. Each correction keeps its own spelling and can be deleted by itself.

| Where a word is added | Where it goes |
| --- | --- |
| Mac or the owner's iPhone, with sync set up | That person's library, and on to their other devices once each has synced |
| Keyboard with Full Access | The app's library, which then syncs if this person set that up |
| Keyboard without Full Access | A local list. The next session with Full Access and without Private typing moves it into the library |
| Private typing | Pauses the personal list and that move. Dictated audio goes to the same service as always |
| Paired family iPhone | Its own library on that phone. Pairing for dictation gives no access to the owner's library, and the family library is not synced |

There are no separate words for each style. Swipe calibration, corrections and recent emoji are not part of the library. **Never use an owner's setup code on another person's phone.**

## When a saved word is offered

After a single letter, the keyboard offers a few ordinary words that fit the sentence. It does not look at saved words or the system's spelling list yet.

| Typed | Offered |
| --- | --- |
| a | and, are |
| A | And, Are |
| I a | am first |
| thank y | you first |
| al or ald, with the made-up name Alderwick saved | Not Alderwick yet |
| alde | Alderwick, with its saved capitals |

A saved word of two to four letters needs two typed letters, one of five to seven needs three, and a longer one needs four. A word that is already complete is not offered again. The keyboard uses up to 256 saved spellings for suggestions and swipes. The app searches all of them. A learned swipe correction never replaces a single letter everywhere.

## Checks

`LibrarySyncTests` in the shared package cover merging the same word from two devices, keeping two people's libraries apart, and deletions that an older copy must not bring back. To see the suggestions themselves, use a fresh field in the simulator and a made-up name. Whether two real devices share a word shows only after both have synced.
