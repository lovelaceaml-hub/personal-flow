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
| G-15 | Keep Copilot Agent Merge or switch it off? | 0 USD so far. A merge it makes can leave the last commit of a pull request with no check, as on December 24 | Switch it off. Sessions already merge main |
| G-16 | Keep the Codex review bot, add credits, or switch it off? | Credits cost extra (price not checked). The replacement review uses the Claude plan | Keep it on without buying credits, and use a Claude review when it is out |
| G-20 | Keep these backups for 14 days, or accept about 8 weeks and say so in the manual? | No money. A shorter limit means fewer versions to go back to | 14 daily copies and no weekly ones |
| G-22 | Should deleting a note, snippet or word erase its text everywhere? | No money. A deleted note could no longer be recovered | Yes |
| G-24 | Is zero data retention on in the Groq console? | 0 USD | Turn it on |
| G-25 | Delete the August recordings, or keep 8 of them for the on-device speech test? | No money. Deleted recordings cannot be brought back | Keep 8 until the P-3 test, then delete all |
| G-35 | Is a Wispr Flow subscription still being paid? | Its fee, if any (not known) | Cancel it if there is one |
| G-14 | Does the family phone still use home mode, or can the relay be switched off? | No money. It can be switched on again | Switch it off |
| G-30 | Which copy of the directive stays? | No money | The projects-index copy, with a short link here |

## Systems, privacy, cost and jobs

47 findings, 37 not yet verified or closed. [All findings](FINDINGS.md)

## Work

|  | Work | State | Done when | Next |
| --- | --- | --- | --- | --- |
| W-1 | Split keyboard for the open iPhone Duo (iPhone 3.4) | In progress | Merged, installed on the iPhone and tried with two thumbs | Anthony types a paragraph with two thumbs on the open Duo |
| W-9 | Pull requests test the real iPhone screens | In progress | The simulator check runs on changes to ios or shared, and a suite with too few tests fails | Done on December 24, 2026 in pull request 75: the simulator check runs on changes to ios or shared, and to the check's own files. Still open: a suite with too few tests must fail |
| W-11 | Cleanup styles that rewrite for a purpose | In progress | One list of styles on the keyboard, the Mac and iPhone notes, with one small check of every rewrite, and a measured pass rate for every style | Mac 2.15 build 30 is installed with Professional, Email and AI prompt switched on (docs/HANDOFF.md). Next, change the instructions: a request about the text is followed, a request to somebody is only written down, facts around a request stay, and Precise, Friendly and Short do more. New words for the three released styles go out only after they were measured again, on new dictations from an independent writer. The dictations of the fifth and sixth measurements are known now and cannot release a style. When one of the other four passes, ask Anthony again. If the changed meanings stay over the limit, the second reader comes back (P-7) and no word rules are added. The iPhone comes later, once its screens have been seen |
| W-4 | Measurement ledger | Planned | Insights can say how often text landed and which provider was slow, each with a count | W-7 is released, so this can start |
| W-8 | Analyst and strategist inside the app | Planned | Every suggestion shows its count and can be undone | Wait for W-4 |
| W-12 | Measure one added safety instruction in Automatic | Planned | Automatic does at least as well with the instruction as without it on the same made-up dictations | Compare both on the same made-up dictations after W-11 is measured. scripts/check-styles.sh now asks only Claude, and Automatic is written by Groq first, so this needs a run of its own |

