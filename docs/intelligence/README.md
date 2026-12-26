# Project intelligence

Written by `python3 scripts/project_intelligence.py render`. Change [register.jsonl](register.jsonl), not this page.

[Record](RECORD.md) · [Governance](GOVERNANCE.md) · [Findings](FINDINGS.md) · [Project map](world-model.md) · [Directive](DIRECTIVE.md) · [Research](research/)

## Waiting for Anthony

|  | Choice | Cost | Recommended |
| --- | --- | --- | --- |
| G-19 | Replace the sync file and its key now, and then once a month? | No money. The old versions cannot be brought back | Yes, with the fix for D-8, so versions also grow more slowly |
| G-31 | Pay for the Apple Developer Program? | 99 USD a year | Yes, if a second renewal failure happens or the December 27 run fails. Otherwise decide by January 15 |
| G-4 | Delete these six local commits for good? | No money. The unreachable commits, 36 on December 23, cannot be brought back afterwards | Yes, together with G-3 |
| G-6 | Add a rule to main and turn on Dependabot and extra secret alerts? | No money while the repository is public | Yes, as part of G-3. Do not require the Mac check, because documents skip it on purpose |
| G-16 | Keep the Codex review bot, add credits, or switch it off? | Credits cost extra (price not checked). The replacement review uses the Claude plan | Keep it on without buying credits, and use a Claude review when it is out |
| G-20 | Keep these backups for 14 days, or accept about 8 weeks and say so in the manual? | No money. A shorter limit means fewer versions to go back to | 14 daily copies and no weekly ones |
| G-22 | Should deleting a note, snippet or word erase its text everywhere? | No money. A deleted note could no longer be recovered | Yes |
| G-24 | Is zero data retention on in the Groq console? | 0 USD | Turn it on |
| G-25 | Delete the August recordings, or keep 8 of them for the on-device speech test? | No money. Deleted recordings cannot be brought back | Keep 8 until the P-3 test, then delete all |
| G-35 | Is a Wispr Flow subscription still being paid? | Its fee, if any (not known) | Cancel it if there is one |
| G-14 | Does the family phone still use home mode, or can the relay be switched off? | No money. It can be switched on again | Switch it off |
| G-30 | Which copy of the directive stays? | No money | The projects-index copy, with a short link here |

## On the record page

[RECORD.md](RECORD.md) holds what is not listed here:

- Made, not yet verified: 55, each still waiting for someone to see the real result
- Lessons: 21
- Opportunities: 23
- Verified or closed: 2

## Systems, privacy, cost and jobs

49 findings, 38 not yet verified or closed. [All findings](FINDINGS.md)

## Work

|  | Work | State | Done when | Next |
| --- | --- | --- | --- | --- |
| W-1 | Split keyboard for the open iPhone Duo (iPhone 3.4) | In progress | Merged, installed on the iPhone and tried with two thumbs | Anthony types a paragraph with two thumbs on the open Duo |
| W-9 | Pull requests test the real iPhone screens | In progress | The simulator check runs on changes to ios or shared, and a suite with too few tests fails | Done on December 24, 2026 in pull request 75: the simulator check runs on changes to ios or shared, and to the check's own files. Still open: a suite with too few tests must fail |
| W-11 | Cleanup styles that rewrite for a purpose | In progress | One list of styles on the keyboard, the Mac and iPhone notes, with one small check of every rewrite, and a measured pass rate for every style | Mac 2.15 build 30 is installed with Professional, Email and AI prompt switched on (docs/HANDOFF.md). Next, change the instructions: a request about the text is followed, a request to somebody is only written down, facts around a request stay, and Precise, Friendly and Short do more. New words for the three released styles go out only after they were measured again, on new dictations from an independent writer. The dictations of the fifth and sixth measurements are known now and cannot release a style. When one of the other four passes, ask Anthony again. If the changed meanings stay over the limit, the second reader comes back (P-7) and no word rules are added. The iPhone comes later, once its screens have been seen |
| W-18 | Show the transcript while a meeting is being recorded | In progress | During a real meeting the words appear on the Mac and on the iPhone while people speak, the saved recording is still what the final transcript is made from, and a lost connection costs no speech | The iPhone part is merged behind its own switch, which starts off (pull request 116), and is on the phone since 3.15. It was never tried with real sound: the tries are in the iPhone list of docs/CHECKLISTS.md. The Mac part is not built. Anthony decides whether the sound of a meeting may go to Deepgram while it is recorded, for about 0.29 USD more per hour (calculated from the list price) |
| W-21 | Keyboard feedback and interaction sounds as switches in the iPhone app | In progress | On Anthony's iPhone the switch in the app and the one in the keyboard always agree, each key gives a tap, and a sound is heard at the start and at the end of a dictation | After the next install Anthony switches both on, types a sentence and dictates one with the ring switch on. Whether iOS plays the sound from a keyboard is not known yet |
| W-4 | Measurement ledger | Planned | Insights can say how often text landed and which provider was slow, each with a count | W-7 is released, so this can start |
| W-8 | Analyst and strategist inside the app | Planned | Every suggestion shows its count and can be undone | Wait for W-4 |
| W-12 | Measure one added safety instruction in Automatic | Planned | Automatic does at least as well with the instruction as without it on the same made-up dictations | Compare both on the same made-up dictations after W-11 is measured. scripts/check-styles.sh now asks only Claude, and Automatic is written by Groq first, so this needs a run of its own |

