# Project intelligence

Written by `python3 scripts/project_intelligence.py render`. Change [register.jsonl](register.jsonl), not this page.

[Governance](GOVERNANCE.md) · [Findings](FINDINGS.md) · [Project map](world-model.md) · [Directive](DIRECTIVE.md) · [Research](research/)

## Waiting for Anthony

|  | Choice | Cost | Recommended |
| --- | --- | --- | --- |
| G-19 | Replace the sync file and its key now, and then once a month? | No money. The old versions cannot be brought back | Yes, with the fix for D-8, so versions also grow more slowly |
| G-31 | Pay for the Apple Developer Program? | 99 USD a year | Yes, if a second renewal failure happens or the December 27 run fails. Otherwise decide by January 15 |
| G-4 | Delete these six local commits for good? | No money. The unreachable commits, 36 on December 23, cannot be brought back afterwards | Yes, together with G-3 |
| G-6 | Add a rule to main and turn on Dependabot and extra secret alerts? | No money while the repository is public | Yes, as part of G-3. Do not require the Mac check, because documents skip it on purpose |
| G-15 | Keep Copilot Agent Merge or switch it off? | 0 USD so far. Each push it makes starts a new check | Switch it off. Sessions already merge main |
| G-16 | Keep the Codex review bot, add credits, or switch it off? | Credits cost extra (price not checked). The replacement review uses the Claude plan | Keep it on without buying credits, and use a Claude review when it is out |
| G-20 | Keep these backups for 14 days, or accept about 8 weeks and say so in the manual? | No money. A shorter limit means fewer versions to go back to | 14 daily copies and no weekly ones |
| G-22 | Should deleting a note, snippet or word erase its text everywhere? | No money. A deleted note could no longer be recovered | Yes |
| G-24 | Is zero data retention on in the Groq console? | 0 USD | Turn it on |
| G-25 | Delete the August recordings, or keep 8 of them for the on-device speech test? | No money. Deleted recordings cannot be brought back | Keep 8 until the P-3 test, then delete all |
| G-32 | Remove OpenAI live transcription instead of moving it to the new model? | 0 USD. Moving it would cost about 2.8 times more a minute | Remove it |
| G-35 | Is a Wispr Flow subscription still being paid? | Its fee, if any (not known) | Cancel it if there is one |
| G-14 | Does the family phone still use home mode, or can the relay be switched off? | No money. It can be switched on again | Switch it off |
| G-30 | Which copy of the directive stays? | No money | The projects-index copy, with a short link here |

## Systems, privacy, cost and jobs

46 findings, 37 not yet verified or closed. [All findings](FINDINGS.md)

## Work

|  | Work | State | Done when | Next |
| --- | --- | --- | --- | --- |
| W-1 | Split keyboard for the open iPhone Duo (iPhone 3.4) | In progress | Merged, installed on the iPhone and tried with two thumbs | Anthony types a paragraph with two thumbs on the open Duo |
| W-11 | Cleanup styles that rewrite for a purpose | In progress | One list of styles on the keyboard, the Mac and iPhone notes, with one small check of every rewrite, and a measured pass rate for every style | No new full measurement yet: on requests about the text Claude Haiku 5.5 is still over the limit, and four ways of putting it brought nothing (C-10). First Anthony decides whether a stronger model may write the styles. If yes, a trial of Claude Sonnet 5.6 in all seven styles on known dictations, then a full measurement with new ones from an independent writer. If no, decide whether a dropped request about the text counts as a changed meaning, or leave the styles as they are in the released app. Mac 2.16 has new instructions for all seven styles, also for the three that are switched on, so it does not go out before it passes. Independent readers that do not see the verdict judge every rewrite. A released style that breaks the rule keeps its 2.14 wording. When one of the other four passes, ask Anthony. The dictations of the fifth, sixth and seventh measurements are known and cannot release a style. No word rules are added to the check. The iPhone comes later, once its screens have been seen |
| W-4 | Measurement ledger | Planned | Insights can say how often text landed, which provider was slow, and whether the second OpenAI pass helped, each with a count | W-7 is released, so this can start |
| W-5 | Faster and steadier providers | Planned | A stalled first provider still gives text inside the time limit, and ten dictations cause at most one sync | Start after the ledger can show how often a provider stalls |
| W-8 | Analyst and strategist inside the app | Planned | Every suggestion shows its count and can be undone | Wait for W-4 |
| W-9 | Pull requests test the real iPhone screens | Planned | The simulator check runs on changes to ios or shared, and a suite with too few tests fails | Weigh the longer check against the coverage. Mac minutes are free while the repository is public (C-6) |
| W-12 | Measure one added safety instruction in Automatic | Planned | Automatic does at least as well with the instruction as without it on the same made-up dictations | Compare both on the same made-up dictations after W-11 is measured. scripts/check-styles.sh now asks only Claude, and Automatic is written by Groq first, so this needs a run of its own |

