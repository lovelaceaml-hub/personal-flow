# Project intelligence

Written by `python3 scripts/project_intelligence.py render`. Change [register.jsonl](register.jsonl), not this page.

[Project map](world-model.md) · [Directive](DIRECTIVE.md) · [Research](research/)

## Work

|  | Work | State | Done when |
| --- | --- | --- | --- |
| W-1 | Split keyboard for the open iPhone Duo (iPhone 3.4) | active | Merged, installed on the iPhone and tried with two thumbs |
| W-7 | Same five places on Mac and iPhone, two panes on the open Duo | active | Built, checked on each screen and released |
| W-4 | Measurement ledger | planned | Insights can say how often text landed, which provider was slow, and whether the second OpenAI pass helped, each with a count |
| W-5 | Faster and steadier providers | planned | A stalled first provider still gives text inside the time limit, and ten dictations cause at most one sync |
| W-8 | Analyst and strategist inside the app | planned | Every suggestion shows its count and can be undone |
| W-9 | Pull requests test the real iPhone screens | planned | The simulator check runs on changes to ios or shared, and a suite with too few tests fails |

```mermaid
flowchart LR
  W1["W-1 Split keyboard for the open iPhone Duo (iPhone 3.4)"]
  W7["W-7 Same five places on Mac and iPhone, two panes on the open Duo"]
  W4["W-4 Measurement ledger"]
  W5["W-5 Faster and steadier providers"]
  W8["W-8 Analyst and strategist inside the app"]
  W9["W-9 Pull requests test the real iPhone screens"]
  W4 --> W8
```

## Objectives

|  | Objective | Measured by |
| --- | --- | --- |
| O-1 | No speech is ever lost | Recordings that ended with neither text nor a Retry |
| O-2 | Text lands where it was meant to, right the first time | Share of dictations left unedited, undone or sent to the clipboard |
| O-3 | The wait after speaking feels instant | Typical and slowest-tenth time from end of speech to text, by provider |
| O-4 | One clear app on Mac, iPhone and the open Duo | Steps to capture, find and fix something on each device |
| O-5 | The app improves from its own evidence | Changes made with a stated expectation and a checked result |

## Measurements

|  | What | Value | Source |
| --- | --- | --- | --- |
| M-1 | Dictations delivered or saved | 171 of 183 | History counts, November 30 to December 23, 2026. Counts what the app sent, not what landed |
| M-2 | Average transcription time, Deepgram live | 0.16 s (112) | History, asr_ms |
| M-3 | Average transcription time, OpenAI with second pass | 2.47 s (13) | History, asr_ms |
| M-4 | Average cleanup time, main model and first backup | 0.39 s (70) and 0.72 s (29) | History, polish_ms |

## Open defects

|  | Defect | Checked | Fixed by |
| --- | --- | --- | --- |
| D-7 | A provider that stalls is never skipped | reported | W-5 |
| D-8 | Every dictation uploads the whole encrypted vault | reported | W-5 |
| D-10 | Backtrack leaves the cleaned text and adds the raw text | reported |  |
| D-14 | The correction watcher ignores the Context Awareness setting | reported |  |
| D-16 | The pull request check never runs most iPhone code | reported | W-9 |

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
- **P-3** Speech recognition on the device when offline. Every route needs the network today. Accuracy and memory inside a keyboard are unknown.

## Open questions

- **Q-1** What share of dictations does Anthony edit straight after they land?. The best single sign of quality. Nothing records it.
- **Q-2** Does folding the phone while dictating keep the recording?. The simulator has no real microphone path for this.

## Decisions

- **C-1** Measurements never contain dictated text. Counts and sizes answer every question that leads to a change, and the 30-day promise for text stays true.
- **C-2** Learning suggests. It does not act alone on cost, privacy or layout. A wrong automatic step loses trust faster than a good one earns it.
- **C-3** The open Duo keyboard copies Apple's measured sizes. Anthony asked for it, and hands already know those positions.
- **C-4** Five places on both devices: Home, Records, Library, Insights, Settings. Anthony approved the before and after pictures on December 23, 2026.
- **C-5** On the Mac, text pastes into the app in front for 5 seconds after speaking. Anthony was asked whether it should still paste after switching apps, and said yes. After 5 seconds it goes to the clipboard.