```mermaid
flowchart LR
  W1["W-1 Split keyboard for the open iPhone Duo (iPhone 3.4)"]
  W9["W-9 Pull requests test the real iPhone screens"]
  W11["W-11 Cleanup styles that rewrite for a purpose"]
  W18["W-18 Show the transcript while a meeting is being recorded"]
  W21["W-21 Keyboard feedback and interaction sounds as switches in the iPhone app"]
  W4["W-4 Measurement ledger"]
  W8["W-8 Analyst and strategist inside the app"]
  W12["W-12 Measure one added safety instruction in Automatic"]
  W4 --> W8
  W11 --> W12
```

## Objectives

|  | Objective | Measured by |
| --- | --- | --- |
| O-1 | No speech is ever lost | Recordings that ended with neither text nor a Retry |
| O-2 | Text lands where it was meant to, right the first time | Share of dictations left unedited, undone or sent to the clipboard |
| O-3 | The wait after speaking feels instant | Typical and slowest-tenth time from end of speech to text, by provider |
| O-4 | One clear app on Mac, iPhone and the open Duo | Steps to capture, find and fix something on each device |
| O-5 | The app improves from its own evidence | Changes made with a stated expectation and a checked result (on December 23, 2026: 2 of 2 active initiatives state one, 0 are checked) |

## Measurements

|  | What | Value | Source |
| --- | --- | --- | --- |
| M-1 | Dictations delivered or saved | 171 of 183 | History counts, November 30 to December 23, 2026. Counts what the app sent, not what landed. History keeps the newest 200, a number it has reached, so this total stops growing |
| M-2 | Average transcription time, Deepgram live | 0.16 s (112) | History, asr_ms |
| M-3 | Average transcription time, OpenAI with second pass | 2.47 s (13) | History, asr_ms |
| M-4 | Average cleanup time, main model and first backup | 0.39 s (70) and 0.72 s (29) | History, polish_ms |
| M-5 | Mac check, December 9 to 23 | 175 runs: 109 passed, 21 failed, 45 cancelled. 1,793 Mac minutes, 562 of them in failed or cancelled jobs | GitHub run and job times, read December 23, 2026. Before the cuts in G-17 |
| M-6 | Speech and cleanup services, cost a month | About 0.69 USD (estimated) | 200 dictations in 23 days at the prices of December 23, 2026. Cost is not a reason to change a provider at this volume, so choose on speed and correctness. Wrong if a month's invoices pass 2 USD |
| M-7 | Words on the status page that every session reads first | 2,812 on December 24, 2026, down from 7,056 the same day | Counted with wc -w on docs/intelligence/README.md before and after the render script moved work that is made but not verified, lessons, ideas and finished work to RECORD.md. RECORD.md has 4,432 words, so both pages together have 7,244, and a session that plans or reviews is asked to read both. Every line of the old page is on one of the two pages. Whether sessions now start faster was not measured |

## Open defects