```mermaid
flowchart LR
  W1["W-1 Split keyboard for the open iPhone Duo (iPhone 3.4)"]
  W11["W-11 Cleanup styles that rewrite for a purpose"]
  W4["W-4 Measurement ledger"]
  W5["W-5 Faster and steadier providers"]
  W8["W-8 Analyst and strategist inside the app"]
  W9["W-9 Pull requests test the real iPhone screens"]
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

## Open defects

|  | Defect | State | Checked | Fixed by | Next |
| --- | --- | --- | --- | --- | --- |
| D-7 | A provider that stalls is never skipped | Identified | reported | W-5 | Fix in W-5 |
| D-8 | Every dictation uploads the whole encrypted vault | Identified | reported | W-5 | Fix in W-5 |
| D-10 | Backtrack leaves the cleaned text and adds the raw text | Identified | reported |  | Reproduce it in the Mac app and write a failing test |
| D-14 | The correction watcher ignores the Context Awareness setting | Identified | reported |  | Check the setting before starting the watcher, with a test |
| D-16 | The pull request check never runs most iPhone code | Identified | reported | W-9 | Decide with W-9 |
| D-20 | Folding the Duo ends a running microphone check | Identified | verified |  | Move the running check out of its page if anyone meets this. A fold also changes the distance to the microphone, so a check that went on would mix two readings |

## Risks and assumptions

|  | What | State | Look again |
| --- | --- | --- | --- |
| R-1 | The free signing profile lasts 7 days | watching | 2026-12-28 |
| R-2 | OpenAI retires gpt-4o-transcribe on February 26, 2027 | watching | 2027-01-15 |
| R-3 | An interface that rearranges itself becomes hard to use | watching | 2027-03-01 |
| A-1 | The second OpenAI pass is worth its wait | untested | 2027-01-31 |
| A-2 | Delivered in History means the text landed | disproved | 2027-01-31 |
| A-3 | Rare failures matter more than average speed | working | 2027-01-31 |
| A-4 | A Split keyboard is faster than Full for two thumbs | untested | 2027-01-10 |

## Opportunities

- **P-1** Fill the lower half when the Duo is half open. In the simulator Apple's rows grow to about 81 points apart at half open. Ours stay at 60 and sit about 34 points higher.
- **P-2** Upload meetings in longer parts, three at a time. An hour is cut into about 180 parts that are sent one by one after saving.
- **P-3** Speech recognition on the device when offline. Every route needs the network today. Apple's SpeechAnalyzer runs on iOS 26 and macOS 26 outside the app's memory. Its DictationTranscriber accepts custom words. Whether a keyboard may use it is unknown and needs one real-phone test.
- **P-4** One on-device file transcriber for Personal Flow and Personal Plaud. Both turn long recordings into text, one through cloud services and one with a model on the Mac. It depends on the accuracy test in P-3 and on Personal Plaud's own rules.
- **P-5** Remove the unused dictation totals. Done. Pull request 48 removed FlowDatabase.computeStats and DictationStats, and the tests now check the same numbers through insights(days:). Merged on December 24, 2026, not released yet.
- **P-6** Let Claude keep the fixed part of a rewriting request. The rules, style and examples of a rewrite grew from about 4,000 to about 6,200 characters and are sent again each time. Claude can keep a fixed beginning of 512 tokens or more and charges a tenth for it, but the app name and nearby text stand before the examples today. In the fifth measurement of W-11 the typical wait was 1,181 to 1,274 ms, against 718 to 768 ms before. Those dictations were longer too, so how much of it the longer request adds is not known. The cost count in StyleCheck.Limit has to learn about kept tokens too.
- **P-7** Let Claude read a rewrite once more and say only whether the meaning changed. Parked on December 24, 2026, when the check was loosened instead (C-8). It is built and was reviewed once, outside main, and never measured with a paid run. A free trial gave many texts to a reader at once, so it measured neither the wait nor the cost: a Claude Sonnet model, version not recorded, flagged 15 of 15 changed meanings, 35 of 36 planted mistakes, 12 of 26 arguable ones and 2 of 267 good ones, and Haiku 6 of the 15. It comes back if a measurement of W-11 finds too many changed meanings. The seventh did, but 15 of its 23 are about requests that the instruction itself got wrong, so that was changed first. It helped only partly (W-11). The second opinion of the first measurement noticed none of 4 and was dropped.

## Open questions

- **Q-1** What share of dictations does Anthony edit straight after they land?. The best single sign of quality. Nothing records it.
- **Q-2** Does folding the phone while dictating keep the recording?. The simulator has no real microphone path for this.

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
- **C-10** Up to 30 USD for getting the cleanup styles right. Anthony answered “Yes to everything. spend as much as you need. up to $30” on December 24, 2026, to a request for up to 0.50 USD for small trials and one more full test. The main thread keeps the total and gave the styles thread at most 5 USD, with the stop at 0.40 USD a run unchanged. It allows trials with another Claude model. It does not allow another model in the app, because that changes what every dictation costs and how long it takes.

## Lessons

- **L-1** Look at the real keyboard, not only a drawing of it. Check a keyboard change in a running app on each Duo screen before release.
- **L-2** Measure Apple's keys from a running screen. Measure pixels from a simulator screenshot and write the numbers in the design note.
- **L-3** Merge before installing on the iPhone. Merge, update the main checkout, then install.
- **L-4** Tests with deadlines must not share the processor with heavy work. verify.sh compiles every package first, and pf_swift runs tests one at a time. Reproduce with LIBDISPATCH_COOPERATIVE_POOL_STRICT=1 and side by side tests.
- **L-5** The open Duo turns the app sideways without a landscape setting. Leave Info.plist alone for the two-pane layout, so closed and ordinary iPhones keep their rotation.
- **L-6** Take a register number at the last moment. Fetch main and take the next free number at the last commit before review. If two still clash, the coordinator renumbers the later one at the merge.
- **L-8** Keep one navigation stack while the Duo unfolds. Keep one stack for each tab, and fold and unfold a running app before calling a Duo layout done.
- **L-9** Put a list row's menu on its button. Attach the menu to the button itself, and try the long press in a running app.
- **L-10** A passing test run is not a review. For a change that touches saved data, have readers who did not write it look for defects, have others try to disprove each finding, and repeat after the fixes.
- **L-7** A rewrite needs a guard for each amount of freedom. Since December 24, 2026 the check no longer tries to read what a clause says (C-8). Give a new style a stated freedom, add wrong and faithful rewrites to Tests/StyleRewrites, and score the guard on sentences its author has not seen. When reviewers still beat it after two rounds (13 of 120 wrong ones passed, 52 of 120 good ones were refused), stop adding word rules, ship it switched off and measure what the real service writes.
- **L-11** A check looks better on the sentences it was fixed for. Before believing a better number, try the change on examples nobody looked at, and report both. Once they are used for a fix, they count as seen too.
- **L-12** A checker that passes on invented mistakes is not proven. Measure a checker on what the real service writes before trusting it, and count the real mistakes it missed.
- **L-13** Deleting a branch can close someone else's pull request. Before deleting a branch, check that no open pull request uses it as its source or its base.
- **L-14** A database copy that looks empty may still hold its text. Before calling a copied database empty, also open it without its side files. To remove a private file, erase it, because the Trash keeps it.
- **L-15** A test can use up a service Anthony depends on. Give a test that calls a live service a limit of its own, well below the daily allowance, and stop at it.
- **L-16** Measure the model that will do the work, and let no other take its place. Release something on the numbers of one model only for that model. When it cannot answer, do the safe thing and say so.
- **L-17** Judge a style on what it does as well as on what it breaks. Put usefulness in the release rule, with a number that is decided before the run: how often the result is nearly the same as what is there without the feature.
- **L-18** Test with texts as long and as messy as the real ones. Give a test the length and mess of real use, and judge the results one by one, because a count of refusals does not say whether they were right. Replacing only the doubtful part was tried and removed (L-19, C-8).
- **L-19** A repair may be no less certain than the check it follows. When it is not certain what belongs where, refuse the whole text. Check the repaired result once more as a whole, and test the text that is delivered.
- **L-20** Count what each rule catches before adding the next one. For every rule keep two numbers from real, judged results: wrong ones stopped and good ones refused. A rule that stops nothing real goes.
- **L-21** Words in an instruction can end up in the text. Write an instruction so that no word of it would be wrong in the result. Say “I” where the text says “I”, and show it with a worked example.
- **L-22** What stands after the dictation is followed best, also when it does not apply. Put the one thing that matters most after the text, only when the text calls for it, and try it on ordinary texts too and not only on those it is meant for.

## Made, not yet verified

The change is in. Nobody has yet seen the real result it was for.

- **W-2** Safe iPhone renewal. Merged in pull request 29 on December 23, 2026. 20 script tests cover it, and the 3.4 install was its first real run. Notices for real account and locked phone failures are still unseen. Next: Read the December 27 scheduled renewal in the log and receipt. It should show main's build and a later expiry (G-12).
- **W-3** Stop losing recordings and deletions. Merged in pull request 31 and installed as Mac 2.5 build 18 and iPhone 3.5 build 34 on December 23, 2026. Each fix has a test. The first Mac sync added 16 iPhone rows and lost, changed or revived none. Not yet seen on a device: a real call during a meeting, the notification, overlapping notes, and Esc in the running Mac app. Next: Try a real call during a meeting, overlapping notes and Esc on the devices.
- **W-6** Recording bar on every page, one color, plain errors. Step 1 of the approved layout. One bar shows recording, transcribing, problems and Retry on every tab and page. Checked in the simulator on iPhone 17e in light, dark and the largest text, and on the Duo closed, open both ways, and folded with a draft open. Not checked with a real microphone or on the real iPhone. Installed as Mac 2.6 build 19 and iPhone 3.6 build 35 on December 23, 2026 from commit 6b10b91. Next: Record once with the real microphone on the iPhone and look at the bar.
- **W-7** Same five places on Mac and iPhone, two panes on the open Duo. Released in Mac 2.8 build 21 and iPhone 3.8 build 37 on December 23, 2026, from c6ad21b (pull request 40). Step 1 is W-6. Step 2 is one Records place, the same five tabs on both devices, Undo after a delete, and two pages on the open Duo. Tested in the simulator. Nobody has used it for real yet. Next: Anthony looks something up in Records, tries Undo, and opens the Duo with a record open.
- **W-10** One private app where Anthony runs and shapes this project. The app is made and holds real data. Pull request 37 went through its loop: marked in the app, approved by Anthony and merged. It is not released yet. The scheduled runs are off, so figures change only when a session refreshes them. It has not been tried as an installed Mac app. Next: Anthony decides on the scheduled runs (D17) and the first release through the loop (D18).
- **D-1** A renewal can install an older or unfinished app. Older builds are refused in every mode, and scheduled runs need a clean main checkout. Next: The December 27 scheduled run must refuse nothing it should install.
- **D-2** Renewal failures name the wrong cause or say nothing. Each kind of failure has its own notice. The wording that recognises Apple's errors has not met a real one yet. Next: Compare the wording with the next real failure.
- **D-3** Esc deletes a long hands-free recording on the Mac. From 3 seconds on, Esc keeps the recording in History with Retry. CancelAndErrorTests and StabilityTests. Next: Press Esc during a long dictation in the running Mac app.
- **D-4** An iPhone meeting recording often does not resume after an interruption. Resumes after any end of an interruption and when the app becomes active, never after a chosen Pause. MeetingRecordingTests cover the rules, not a real call. Next: Take a real call during a meeting recording.
- **D-6** Deleting an older History item never reaches the other device. Every deletion marker inside 30 days syncs, and only live rows are capped at 200. DeletionSyncTests. Next: Delete an old item on one device and look on the other.
- **D-9** A Quick Note asked for while another is processing is dropped silently. iPhone records a new note while the last one is transcribed. The Mac says it is busy. RecordingTests cover the rules. Next: Start two notes in a row on the iPhone.
- **D-11** Retry is not safe across the app and the keyboard. A recording is claimed in the shared database before upload, and the second Retry gets the stored words. SharedRetryTests. Next: Press Retry in the app and the keyboard on the same recording.
- **D-12** Old audio and remote deletions are cleared only at launch. The sweep also runs daily and after a sync that brings a deletion. DailyRetentionTests and DeletionSyncTests. Next: Count recordings older than 14 days in the weekly review.
- **D-17** Cancel on an iPhone Quick Note deletes the recording. From 3 seconds on, Cancel keeps the note in History with Retry, by the same rule and code as Esc on the Mac. RecordingTests cancelKeepsLongerNotes. Next: Cancel a note longer than 3 seconds on the iPhone.
- **D-18** Opening an older database copy can replace good text with empty items. Reproduced with a test: the empty item replaced good text on both devices, and it also brought a deleted dictation back. An item found this way now carries the oldest possible time, an attempt that waits, runs or failed never replaces text or a deletion, and the iPhone sends such a recording again by itself only after the first sync that works. foundRecordingLosesToTheRealItem, attemptsNeverReplaceText and foundRecordingWaitsForSync. Accepted: a Retry tapped by hand before the first sync, and an iPhone 3.8 that fails again on something the Mac deleted. RECOVERY.md says to sync first, and the second ends with the update. Next: Rehearse one restore with a copy of the library after Mac 2.14 is installed.
- **D-19** Live words leave the screen while speaking. One shared view, LiveWords, keeps a fixed height and always ends with the newest word. LiveWordsTests and LiveCaptionPillTests, plus drawn keyboard pictures at every width. Installed in Mac 2.7 build 20 and iPhone 3.7 build 36 on December 23, 2026. Not yet seen with a real microphone. Next: Anthony dictates for 30 seconds on the Mac and on the iPhone and watches the newest words.

## Verified or closed

- **D-5** Text is pasted into whichever app is in front within 5 seconds (Closed). Not a defect. Anthony kept the current behaviour (C-5). The handoff guide now describes it correctly.