```mermaid
flowchart LR
  W1["W-1 Split keyboard for the open iPhone Duo (iPhone 3.4)"]
  W9["W-9 Pull requests test the real iPhone screens"]
  W11["W-11 Cleanup styles that rewrite for a purpose"]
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
| D-48 | A sentence, a date or an amount can still go with a correction beside it | In progress | verified |  | Refuse all of them in the release after 2.16. The two number cases and the 5 chairs have a repair with tests, which is not released yet. A sentence may go only when what replaces it is there, an amount and a date or time count separately, and a "not" stays unless the same thing is said again. When in doubt, refuse: the spoken words are pasted then. Add the sentences as tests and compare the large made-up set with 2.16 |

## Risks and assumptions

|  | What | State | Look again |
| --- | --- | --- | --- |
| R-1 | The free signing profile lasts 7 days | watching | 2026-12-28 |
| R-2 | OpenAI retires gpt-4o-transcribe on February 26, 2027 | watching | 2027-01-15 |
| R-3 | An interface that rearranges itself becomes hard to use | watching | 2027-03-01 |
| A-3 | Rare failures matter more than average speed | working | 2027-01-31 |
| A-4 | A Split keyboard is faster than Full for two thumbs | untested | 2027-01-10 |

## Opportunities

- **P-1** Fill the lower half when the Duo is half open. In the simulator Apple's rows grow to about 81 points apart at half open. Ours stay at 60 and sit about 34 points higher.
- **P-2** Upload meetings in longer parts, three at a time. An hour is cut into about 180 parts that are sent one by one after saving.
- **P-3** Speech recognition on the device when offline. Every route needs the network today. Apple's SpeechAnalyzer runs on iOS 26 and macOS 26 outside the app's memory. Its DictationTranscriber accepts custom words. Whether a keyboard may use it is unknown and needs one real-phone test.
- **P-4** One on-device file transcriber for Personal Flow and Personal Plaud. Both turn long recordings into text, one through cloud services and one with a model on the Mac. It depends on the accuracy test in P-3 and on Personal Plaud's own rules.
- **P-5** Remove the unused dictation totals. Done. Pull request 48 removed FlowDatabase.computeStats and DictationStats, and the tests now check the same numbers through insights(days:). Merged on December 24, 2026, not released yet.
- **P-6** Let Claude keep the fixed part of a rewriting request. The rules, style and examples of a rewrite grew from about 4,000 to about 6,200 characters and are sent again each time. Claude can keep a fixed beginning of 512 tokens or more and charges a tenth for it, but the app name and nearby text stand before the examples today. In the fifth measurement of W-11 the typical wait was 1,181 to 1,274 ms, against 718 to 768 ms before. Those dictations were longer too, so how much of it the longer request adds is not known. The cost count in StyleCheck.Limit has to learn about kept tokens too.
- **P-7** Let Claude read a rewrite once more and say only whether the meaning changed. Parked on December 24, 2026, when the check was loosened instead (C-8). It is built and was reviewed once, outside main, and never measured with a paid run. A free trial gave many texts to a reader at once, so it measured neither the wait nor the cost: a Claude Sonnet model, version not recorded, flagged 15 of 15 changed meanings, 35 of 36 planted mistakes, 12 of 26 arguable ones and 2 of 267 good ones, and Haiku 6 of the 15. It comes back if the next measurement of W-11 finds too many changed meanings. The second opinion of the first measurement noticed none of 4 and was dropped.
- **P-8** Remove the staged update path from the iPhone renewal script. B1. Made in pull request 74, merged on December 24, 2026. Nothing makes the folder this path looks for, neither the repository nor the launcher on the Mac, which the coordinating session read.
- **P-9** Move the remaining Python out of the iPhone renewal script. B2. scripts/iphone_signing.py exists since pull request 29. Pull request 74 removes four of the seven blocks of Python left in resign-iphone.sh and pull request 77 moves the other three. Both were merged on December 24, 2026.
- **P-10** Use one description of the swipe settings for the keyboard and the move to a new phone. B3. The missing Split layout that this caused is fixed. Pull request 76, merged on December 24, 2026, removed the second copy together with the one-time move to the Duo (W-13).
- **P-11** Use one shared way to store words, snippets, styles and notes. B4. FlowDatabase.swift repeats the same steps for each of them. By estimate 180 lines less.
- **P-12** Remove two answers the Mac can never receive. B5. DictateResponse and CommandResponse carry the id they are compared with, and AppController builds both from the same id. The check for another id and its tests can never apply. The check for a cancelled dictation is separate and stays.
- **P-13** Make the Mac's recording and pasting code testable without the app. B6. AppController.swift has 1,505 lines at c080a2c, and dictation and Voice Edit repeat much of it.
- **P-14** Keep who uses the iPhone microphone in one place. B7. SessionHost still asks up to four separate values. The lost note it caused is fixed (D-9).
- **P-15** Remove the import of the first version's database. B8. The three unused code parts went in pull request 63. The old import is still in FlowDatabase.swift. Both devices must first show that they no longer need it.
- **P-16** Split the largest keyboard file into parts that can be tested. B9. KeyboardRootView.swift has 2,348 lines at c080a2c, and no unit test compiles it.
- **P-17** Name test files after what they test. B10. Some are named after a review or a version.
- **P-18** Stop the full check when a unit test fails. C3. scripts/verify.sh still builds the iPhone app after a failed test. A run on December 23 went on for 21 minutes after the failure.
- **P-19** Compile the shared code once per check. C5, partly done. Builds no longer run beside the tests, and GitHub uses two jobs. Each of the four packages still compiles the shared one for itself.
- **P-20** Run the family service's own tests on GitHub. C8, partly done. A quick check on Linux runs the secret scan, the script tests and the deploy test. The tests of the service itself need a package the check does not install, so they run by hand.
- **P-21** Keep the renewal job and its launcher in the repository. C7. Both exist only on the Mac, so a new Mac would need them written again. Goes together with G-26.
- **P-22** Try the iPhone renewal more often near the end. C2, partly done. Each failure now has its own message (D-2). More attempts and a reminder on the phone itself are not built.
- **P-23** Fill the table of installed versions from the signing receipt. C10. docs/HANDOFF.md is still updated by hand after each install.

## Open questions

- **Q-1** What share of dictations does Anthony edit straight after they land?. The best single sign of quality. Nothing records it.
- **Q-2** Does folding the phone while dictating keep the recording?. The simulator has no real microphone path for this.
- **Q-3** How often does the iPhone keyboard type the wrong word?. It was never measured with a person typing. scripts/benchmark-typing.py uses made-up touches, so it shows whether a change makes things worse, not how good the keyboard is.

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
- **L-23** Test a check on words with what the recognizer writes. Take test sentences for a check from a recognizer that heard a made-up text read aloud, with its own marks, capitals and digits.

## Made, not yet verified

The change is in. Nobody has yet seen the real result it was for.

- **W-2** Safe iPhone renewal. Merged in pull request 29 on December 23, 2026. 20 script tests cover it, and the 3.4 install was its first real run. Notices for real account and locked phone failures are still unseen. Next: Read the December 27 scheduled renewal in the log and receipt. It should show main's build and a later expiry (G-12).
- **W-3** Stop losing recordings and deletions. Merged in pull request 31 and installed as Mac 2.5 build 18 and iPhone 3.5 build 34 on December 23, 2026. Each fix has a test. The first Mac sync added 16 iPhone rows and lost, changed or revived none. Not yet seen on a device: a real call during a meeting, the notification, overlapping notes, and Esc in the running Mac app. Next: Try a real call during a meeting, overlapping notes and Esc on the devices.
- **W-5** Faster and steadier providers. Merged with pull request 71, before the ledger (W-4), because both faults could be shown with tests. The first half of the goal is met. The second is met differently: ten dictations make two syncs and not one, so the first still arrives at once. Next: Count real stalls and syncs once W-4 exists.
- **W-6** Recording bar on every page, one color, plain errors. Step 1 of the approved layout. One bar shows recording, transcribing, problems and Retry on every tab and page. Checked in the simulator on iPhone 17e in light, dark and the largest text, and on the Duo closed, open both ways, and folded with a draft open. Not checked with a real microphone or on the real iPhone. Installed as Mac 2.6 build 19 and iPhone 3.6 build 35 on December 23, 2026 from commit 6b10b91. Next: Record once with the real microphone on the iPhone and look at the bar.
- **W-7** Same five places on Mac and iPhone, two panes on the open Duo. Released in Mac 2.8 build 21 and iPhone 3.8 build 37 on December 23, 2026, from c6ad21b (pull request 40). Step 1 is W-6. Step 2 is one Records place, the same five tabs on both devices, Undo after a delete, and two pages on the open Duo. Tested in the simulator. Nobody has used it for real yet. Next: Anthony looks something up in Records, tries Undo, and opens the Duo with a record open.
- **W-10** One private app where Anthony runs and shapes this project. The app is made and holds real data. Pull request 37 went through its loop: marked in the app, approved by Anthony and merged. It is not released yet. The scheduled runs are off, so figures change only when a session refreshes them. It has not been tried as an installed Mac app. Next: Anthony decides on the scheduled runs (D17) and the first release through the loop (D18).
- **W-14** Dictate on the Mac with a click of a mouse button or a mapped shortcut. Made in pull request 85. The first version let the click through to the app underneath and could not take a shortcut. Mouse events now have a tap of their own, so typing is not delayed. The gestures and the rules for shortcuts have tests. Real presses, and what Logi Options+ really sends, were not tried. Next: Anthony tries click, hold, double click, Esc and Option with a click on the real mouse, then the shortcut from Logi Options+.
- **W-13** Remove the one-time tool that moved the old iPhone to the Duo. Pull request 76 was merged on December 24, 2026: the tool in scripts/duo, KeyboardPreferenceTransfer and the keyboard's check for a waiting transfer are gone. The iPhone was checked the same day: it holds the receipt and no transfer file waits. What protects the transferred records from the 30 day cleanup stays, with its tests (TransferRetentionTests). Next: After the next cleanup on the Duo, look that the transferred records are still there. Then this is Verified.
- **D-1** A renewal can install an older or unfinished app. Older builds are refused in every mode, and scheduled runs need a clean main checkout. Next: The December 27 scheduled run must refuse nothing it should install.
- **D-2** Renewal failures name the wrong cause or say nothing. Each kind of failure has its own notice. The wording that recognises Apple's errors has not met a real one yet. Next: Compare the wording with the next real failure.
- **D-3** Esc deletes a long hands-free recording on the Mac. From 3 seconds on, Esc keeps the recording in History with Retry. CancelAndErrorTests and StabilityTests. Next: Press Esc during a long dictation in the running Mac app.
- **D-4** An iPhone meeting recording often does not resume after an interruption. Resumes after any end of an interruption and when the app becomes active, never after a chosen Pause. MeetingRecordingTests cover the rules, not a real call. Next: Take a real call during a meeting recording.
- **D-6** Deleting an older History item never reaches the other device. Every deletion marker inside 30 days syncs, and only live rows are capped at 200. DeletionSyncTests. Next: Delete an old item on one device and look on the other.
- **D-7** A provider that stalls is never skipped. Merged with pull request 71. A service that goes silent gets a share of the time and is then asked last for a while. Tests with silent services failed before the change, one of them with a real silent server on this Mac. Not tried on a device, and no real service has hung since. Next: Look at the next dictation that needed the second service: it must arrive inside the time limit.
- **D-8** Every dictation uploads the whole encrypted vault. Merged with pull request 71. Ten dictations in a row make two uploads in a test, a deletion goes out at once, and a closed keyboard's dictations go out the next time. The price: a dictation can reach the other device about five minutes later than before, and later still when the keyboard closes or the Mac app quits first. The coordinating session accepted that and told Anthony. Not tried on a device. Next: Follow the sync step in docs/CHECKLISTS.md on the iPhone and the Mac.
- **D-9** A Quick Note asked for while another is processing is dropped silently. iPhone records a new note while the last one is transcribed. The Mac says it is busy. RecordingTests cover the rules. Next: Start two notes in a row on the iPhone.
- **D-10** Backtrack leaves the cleaned text and adds the raw text. Made in pull request 63. The four seconds count from the paste itself, so the first double-tap takes the words back. In another app or field it pastes there. Tests failed before the change. Not tried in the installed app. Next: Follow the Backtrack steps in docs/CHECKLISTS.md in the installed app.
- **D-11** Retry is not safe across the app and the keyboard. A recording is claimed in the shared database before upload, and the second Retry gets the stored words. SharedRetryTests. Next: Press Retry in the app and the keyboard on the same recording.
- **D-12** Old audio and remote deletions are cleared only at launch. The sweep also runs daily and after a sync that brings a deletion. DailyRetentionTests and DeletionSyncTests. Next: Count recordings older than 14 days in the weekly review.
- **D-14** The correction watcher ignores the Context Awareness setting. Made in pull request 63. With Context Awareness off, a password field or a password manager in front, the watcher reads nothing, and it asks again before each look. Tests failed before the change. Backtrack, Voice Edit and Quick Text still look when asked for. Next: Switch Context Awareness off in the installed app and correct a pasted word: no offer to learn may come.
- **D-16** The pull request check never runs most iPhone code. Since pull request 75 (December 24, 2026) the pull request check also runs the simulator self-test for a change under ios or shared, or to the check's own files: the real keyboard over a test field, the recorder and a dictation. Its report had the same 133 entries, with every flag true, in 7 passing runs that day. It adds 15 to 20 minutes: the simulator build took 14 to 18 and the self-test under 2. Next: W-9 keeps the open part: a suite with too few tests must fail.
- **D-17** Cancel on an iPhone Quick Note deletes the recording. From 3 seconds on, Cancel keeps the note in History with Retry, by the same rule and code as Esc on the Mac. RecordingTests cancelKeepsLongerNotes. Next: Cancel a note longer than 3 seconds on the iPhone.
- **D-18** Opening an older database copy can replace good text with empty items. Reproduced with a test: the empty item replaced good text on both devices, and it also brought a deleted dictation back. An item found this way now carries the oldest possible time, an attempt that waits, runs or failed never replaces text or a deletion, and the iPhone sends such a recording again by itself only after the first sync that works. foundRecordingLosesToTheRealItem, attemptsNeverReplaceText and foundRecordingWaitsForSync. Accepted: a Retry tapped by hand before the first sync, and an iPhone 3.8 that fails again on something the Mac deleted. RECOVERY.md says to sync first, and the second ends with the update. Next: Mac 2.14 and iPhone 3.9 have the fix since December 24, 2026. Rehearse one restore with a copy of the library.
- **D-19** Live words leave the screen while speaking. One shared view, LiveWords, keeps a fixed height and always ends with the newest word. LiveWordsTests and LiveCaptionPillTests, plus drawn keyboard pictures at every width. Installed in Mac 2.7 build 20 and iPhone 3.7 build 36 on December 23, 2026. Not yet seen with a real microphone. Next: Anthony dictates for 30 seconds on the Mac and on the iPhone and watches the newest words.
- **D-13** Every word typed in a Mac app asks the database for snippets. Made in pull request 63. Snippets stay in memory and are read again only after one was written, or when a read failed. Without snippets nothing is read from the screen either. A test fails without the change. Not tried in the installed app. Next: Type for a minute in the installed app with no snippet saved.
- **D-30** Live audio for OpenAI has no limit until the connection is ready. Gone from main: pull request 84 removed OpenAI live transcription on December 24, 2026, and with it the buffer that had no limit. The installed Mac and iPhone apps still hold it until the next install. Next: It leaves the devices with the next install. It matters only without a Deepgram key.
- **D-33** A correction that the recognizer wrote as "No. Wait." cost the whole cleanup. One definition of a correction (SpokenCorrection) for the check on "not" and "no", the check on numbers and the choice to skip cleanup. It knows the phrases with any marks and capitals. A correction now takes back at most the two sentences before it. Before, one correction in a long dictation switched off the check on every "not" and every lost number in it. A time that Deepgram writes as 04:30 becomes 4:30. Not tried in the installed apps. Next: Say "park behind the library, no, wait, behind the bakery" into the installed app on the Mac and the iPhone, and look at what is pasted.
- **D-32** On the Mac a silent recording was sent to a transcriber, and the words it invented were pasted. A recording this quiet stays in Records with Retry and nothing is pasted. The full check with its tests passed on December 24, 2026. Not yet tried in the installed app. Next: After the install, check on the Mac with live transcription off: a quiet room gives the very quiet notice, and a soft voice gives words. Then decide whether the remaining case needs a rule of its own.
- **D-34** Many short mistyped words at the start of a message are never corrected on Space. A short first word is no longer refused. Because it can be a name or slang, only a very common word replaces it: Jhon and Heyy stay. Conservative still leaves such words alone. In a simulation with made-up messages and the Mac's spelling checker, plain slips put right went from 200 to 210 of 313, and from 163 to 170 of 312 in messages kept aside. No more good words were changed (2 of 5,647 before and after, and 0 of 5,752). Not tried on an iPhone. Next: With correction on Balanced, type hte and a space as the first word on the iPhone after the next install. It must become The. If hte was already learned as a word, remove it first.
- **D-35** A dictation that only looked tidy was never cleaned. Only a reply of up to 5 words in one sentence, without a filler, a repeat, a correction or a name that sounds like one in the dictionary, is delivered without asking a service. The words decide and never the app, so the Mac and the iPhone do the same. Automatic chosen for a saved text always asks. About a third more dictations now need a request, and Groq's documentation allows 100 a day. Next: Say one of the two sentences into the installed app on the Mac and the iPhone, and look at what is pasted. After a week, compare how long a dictation of up to 22 words takes with the week before.
- **D-36** Real words were deleted as spoken commands before any check saw them. A named mark is replaced on the device only where it can hardly be a noun. In doubt the word stays and the writing service decides. "Never mind that" deletes nothing by itself. "Scratch that" goes to the service, except for a list item or at the end of a dictation. Without a usable cleanup it still drops the sentence before it. An opening such as "Here's the plan:" is only removed when nobody said it. Next: Say "order two lamps for the office, scratch that, three" and "she missed her period" into the installed app on the Mac and the iPhone, and look at what is pasted.
- **D-37** A correct cleanup was thrown away because a check did not know "sorry" or a repeated phrase. SpokenCorrection holds the only list, for the shortcut, the check on "not", the check on numbers and the rewriting styles. A phrase excuses something only when the cleanup removed the phrase, and only close before it. A word such as "sorry" also needs proof that something before it was replaced. Repeated phrases count once. The same time, date, amount or code written another way is no change. On 187 cleanups of made-up texts, written earlier for the comparison of services, the check now refuses 32 instead of 64, and none that it used to accept. Next: Say "send it to Omar, no, sorry, to Lena" and "I don't, I don't think we need the van" into the installed app on the Mac and the iPhone, and look at what is pasted.
- **D-38** Automatic was told to clean little, and something else in each app. One instruction with one set of examples for Automatic and every other light style, in every app and on both devices. The app decides only the lines of an email and which style the menu offers. Light cleanup is now also told never to copy the text around the cursor. A cleanup strength saved in an earlier version keeps its wording. A test holds every example and every correction phrase of the instruction against the check. Next: Compare Qwen and Claude Haiku 5.5 with this instruction on the 20 made-up texts, when Groq's allowance is free.
- **D-46** One doubtful number cost the whole cleanup. The number, or the sentence with the lost "not", goes back to what was said and the result is checked again. Of the same 32 cleanups none is thrown away and 10 are repaired. Two real changes of meaning are found now that passed before: "what I think" written as "what do you think", and "I need you to" written as "I need to". Automatic may write counted points as a list. Next: Say "the roof is going to be twelve four hundred, and I told him, I told him we can't do that before May" into the installed app on the Mac and the iPhone, and look at what is pasted.
- **D-40** Light cleanup could change a name or a day without a sign. All of these are noticed and the sentence goes back to what was said. Measured first on 245 cleanups of made-up texts: the new protections object to none of the 209 that passed before. A single lost noun is still not noticed. A style with instructions of its own is left out, because it may translate. Next: Count the cleanups thrown away and repaired in the comparison of Qwen and Claude Haiku 5.5, and look at each repair.
- **D-41** A name, file or word that was spelled right cost the whole cleanup. A dictionary name may be heard as two words, and one with a wrong letter may be put right when the heard word is gone. A file, flag, address or quotation may be written when every part of it was said. "Maybe", "may", "might", "perhaps" and "possibly" count as one doubt, and May is a month. An address, file or flag right before "no wait" may go when another one follows. What nobody said is still refused. Next: With ChatGPT in the dictionary, say "ask chat gpt about the van" and "open the file config dot json" into the installed app on the Mac and the iPhone, and look at what is pasted.
- **D-42** A spoken edit of selected text was refused for doing what was asked, and changed facts without a word. The person's own words decide how long the result is, also in a style they wrote. After a spoken edit a short note says when a number, name, day or link changed that the instruction did not speak of. The ready-made rewrites from before styles are judged like the newer ones when the result is shown first. A correction excuses only what stands right before it, and the good rewrites of three measurements still pass. Next: On the Mac, select a paragraph, hold Right Option, say "summarize this in one sentence", and look at the result.
- **D-43** A new model would not have reached every device, and a busy Claude was asked again each time. The models are part of the version, are not saved and are ignored when an older version saved them. The keys and switches stay as they are. A busy or failing Claude is asked last for 60 seconds when OpenAI can answer. A refused text changes nothing. Next: After the next install, dictate once on the Mac and the iPhone and check in the record which model wrote it.
- **D-47** The looser check took some mistakes of the service for corrections. After "sorry", "I mean", "actually" and a plain "no", a lost "no" or "not" is refused. Only sure phrases such as "no wait" and "make that" excuse one. That refuses some good cleanups too, and the spoken words are pasted then. Numbers with the same words beside them may not change places, and a date does not stand in for an amount. An address that was taken back may go, and a sentence of which no word was said is noticed. What is left is in D-48. Next: Say "Dana is not coming on Friday, sorry, Saturday" into the installed app on the Mac and the iPhone, and look at what is pasted.

## Verified or closed

- **D-5** Text is pasted into whichever app is in front within 5 seconds (Closed). Not a defect. Anthony kept the current behaviour (C-5). The handoff guide now describes it correctly.