|  | Defect | State | Checked | Fixed by | Next |
| --- | --- | --- | --- | --- | --- |
| D-20 | Folding the Duo ends a running microphone check | Identified | verified |  | Move the running check out of its page if anyone meets this. A fold also changes the distance to the microphone, so a check that went on would mix two readings |
| D-21 | An interrupted Mac install can leave no app in place | Identified | reported |  | Put the old app back when the script is stopped, choose the identity by team, and refuse while a recording runs |
| D-22 | Every press of the Mac key connects to the speech service | Identified | reported |  | Count presses that end without speech (W-4). If they are common, connect only after the key was held for a moment |
| D-23 | A Quick Note from Control Center waits for the start of the app | Identified | reported |  | Measure the time from the tap to the first sound on the iPhone |
| D-24 | The keyboard holds a recording in memory three times while sending it | Identified | reported |  | Send the recording from a file, and compare the peak memory before and after |
| D-25 | The keyboard opens its database on the main thread | Identified | reported |  | Measure how long the keyboard takes to appear while the app syncs |
| D-26 | Each paste on the Mac copies the whole clipboard first | Identified | reported |  | Measure a paste with a large picture on the clipboard, then set a limit if it is felt |
| D-27 | Silent meeting parts are sent to the speech service | Identified | reported |  | Skip parts without sound as dictation does, and show a notice when the microphone is lost. Do it with P-2 |
| D-28 | Choosing words to send along compares the whole word library with the whole text | Identified | reported |  | Measure it with 1,000 words and a ten minute dictation |
| D-29 | The app and the keyboard can both change the database after an update | Identified | reported |  | Make adding a column safe to do twice, before the next version that needs a new one |
| D-31 | The family service counts every compressed recording as ten minutes | Identified | reported |  | Count the real length from the answer, with a test |
| D-39 | The installed Mac app does not say which commit it was built from | Identified | confirmed |  | Let the Mac build write its commit and whether there were uncommitted changes into the app, and let the handoff page read it from there. No code yet |
| D-51 | A repaired cleanup can still drop two small words or tear off a half sentence | Planned | confirmed |  | Skip words only when the cleaned text had none of them there, and drop the limit of three words at a torn edge |
| D-54 | A "not", a day or a name that moves to another person gets through | Identified | verified |  | Not counted yet: the comparison (E-1) ended before anybody read its 51 real answers. Count there how often a service moves a "not" from one person to another at all. That number decides whether a rule is needed |
| D-55 | A second "no" right behind the first, and one of two equal numbers, can be lost | In progress | verified |  | Released with Mac 2.20 and iPhone 3.15: 24 of 252 made-up cleanups had two units, and none of those has now. A change on the branch claude/spoken-number-with-its-unit, not in any app because no independent reader has finished with it, puts the number back with the words that cleanup left out behind it. In 18,695 made-up cleanups 2,163 repairs differ from release 2.20, and all but one are the same text with more of the spoken words; 107 are no longer refused and 3 more are. They are hard cases, so the counts do not say how often this happens. Two wider versions were dropped, because independent readers found that they lost or mixed up words in front of a number. Lists with several amounts are refused as often as in 2.20. Before a rule for the rest, count in the real answers of the comparison from December 25, 2026 how often a service does any of this |
| D-59 | At the monthly limit a family phone can name the wrong reason | Identified | reported |  | Keep the answer about the limit when a later try fails too, with a test |
| D-60 | Offline English hides that a family phone's access has ended | Identified | reported |  | Keep delivering the text and say in the app that a new code is needed, with a test |
| D-61 | A failure on a family phone marks the whole renewal as failed | Identified | reported |  | Report the owner's phone and the family phones apart in the job's result, with a test |

## Risks and assumptions

|  | What | State | Look again |
| --- | --- | --- | --- |
| R-1 | The free signing profile lasts 7 days | watching | 2026-12-28 |
| R-2 | OpenAI retires gpt-4o-transcribe on February 26, 2027 | watching | 2027-01-15 |
| R-3 | An interface that rearranges itself becomes hard to use | watching | 2027-03-01 |
| A-3 | Rare failures matter more than average speed | working | 2027-01-31 |
| A-4 | A Split keyboard is faster than Full for two thumbs | untested | 2027-01-10 |

## Open questions