## Lessons

- **L-1** Look at the real keyboard, not only a drawing of it. Check a keyboard change in a running app on each Duo screen before release.
- **L-2** Measure Apple's keys from a running screen. Measure pixels from a simulator screenshot and write the numbers in the design note.
- **L-3** Merge before installing on the iPhone. Merge, update the main checkout, then install.
- **L-4** Tests with deadlines must not share the processor with heavy work. verify.sh compiles every package first, and pf_swift runs tests one at a time. Reproduce with LIBDISPATCH_COOPERATIVE_POOL_STRICT=1 and side by side tests.
- **L-5** The open Duo turns the app sideways without a landscape setting. Leave Info.plist alone for the two-pane layout, so closed and ordinary iPhones keep their rotation.

## Finished

- **W-2** Safe iPhone renewal. Merged in pull request 29 on December 23, 2026. 21 script tests cover it, and the 3.4 install was its first real run. Notices for real account and locked phone failures are still unseen
- **W-3** Stop losing recordings and deletions. Merged in pull request 31 and installed as Mac 2.5 build 18 and iPhone 3.5 build 34 on December 23, 2026. Each fix has a test. The first Mac sync added 16 iPhone rows and lost, changed or revived none. Not yet seen on a device: a real call during a meeting, the notification, overlapping notes, and Esc in the running Mac app
- **W-6** Recording bar on every page, one color, plain errors. Step 1 of the approved layout. One bar shows recording, transcribing, problems and Retry on every tab and page. Checked in the simulator on iPhone 17e in light, dark and the largest text, and on the Duo closed, open both ways, and folded with a draft open. Not checked with a real microphone or on the real iPhone.
- **D-1** A renewal can install an older or unfinished app. Older builds are refused in every mode, and scheduled runs need a clean main checkout
- **D-2** Renewal failures name the wrong cause or say nothing. Each kind of failure has its own notice. The wording that recognises Apple's errors has not met a real one yet
- **D-3** Esc deletes a long hands-free recording on the Mac. From 3 seconds on, Esc keeps the recording in History with Retry. CancelAndErrorTests and StabilityTests
- **D-4** An iPhone meeting recording often does not resume after an interruption. Resumes after any end of an interruption and when the app becomes active, never after a chosen Pause. MeetingRecordingTests cover the rules, not a real call
- **D-5** Text is pasted into whichever app is in front within 5 seconds. Anthony kept the current behaviour (C-5). The handoff guide now describes it correctly
- **D-6** Deleting an older History item never reaches the other device. Every deletion marker inside 30 days syncs, and only live rows are capped at 200. DeletionSyncTests
- **D-9** A Quick Note asked for while another is processing is dropped silently. iPhone records a new note while the last one is transcribed. The Mac says it is busy. RecordingTests cover the rules
- **D-11** Retry is not safe across the app and the keyboard. A recording is claimed in the shared database before upload, and the second Retry gets the stored words. SharedRetryTests
- **D-12** Old audio and remote deletions are cleared only at launch. The sweep also runs daily and after a sync that brings a deletion. DailyRetentionTests and DeletionSyncTests
- **D-17** Cancel on an iPhone Quick Note deletes the recording. From 3 seconds on, Cancel keeps the note in History with Retry, by the same rule and code as Esc on the Mac. RecordingTests cancelKeepsLongerNotes
- **D-18** Live words leave the screen while speaking. One shared view, LiveWords, keeps a fixed height and always ends with the newest word. LiveWordsTests and LiveCaptionPillTests, plus drawn keyboard pictures at every width. Not yet seen with a real microphone
