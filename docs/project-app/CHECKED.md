# What was checked, and how

First version, December 23, 2026. Made is not the same as checked: this page lists only what was really seen, and what was not.

## Checked

| What | How | Result |
| --- | --- | --- |
| The rules and the saves | 47 tests in Node, 21 in Python, on made-up data. The save tests run the real `store.js` with two windows on one stand-in database | Pass |
| Each rule, broken on purpose | `tests/break-rules.mjs` breaks one line at a time and runs the tests | BREAKS |
| Every control on every screen | `tests/dev/press-all.js` in a real browser with the real record. It reports an error, a control that does nothing, a stray "null", sideways scrolling, and targets too small to touch. A button repeated on every row was pressed on three rows | See below |
| Failed saves | The stand-in database refused saves. The answer went back to waiting, a strip stayed until Try again worked, and a form kept its text | Pass |
| Coming back after an update | Reload while typing an answer: same screen, same open item, same words | Pass, with a stand-in for Claude's hand-over |
| No, slow and empty database | Each screen says which part did not load, is slow, or was never written. Nothing shows as zero | Pass |
| Keyboard | J, K, Enter, Esc, G and a letter, Command K. Focus comes back to the same row after closing and after a redraw | Pass |
| Contrast | Computed for text, field edges and the failure strip, light and dark | Text 4.5 or more, edges 3.1 or more |
| One real change through the loop | B1, plain words in the microphone check, pull request 37. Built and tested on GitHub, then D18 asks Anthony | Stopped before release, as it should |
| Reading by someone else | An independent agent read all of it and found 10 high, 17 medium and 10 low problems. The high and medium ones were fixed, each with a test where a test can hold it | Fixed, not read a second time |

Presses on the reviewed code:

| Width | Look | Screens | Side panels | Problems |
| --- | --- | --- | --- | --- |
| 1440 | Light | 528 | 110 | 0 |
| 900, with made-up reminders, drafts, a saved version, a hold and answers | Light | 599 | 118 | 1 flagged: "Not now" on a suggestion. It worked on all three when pressed again, so this was the check being too quick on a busy Mac |
| 390 | Dark | 437 | 110 | 0 |

Dark at 1440 and 900 and light at 390 were pressed on the code before the review, and looked at after it.

## Not checked

- **The installed Mac app**: its menu bar item, notifications, shortcut, icon and permissions. Installing it is Anthony's step (R3). The code follows Claude's published description of them.
- **Answering, reminders and notes on the live page.** The live page was opened inside Claude: the real figures, the pictures and one real save (a count of use) worked. Nothing that belongs to Anthony was pressed there.
- **Ask Claude and the Studio assistant** with the real Claude. The test harness only stands in for it.
- **Two real devices** at once. The tests use two windows on a stand-in database.
- **The scheduled runs.** None has run. Their steps were done once by hand on December 23, with the same commands.
- **A screen reader**, and an iPhone. Phone width was checked in a desktop browser.
- **The brief asked for the most capable model for the review.** Its allowance was used up until December 29, so the review ran on Claude Opus 5.6.

## Thinner than the brief asked

- Studio shows pictures, never a running app. There are none for tablet, TV or the family phone, and none of the Mac in dark.
- The inspector offers controls only for values it finds in the source. Everything else, such as behaviour, navigation and a new feature, is said in words.
- Two objectives, O-2 and O-4, have nothing that measures them yet.
- Pictures are added by a session on the Mac. New views and values appear by themselves at each refresh, pictures do not.
- A cloud run cannot see the Mac, so the signing dates and installed versions are as last read by a Mac session, and say when (S3).