- **Q-1** What share of dictations does Anthony edit straight after they land?. The best single sign of quality. Nothing records it.
- **Q-2** Does folding the phone while dictating keep the recording?. The simulator has no real microphone path for this.
- **Q-3** How often does the iPhone keyboard type the wrong word?. It was never measured with a person typing. With a simulated finger the keyboard of December 25, 2026 made 40% of the mistyped words right and Apple's 87% (bench/typing-benchmark.md). That compares engines, it does not say how good typing feels on a phone.

## Decisions

- **C-1** Measurements never contain dictated text. Counts and sizes answer every question that leads to a change, and the 30-day promise for text stays true.
- **C-2** Learning suggests. It does not act alone on cost, privacy or layout. A wrong automatic step loses trust faster than a good one earns it.
- **C-3** The open Duo keyboard copies Apple's measured sizes. Anthony asked for it, and hands already know those positions.
- **C-4** Five places on both devices: Home, Records, Library, Insights, Settings. Anthony approved the before and after pictures on December 23, 2026.
- **C-5** On the Mac, text pastes into the app in front for 5 seconds after speaking. Anthony was asked whether it should still paste after switching apps, and said yes. After 5 seconds in a different app it goes to the clipboard.
- **C-6** The repository stays public. Anthony's words on December 23, 2026: "keep public." It was public from about December 16, private from 3:21 PM to about 3:45 PM on December 23, and public by this decision since. Public repositories pay nothing for GitHub's standard runners, so no Actions budget is needed.
- **C-7** When storage is full, a recording is kept even if it cannot be listed. Keeping speech matters more than showing it at once. The app says so, and the next launch lists it. Chosen while building W-7, not put to Anthony.
- **C-8** The check of rewriting styles is loose and small. Anthony’s words on December 24, 2026: “The check needs to be dramatically loosened.” In the fifth measurement the strict one refused 166 of 308 rewrites, and 128 of the 267 good ones. Its rules about “not”, scope, strength, conditions and promises refused 45, of which none had changed the meaning. Its rule about requests refused 54, of which 5 had. One small check of numbers, days, links, names, length and subject takes the place of all of them and of the repair of single sentences. A looser check lets more mistakes through: 12 of the 15 changed meanings of that measurement pass it, where none passed whole before. So the instruction to Claude has to prevent them, and the release rule now has a limit for them instead of zero (W-11). The spoken words stay in Records as before.
- **C-9** Professional, Email and AI prompt rewrite on the Mac, and a request about the text may be followed. Anthony answered “Yes, all approved” on December 24, 2026, to this question: “Should the styles follow instructions about the text itself, such as ‘make that shorter’, and may I then switch on Professional, Email and AI prompt on your Mac?” The result of the sixth measurement was known then, so the rule was changed after the run and not before it. By the rule as it was fixed, none of the three passed (W-11). It covers neither the iPhone nor another style. A request to somebody, such as “tell him” or “write her a letter”, is still only written down.
- **C-13** Cancel in the iPhone keyboard keeps a recording of 3 seconds or more. Anthony said yes on December 24, 2026. It stays 14 days with Retry, as on the Mac and in Quick Notes (D-17), and nothing sends it unasked. A shorter one is deleted.
- **C-12** The loose check also holds for Automatic. On December 24, 2026 Anthony asked to find the other checks that throw away good cleanups, and the outdated instructions. Their words from the same day, "The check needs to be dramatically loosened" (C-8), were about the rewriting styles. The coordinating session applies them to Automatic too, with the same cleanup on the Mac and the iPhone. Still protected: a changed number, amount, day, name or link, a lost "not", an answer in place of the words, and a text that is cut off.
- **C-14** The old cleanup strengths and the import from the first database version stay until old copies have a limit. Audit findings CODE-5 and CODE-9 called both leftover. The coordinating session decided on December 24, 2026 to keep them: 0 style ids starting with "kept-" were counted among 19 styles in the Mac's database and in both copies made before that day's installs, but the iPhone was not counted, the oldest copy in Drive was from October 2 when last read on December 23, which is before the second database version of November 30, and Anthony has not yet set a limit for old copies (G-20). The "structure prompt:" path (CODE-8) also stays until AI prompt is released on the iPhone.
