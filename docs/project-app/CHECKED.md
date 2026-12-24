# What was checked, and how

First version, December 23, 2026. Made is not the same as checked: this page lists only what was really seen, and what was not.

## Checked

| What | How | Result |
| --- | --- | --- |
| The rules and the saves | 55 tests in Node, 46 in Python, on made-up data. The save tests run the real `store.js` with two windows on one stand-in database | Pass |
| Each rule, broken on purpose | `tests/break-rules.mjs` breaks one line at a time and runs the tests. It first showed three rules with no test behind them, and those tests were added | All 85 caught |
| Every control on every screen | `tests/dev/press-all.js` in a real browser with the real record. It reports an error, a control that does nothing, a stray "null", sideways scrolling, and targets too small to touch. A button repeated on every row was pressed on three rows | See below |
| Failed saves | The stand-in database refused saves. The answer went back to waiting, a strip stayed until Try again worked, and a form kept its text | Pass |
| Coming back after an update | Reload while typing an answer: same screen, same open item, same words | Pass, with a stand-in for Claude's hand-over |
| No, slow and empty database | Each screen says which part did not load, is slow, or was never written. Nothing shows as zero | Pass |
| Keyboard | J, K, Enter, Esc, G and a letter, Command K. Focus comes back to the same row after closing and after a redraw | Pass |
| Contrast | Computed for text, field edges and the failure strip, light and dark | Text 4.5 or more, edges 3.1 or more |
| One real change through the loop | B1, plain words in the microphone check, pull request 37. Built and tested on GitHub, then D18 asks Anthony | Stopped before release, as it should |
| Ready for a new repository | The steps in RUNS.md, on made-up data: the older pull requests stay, a new number 1 is a new line, links and commit numbers are shown before they are written. The commit step also ran on a real `commit-map` from a made-up repository | Pass. Not run on the real data, which waits for the day |
| Reading by someone else | An independent agent read all of it and found 10 high, 17 medium and 10 low problems. The high and medium ones were fixed, each with a test where a test can hold it | Fixed, not read a second time |
| The change for a new repository, read by someone else | An independent agent read pull request 55 and walked through the day in RUNS.md. It found nothing high, 5 medium and 7 low problems | The medium ones and most of the low ones were fixed, each with a test where a test can hold it. Not read a second time |

Presses after the review's fixes. "Own things" means made-up reminders, drafts, a saved version, a hold and answers, in the test page only.

| Width | Look | Screens | Side panels | Problems |
| --- | --- | --- | --- | --- |
| 1440 | Light | 528 | 110 | 0 |
| 1440, own things | Dark | 552 | 118 | 0 |
| 900, own things | Light | 549 | 118 | 1, see below |
| 900, own things | Dark | 545 | 118 | 0 |
| 390 | Dark | 437 | 110 | 0 |
| 390, own things | Light | 457 | 118 | 0 |

The one problem was "Not now" on a suggestion, seen while the Mac was very busy. It worked on all three suggestions when pressed again. Looking into it showed that answers could take about 0.3 seconds to show, because each new change put the redraw off. That is fixed. In three timed presses afterwards, two showed in about 0.05 seconds and one still took 0.3. The check itself now waits up to 3 seconds for an effect, and was shown to catch a dead button planted on purpose.

After those presses, one more change: a finding and the item that asks about it became one row on Watch, and linked numbers got their kind ("Decision D8", "Defect D-8"). Today, Waiting, The work and Watch were pressed again at 1440 in dark and 390 in light (289 presses each), and the side panels at 390 (103), with 0 problems.

## Not checked

- **The installed Mac app**: its menu bar item, notifications, shortcut, icon and permissions. Installing it is Anthony's step (R3). The code follows Claude's published description of them.
- **Answering, reminders and notes on the live page.** The live page was opened inside Claude: the real figures, the pictures and one real save (a count of use) worked. Nothing that belongs to Anthony was pressed there.
- **Ask Claude and the Studio assistant** with the real Claude. The test harness only stands in for it.
- **Two real devices** at once. The tests use two windows on a stand-in database.
- **The scheduled runs.** None has run. Their steps were done once by hand on December 23, with the same commands.
- **A screen reader**, and an iPhone. Phone width was checked in a desktop browser.
- **The brief asked for the most capable model for the review.** Its allowance was used up until December 29, so the review ran on Claude Opus 5.6.

## Thinner than the brief asked

- Studio shows pictures, never a running app. There are none for tablet, TV or the family phone. The new layout is shown for the Mac in light and dark and for the open Duo in light only, each compared with the version installed on its own device. An older one says Earlier, and one of a screen that was replaced is kept apart under Old screens.
- The inspector offers controls only for values it finds in the source. Everything else, such as behaviour, navigation and a new feature, is said in words.
- Two objectives, O-2 and O-4, have nothing that measures them yet.
- Pictures are added by a session on the Mac. New views and values appear by themselves at each refresh, pictures do not.
- A cloud run cannot see the Mac, so the signing dates and installed versions are as last read by a Mac session, and say when (S3).
