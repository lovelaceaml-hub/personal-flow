# Governance findings

Written by `python3 scripts/project_intelligence.py render`. Change [register.jsonl](register.jsonl), not this page. What the words mean and how reviews run: [GOVERNANCE.md](GOVERNANCE.md).

|  | Finding | Severity | Status | Due |
| --- | --- | --- | --- | --- |
| [G-1](#g-1) | Repository visibility changed twice in a day with no recorded decision | High | Verified | 2026-12-23 |
| [G-2](#g-2) | Tests and examples must use made-up text only | High | Verified | 2026-12-26 |
| [G-3](#g-3) | Publish a clean history | High | Planned | 2026-12-29 |
| [G-8](#g-8) | Build files of finished work filled the Mac's disk | High | Verified | 2026-12-23 |
| [G-12](#g-12) | The scheduled iPhone renewal failed four times in a row | High | Implemented | 2026-12-27 |
| [G-13](#g-13) | The family app has no record here, and its renewal runs unmerged code | High | Implemented | 2026-12-31 |
| [G-18](#g-18) | Heavy builds ran on the Mac while GitHub ran the same check | High | Implemented | 2027-01-04 |
| [G-27](#g-27) | No governance register, job list or measurements, and no word for made but not checked | High | Implemented | 2027-01-04 |
| [G-17](#g-17) | The Mac check ran more than it needed to | Medium | Implemented | 2027-01-06 |
| [G-33](#g-33) | No review runs by itself | Medium | Implemented | 2026-12-28 |
| [G-19](#g-19) | The encrypted sync file keeps every older version | High | Awaiting authorization | 2027-01-15 |
| [G-31](#g-31) | Free signing needs the Mac every week | High | Awaiting authorization | 2027-01-15 |
| [G-4](#g-4) | Six local commits hold a tool's cache that should not be in Git | Medium | Awaiting authorization | 2027-01-04 |
| [G-5](#g-5) | .gitignore missed several private file types | Medium | Verified | 2027-01-04 |
| [G-6](#g-6) | Main has no protection, and GitHub's safety settings are partly off | Medium | Awaiting authorization | 2027-01-04 |
| [G-9](#g-9) | The Mac versions kept for going back were in a folder macOS empties | Medium | Verified | 2027-01-10 |
| [G-10](#g-10) | Nothing removed build folders after the work | Medium | Verified | 2027-01-04 |
| [G-15](#g-15) | Copilot merges main into pull requests by itself | Medium | Implemented | 2027-01-04 |
| [G-16](#g-16) | The Codex review ran out, and releases were merged without one | Medium | Awaiting authorization | 2027-01-04 |
| [G-20](#g-20) | Backups in Drive keep dictated text longer than the app does | Medium | Awaiting authorization | 2027-01-15 |
| [G-21](#g-21) | Database copies made before each install have no owner and no limit | Medium | Verified | 2026-12-30 |
| [G-22](#g-22) | A deleted note, snippet or word keeps its text in a hidden marker | Medium | Awaiting authorization | 2027-01-15 |
| [G-23](#g-23) | The setup code stays on screen until it is closed | Medium | Planned | 2027-01-10 |
| [G-24](#g-24) | One provider's keep-nothing setting was never confirmed | Medium | Awaiting authorization | 2027-01-04 |
| [G-25](#g-25) | Test recordings from August are still on the Mac | Medium | Awaiting authorization | 2027-01-15 |
| [G-28](#g-28) | Documents did not match what is installed | Medium | Implemented | 2027-01-10 |
| [G-29](#g-29) | A session that starts from GitHub could not find the rules | Medium | Implemented | 2027-01-04 |
| [G-32](#g-32) | OpenAI's live transcription path stops working on February 26, 2027 | Medium | Implemented | 2027-01-15 |
| [G-34](#g-34) | No recovery steps, and no restore was ever tried | Medium | In progress | 2027-01-23 |
| [G-35](#g-35) | The app this one replaces may still be paid for | Medium | Awaiting authorization | 2027-01-10 |
| [G-45](#g-45) | The check for rewriting styles does not see most changed meanings | Medium | Identified | 2027-01-10 |
| [G-46](#g-46) | No record says whether the family speech service runs the merged fixes | Medium | Identified | 2027-01-10 |
| [G-49](#g-49) | A check that had already failed held a Mac for 20 more minutes | Medium | Verified | 2027-01-10 |
| [G-47](#g-47) | How the libraries on the devices are protected is not written down | Medium | Identified | 2027-01-31 |
| [G-7](#g-7) | Signing and app identifiers are in the source | Low | Identified | 2027-01-23 |
| [G-11](#g-11) | About 8.8 GiB of older leftovers remain on the Mac | Low | In progress | 2027-01-04 |
| [G-14](#g-14) | A family relay still runs on the Mac although the cloud relay replaced it | Low | Awaiting authorization | 2027-01-04 |
| [G-26](#g-26) | The renewal log grows without limit and has no times | Low | Identified | 2027-01-23 |
| [G-30](#g-30) | The project directive exists twice, word for word | Low | Awaiting authorization | 2027-01-23 |
| [G-36](#g-36) | Codex keeps its own notes on this project | Low | Planned | 2027-01-23 |
| [G-37](#g-37) | Merged branches stay on GitHub | Low | Verified | 2027-01-15 |
| [G-38](#g-38) | Changes rarely stated what they should achieve, and accessibility is not checked | Low | Implemented | 2027-01-23 |
| [G-39](#g-39) | Three rare ways a style setting can act differently on a second device | Low | Identified | 2027-01-23 |
| [G-40](#g-40) | The clean-up helper cannot remove a build folder whose checkout is gone | Low | Implemented | 2027-01-15 |
| [G-41](#g-41) | A recording that waits for Retry during the update to styles can lose its cleanup strength | Low | Implemented | 2027-01-23 |
| [G-42](#g-42) | A device on the last version lists styles it does not know as tones | Low | Closed | 2027-01-23 |
| [G-43](#g-43) | Two differences from before styles are meant | Low | Closed | 2027-01-23 |
| [G-44](#g-44) | “May expand text” switched off on a shipped transform is on again after the update to styles | Low | Identified | 2027-01-23 |
| [G-50](#g-50) | Records were not updated in the same pull request, and nothing noticed | Low | Implemented | 2027-01-23 |

## G-1

**Repository visibility changed twice in a day with no recorded decision**

- Found: 2026-12-23. Where: GitHub: repository setting
- Evidence: Public from about December 16, 2026, private from 3:21 PM to about 3:45 PM on December 23, public by decision since. Until then no commit, document or register entry said who decided
- Severity High, priority 1. Status: **Verified**
- Cause: The setting was changed without a record
- Action: Record the decision (C-6)
- Owner: Anthony. Due: 2026-12-23. Blocked by: None
- Expected: One recorded choice. Measured: 0 changes without a record since
- Check: The setting matches the recorded choice. Result: Read as public, with secret scanning and push protection on, on December 23, 2026 at about 4 PM
- Next: None. Weekly reviews compare the setting with C-6. Last review: 2026-12-23

## G-2

**Tests and examples must use made-up text only**

- Found: 2026-12-23. Where: shared tests, one shared source file and one Mac source file
- Evidence: 12 files needed new text: 8 found by a count-only search, and 4 more found by readers late on December 23
- Severity High, priority 1. Status: **Verified**
- Cause: No rule asked for made-up text
- Action: Use made-up names, employer, address and email everywhere
- Owner: Governance thread, then the app thread for the last line. Due: 2026-12-26. Blocked by: None
- Expected: No real detail in any current file. Measured: 0 of 12 files left
- Check: The private details search in GOVERNANCE.md, with the private word list, finds 0 files on main. Result: December 24, 2026, about 12:25 AM: on main at a75ca08 the search with the full private word list finds 0 files, and every mail address is made up
- Next: None. The weekly review repeats the search with the same list and reports counts only. Last review: 2026-12-24

## G-3

**Publish a clean history**

- Found: 2026-12-23. Where: The repository
- Evidence: The earliest versions were made before today's rules. The detail is kept privately
- Severity High, priority 1. Status: **Planned**
- Cause: The first rules were too narrow
- Action: Follow the prepared plan: keep this repository as a private archive and publish a clean one in its place
- Owner: Coordinating session. Due: 2026-12-29. Blocked by: Every open pull request (23 on December 24), the family branch and all linked checkouts must be finished or remade first
- Expected: Every version follows today's rules, and a clone is much smaller. Measured: 3 branches and 13 tags would change (December 24, after the branch clean-up). 383 commits were counted on December 23 and need a new count before the work starts
- Check: The prepared scan passes on every version of the published repository. Result: Not done yet. Anthony approved it on December 24, 2026
- Next: Rehearse in a throwaway copy, then do it on December 28 or 29, after the December 27 renewal has worked and not during the Monday review. Deleting the archive needs its own yes. Last review: 2026-12-24

## G-8

**Build files of finished work filled the Mac's disk**

- Found: 2026-12-23. Where: /tmp/pf-swiftpm, temporary folders and finished worktrees
- Evidence: 9 merged worktrees, their build folders, 5 folders with no checkout and 13 staged apps
- Severity High, priority 1. Status: **Verified**
- Cause: No step removed them
- Action: Remove them after checking that each branch is merged and nothing is building
- Owner: Coordinating session. Due: 2026-12-23. Blocked by: None
- Expected: About 12 GiB back. Measured: Free disk 18 GiB before, 29 GiB after, 30 GiB at 3:41 PM
- Check: The folders are gone and free space is higher. Result: Looked again at 3:41 and 3:45 PM on December 23, 2026: only main and active work have build folders, and no staged app is left
- Next: None. G-10 stops it from coming back. Last review: 2026-12-23

## G-12

**The scheduled iPhone renewal failed four times in a row**

- Found: 2026-12-23. Where: Mac job com.anthony.personal-flow-signer
- Evidence: 4 errors in 20 runs from December 12 to 23: December 20, 21 (twice) and 22. About 21 hours were left at the last one (estimated). A release install by hand renewed the profile before it ended
- Severity High, priority 1. Status: **Implemented**
- Cause: Xcode did not return a longer profile, and the old script had no way to make it
- Action: Renewal fixes merged in pull request 29
- Owner: Coordinating session. Due: 2026-12-27. Blocked by: None
- Expected: The phone app never stops opening. Measured: The profile of iPhone 3.17 ends January 1, 2027 at 4:49 PM
- Check: A scheduled run logs a later profile expiry and the receipt changes at that time. Result: December 25, 2026, 8:02 AM: the scheduled run built and installed iPhone 3.15 by itself, the phone confirmed the version, and the receipt changed to a profile about 10 hours longer. That was a new version, not a renewal that was due
- Next: Read the job's log and both receipts after 11:30 PM on December 27. That is the first run with fewer than 126 hours left, so it should renew both phones if they are near the Mac and unlocked. By hand: bash scripts/resign-iphone.sh --force with the phones unlocked. Last review: 2026-12-25

## G-13

**The family app has no record here, and its renewal runs unmerged code**

- Found: 2026-12-23. Where: Branch codex/family-signing-refresh, pull request 23 and Mac job app.personalflow.family.renew
- Evidence: 1 branch, 20 commits ahead and 263 behind main, with draft pull request 23. It holds the work of the older family branches. The job writes no log or heartbeat and lacks the December 23 renewal fixes. On December 25, 2026 the job renewed it: the profile ends January 1, 2027 at 8:05 AM
- Severity High, priority 1. Status: **Implemented**
- Cause: The work was never merged
- Action: One app for everyone: 3.17 holds the family connection, the service holds several members, and one renewal does every phone. The old branch was not merged
- Owner: Codex family thread, with Anthony. Due: 2026-12-31. Blocked by: None
- Expected: Every phone runs the same version and is renewed by one job. Measured: The family phone went from 3.1 build 30 to 3.17 build 46 in place. The old renewal job is off, and the iPhone renewal has this phone on its list
- Check: The family phone shows the new version with its old history, dictates, and renews once by the shared job. Result: December 25, 2026: 3.17 was installed over 3.1, the phone confirmed the version, and Anthony reports that it works
- Next: Read the receipts of both phones after December 27, when the shared job should renew them for the first time. Then the move step in add-family-phone.sh and the file of the old job can go. Last review: 2026-12-25

## G-18

**Heavy builds ran on the Mac while GitHub ran the same check**

- Found: 2026-12-23. Where: AGENTS.md and docs/CHECKLISTS.md
- Evidence: About 137 heavy local commands and 28 full runs on December 23 (estimated). Load averages up to 611 on 10 cores
- Severity High, priority 1. Status: **Implemented**
- Cause: The rule asked for a full local run before every merge
- Action: The pull request check is the full run. The Mac runs only the focused tests a change needs
- Owner: Governance thread. Due: 2027-01-04. Blocked by: None
- Expected: The Mac stays usable while work goes on. Measured: Load 611 at the first reading and 15 at 3:41 PM
- Check: A week of sessions shows no full local run beside a green check. Result: Not checked over time
- Next: Look at the Mac's load and the pull requests in the first weekly review. Last review: 2026-12-23

## G-27

**No governance register, job list or measurements, and no word for made but not checked**

- Found: 2026-12-23. Where: docs/intelligence
- Evidence: 55 entries with 14 status words, none of the nine. 0 had an owner, severity, date or next step
- Severity High, priority 1. Status: **Implemented**
- Cause: The register was made for product work on the same day the rules arrived
- Action: Add governance findings with every required field, the nine words, the job list and the baseline
- Owner: Governance thread. Due: 2027-01-04. Blocked by: None
- Expected: Nothing found is lost, and made is never called verified. Measured: 23 older entries moved to the nine words, 0 lost
- Check: The check refuses an entry without them, and a review can run from the page alone. Result: Not checked in use. The tests and the check pass
- Next: The first weekly review uses it and says what was missing. Last review: 2026-12-23

## G-17

**The Mac check ran more than it needed to**

- Found: 2026-12-23. Where: .github/workflows/verify.yml
- Evidence: 359 cancelled and 244 failed of 1,898 rounded Mac minutes in December. 2 of 33 pull requests changed documents only. 31 commits were checked twice. A release run compiled the iPhone app three times and built a package nothing used
- Severity Medium, priority 1. Status: **Implemented**
- Cause: One job did everything, and nothing looked at what had changed
- Action: Quick checks on Linux first. The Mac starts only for changes it can test, not for drafts, and once per commit. The unused package job is gone, and a release run compiles the iPhone app twice
- Owner: Governance thread. Due: 2027-01-06. Blocked by: None
- Expected: A document uses 0 Mac minutes, checks finish sooner, and wasted minutes halve. Mac minutes are free while the repository is public (C-6), so this saves time now and money if that changes. Measured: Before: 32 percent of Mac minutes in cancelled or failed jobs, 6.9 minutes for an average check
- Check: Repeat the measurement in GOVERNANCE.md for December 24 to January 6. Result: Pull requests 38 and 42 changed only documents and started no Mac check. Quick checks took 4 to 5 seconds, and the Mac check on pull request 35 took 8 minutes. The wasted share is not measured yet
- Next: Compare after two weeks. Expect under 15 percent of minutes in cancelled or failed jobs. Last review: 2026-12-23

## G-33

**No review runs by itself**

- Found: 2026-12-23. Where: Schedules
- Evidence: 7 review dates and the monthly provider check depended on someone opening a session. No report page existed
- Severity Medium, priority 1. Status: **Implemented**
- Cause: The due list only runs when asked
- Action: Schedule the weekly, monthly and quarterly reviews in GOVERNANCE.md. The report goes in the session, and to Personal Flow Desk when the session can reach it
- Owner: Coordinating session. Due: 2026-12-28. Blocked by: None
- Expected: A due date is noticed without Anthony. Measured: 1 task scheduled that holds all 3 reviews. 0 have run
- Check: The first weekly run reports, and its row in the job list has a date. Result: Read back by the coordinating session on December 24, 2026, after its private word list was completed: the task is on and its next run is December 28, 1:41 PM. No review has run yet
- Next: Read the first report after December 28, 1:41 PM. It holds counts only, never a private word. Last review: 2026-12-24

## G-19

**The encrypted sync file keeps every older version**

- Found: 2026-12-23. Where: GitHub Gist used for sync
- Evidence: 251 versions since November 30, 240,717 bytes each at most
- Severity High, priority 2. Status: **Awaiting authorization**
- Cause: Each sync updates one file, and nothing ever replaces it
- Action: Move both devices to a new file and key, delete the old file, then do it on a schedule
- Owner: Anthony. Due: 2027-01-15. Blocked by: Both devices must be at hand
- Expected: Deleted text is gone within a known time. Measured: 251 versions
- Check: The new file has few versions and the old one is gone. Result: Counted December 23, 2026. No content was opened
- Choice: Replace the sync file and its key now, and then once a month? Cost: No money. The old versions cannot be brought back. Recommended: Yes, with the fix for D-8, so versions also grow more slowly
- Next: Anthony says yes, then it is built and reviewed as one change with W-5. Last review: 2026-12-23

## G-31

**Free signing needs the Mac every week**

- Found: 2026-12-23. Where: Apple account
- Evidence: Free profiles last 7 days. 139 of 200 dictations came from the iPhone keyboard
- Severity High, priority 2. Status: **Awaiting authorization**
- Cause: Apple's limit for free accounts
- Action: Join the Apple Developer Program and publish through TestFlight, where a build lasts 90 days
- Owner: Anthony. Due: 2027-01-15. Blocked by: A signing key in GitHub needs its own review, because the repository is public
- Expected: The phones no longer depend on the Mac, and two jobs can go. Measured: 4 failed renewals in 11 days
- Check: A TestFlight build runs on both phones and both renewal jobs are off. Result: Apple's pages read December 23, 2026
- Choice: Pay for the Apple Developer Program? Cost: 99 USD a year. Recommended: Yes, if a second renewal failure happens or the December 27 run fails. Otherwise decide by January 15
- Next: Anthony says yes or no. First check how a new team id affects saved keys on the phones. Last review: 2026-12-23

## G-4

**Six local commits hold a tool's cache that should not be in Git**

- Found: 2026-12-23. Where: Unreachable commits in the Mac's local Git store, no longer in any reflog
- Evidence: 6 of 36 unreachable commits on December 23. None is on a branch, a tag or in a reflog (measured)
- Severity Medium, priority 2. Status: **Awaiting authorization**
- Cause: The cache folder was committed before .wrangler/ was ignored
- Action: Prune unreachable commits when no session is working in the repository. There are no reflog entries left to expire
- Owner: Anthony. Due: 2027-01-04. Blocked by: Git removes the other unreachable commits at the same time, 30 on December 23
- Expected: The cache cannot be pushed by mistake. Measured: 6 commits, still there at 11:25 PM on December 23
- Check: No commit listed by git fsck --unreachable has a .wrangler/ path in git ls-tree -r. Result: December 23, 2026: the earlier check printed nothing although all six are still there, so it was replaced. GitHub did not know any of the six when asked again
- Choice: Delete these six local commits for good? Cost: No money. The unreachable commits, 36 on December 23, cannot be brought back afterwards. Recommended: Yes, together with G-3
- Next: Do it in the same quiet hour as G-3. Last review: 2026-12-23

## G-5

**.gitignore missed several private file types**

- Found: 2026-12-23. Where: The repository's .gitignore
- Evidence: At least 20 types were not ignored inside the allowed folders: database side files, local secrets, keys, certificates and some audio. 0 were tracked
- Severity Medium, priority 2. Status: **Verified**
- Cause: Not established
- Action: Add them
- Owner: Governance thread. Due: 2027-01-04. Blocked by: None
- Expected: None of these can be added by accident. Measured: 0 tracked files hidden by the new rules
- Check: git check-ignore matches a sample of each type on main. Result: December 23, 2026: on main at aabb136, git check-ignore matched 29 sample paths, covering database side files, local secrets, keys, certificates, profiles, audio and logs
- Next: None. Last review: 2026-12-23

## G-6

**Main has no protection, and GitHub's safety settings are partly off**

- Found: 2026-12-23. Where: GitHub: branch rules, secret scanning, Dependabot, installed apps
- Evidence: No branch rule. One older pull request was merged on a failed check. Secret scanning and push protection are on. Installed apps cannot be listed with this sign-in
- Severity Medium, priority 2. Status: **Awaiting authorization**
- Cause: Not established
- Action: Block force pushes and deletion on main, turn on the alerts, and review which apps can write
- Owner: Anthony. Due: 2027-01-04. Blocked by: G-3 may replace the repository, and its settings with it
- Expected: A bad push or an exposed key is stopped. Measured: 0 rules
- Check: The repository's rules list shows one active rule, and the security settings read as chosen. Result: Settings read December 23, 2026
- Choice: Add a rule to main and turn on Dependabot and extra secret alerts? Cost: No money while the repository is public. Recommended: Yes, as part of G-3. Do not require the Mac check, because documents skip it on purpose
- Next: Anthony chooses. It is best done together with G-3. Last review: 2026-12-23

## G-9

**The Mac versions kept for going back were in a folder macOS empties**

- Found: 2026-12-23. Where: scripts/build-macapp.sh
- Evidence: 4 versions in temporary folders, 1 of them with a single copy
- Severity Medium, priority 2. Status: **Verified**
- Cause: The script moved the old app into its temporary folder
- Action: Keep each replaced app in ~/.personal-flow/previous-apps, newest four, and print the path
- Owner: Governance thread. Due: 2027-01-10. Blocked by: None
- Expected: Going back needs no rebuild. Measured: 4 versions kept, 2.7 to 2.9 build 23
- Check: After the next Mac install the folder holds 2.6 and the newest four versions. Result: December 23, 2026: each of the five installs of the day, 2.7 to 2.9 build 24, kept the version it replaced and removed the oldest. The copy of 2.7 passes its signature check
- Next: None. Last review: 2026-12-23

## G-10

**Nothing removed build folders after the work**

- Found: 2026-12-23. Where: scripts
- Evidence: Every Mac build left a staged app and every worktree left a build folder
- Severity Medium, priority 2. Status: **Verified**
- Cause: Cleaning up was nobody's step
- Action: The Mac script clears its stage folder, and scripts/clean-worktree.sh removes a worktree with its build folder
- Owner: Governance thread. Due: 2027-01-04. Blocked by: None
- Expected: Free space stays above 25 GiB without a clean-up day. Measured: 1 worktree and its 1.1 GB build folder removed in one run
- Check: The weekly list shows no build folder without a checkout. Result: December 23, 2026, about 6:40 PM: the helper removed the app layout worktree and its build folder in one run, and both are gone. Four more worktrees without a build folder were removed at the first try
- Next: None. G-40 covers a folder whose checkout is already gone. Last review: 2026-12-23

## G-15

**Copilot merges main into pull requests by itself**

- Found: 2026-12-23. Where: GitHub: Agent Merge
- Evidence: 12 runs on December 23, one of which pushed a second merge beside a session's own. What starts it is not established. On December 24 at 4:23 PM it merged main into the branches of pull requests 87, 91 and 92 after another merge. Those three new heads had no check at all, so the pass of each no longer covered its last commit
- Severity Medium, priority 2. Status: **Implemented**
- Cause: Not established
- Action: Find the setting, then keep it with a rule or switch it off
- Owner: Coordinating session. Due: 2027-01-04. Blocked by: None
- Expected: No duplicate merges and no surprise pushes. Measured: 15 Linux minutes and 0 USD, read on December 23 when there were 8 runs
- Check: The next branch that falls behind main gets one merge or none. Result: Not checked since Anthony's message. Before it: Read December 23, 2026. At 11:46 PM that day pull request 23 was marked ready for review and Copilot was assigned to it two seconds later, through the project's own account. Neither the coordinating nor the governance session did it. Who or what did is not established
- Outcome: Anthony wrote on December 24, 2026 that Copilot is fixed. Not checked: what was changed is not recorded here, and no branch has been watched since
- Next: After the next merge into main, look at one open branch that fell behind: it gets no merge from Copilot. Then this is Verified. If it gets one, this goes back to waiting for Anthony. Last review: 2026-12-24

## G-16

**The Codex review ran out, and releases were merged without one**

- Found: 2026-12-23. Where: Pull request 9 and every one since 32
- Evidence: 16 of 46 pull requests got a usage-limit notice instead of a review by December 23, every one since 32
- Severity Medium, priority 2. Status: **Awaiting authorization**
- Cause: The review allowance was used up. By what is not established
- Action: Read the diff with another reviewer when the bot is out, and say so in the pull request
- Owner: Anthony. Due: 2027-01-04. Blocked by: None
- Expected: No release without a second look. Measured: 41 of 46 pull requests merged when read at about 11:25 PM
- Check: Each merged pull request shows a finished review or names its reviewer. Result: Comments read December 23, 2026
- Choice: Keep the Codex review bot, add credits, or switch it off? Cost: Credits cost extra (price not checked). The replacement review uses the Claude plan. Recommended: Keep it on without buying credits, and use a Claude review when it is out
- Next: The rule is in AGENTS.md. Anthony decides on the bot. Last review: 2026-12-23

## G-20

**Backups in Drive keep dictated text longer than the app does**

- Found: 2026-12-23. Where: Google Drive, made by the Mac backup job
- Evidence: 22 private copies from October 2 to December 23. The app removes text after 30 days, the backup after about 8 weeks, and older copies are not removed at all
- Severity Medium, priority 2. Status: **Awaiting authorization**
- Cause: The backup rule was set without the app's 30-day rule in view
- Action: Set one limit for this database and remove copies past it
- Owner: Anthony. Due: 2027-01-15. Blocked by: The backup job belongs to another project
- Expected: One honest promise about how long text is kept. Measured: Oldest copy 82 days
- Check: Drive shows only copies inside the limit, and the manual states it. Result: File names and dates read December 23, 2026
- Choice: Keep these backups for 14 days, or accept about 8 weeks and say so in the manual? Cost: No money. A shorter limit means fewer versions to go back to. Recommended: 14 daily copies and no weekly ones
- Next: Anthony picks the limit. The backup project makes the change. Last review: 2026-12-23

## G-21

**Database copies made before each install have no owner and no limit**

- Found: 2026-12-23. Where: ~/.personal-flow/backups and scripts/database-copies.sh
- Evidence: On December 23 there were 8 copies and one folder from November 30. No script made or removed them, and an old copy still held text the app had removed
- Severity Medium, priority 2. Status: **Verified**
- Cause: Each session made one by hand
- Action: The install script copies the library first, checks the copy, and keeps the last two, none older than 30 days. Older ones are erased, not moved to the Trash. A failed copy stops the install
- Owner: Governance thread. Due: 2026-12-30. Blocked by: None
- Expected: Deleted text does not live on in a forgotten copy. Measured: 2 copies left
- Check: After the next Mac install the folder holds its new copy and one older one. Result: December 24, 2026: the real installs of Mac 2.12 and 2.13 each made a copy, and the folder holds those two and nothing older. The November 30 copy and the older ones were erased for good after Anthony said yes. The age limit is applied at an install, not on a clock
- Next: None. Last review: 2026-12-24

## G-22

**A deleted note, snippet or word keeps its text in a hidden marker**

- Found: 2026-12-23. Where: shared/PersonalFlowContracts FlowDatabase
- Evidence: Deleting History blanks the text. Deleting the other five kinds does not, and their markers never expire. Today 1 deleted word is affected
- Severity Medium, priority 2. Status: **Awaiting authorization**
- Cause: Only History got the rule
- Action: Blank the text on deletion and remove markers after 30 days
- Owner: Anthony. Due: 2027-01-15. Blocked by: None
- Expected: Delete means delete on both devices. Measured: 1 marker with text
- Check: A test deletes a note, syncs and finds no text. Result: Counted December 23, 2026
- Choice: Should deleting a note, snippet or word erase its text everywhere? Cost: No money. A deleted note could no longer be recovered. Recommended: Yes
- Next: Anthony says yes, then it is built with a review. Last review: 2026-12-23

## G-23

**The setup code stays on screen until it is closed**

- Found: 2026-12-23. Where: Mac Settings, setup code
- Evidence: No time limit
- Severity Medium, priority 2. Status: **Planned**
- Cause: Not considered when it was built
- Action: Close it after 60 seconds and hide it from screen capture where macOS allows
- Owner: App thread. Due: 2027-01-10. Blocked by: None
- Expected: The code is visible only while it is being scanned. Measured: Not measured yet
- Check: Left open, it closes by itself. Result: Read in the source December 23, 2026
- Next: Hand to the app thread. claude/app-records is merged. Last review: 2026-12-23

## G-24

**One provider's keep-nothing setting was never confirmed**

- Found: 2026-12-23. Where: Groq console
- Evidence: Groq cleaned 79 of 112 texts. Its setting is made in its console, not by the app
- Severity Medium, priority 2. Status: **Awaiting authorization**
- Cause: The setting is outside the app
- Action: Open the console, turn on zero data retention and write down the date
- Owner: Anthony. Due: 2027-01-04. Blocked by: None
- Expected: No provider keeps dictated text longer than it must. Measured: 79 of 112
- Check: This entry holds the date it was seen on. Result: Not checked. Nobody has opened the console
- Choice: Is zero data retention on in the Groq console? Cost: 0 USD. Recommended: Turn it on
- Next: Anthony looks once. Last review: 2026-12-23

## G-25

**Test recordings from August are still on the Mac**

- Found: 2026-12-23. Where: bench and spikes folders, never committed from there
- Evidence: 16 recordings and an 82 MB experiment folder, also in a weekly backup
- Severity Medium, priority 2. Status: **Awaiting authorization**
- Cause: Left from early tests
- Action: Keep one set in Drive for comparing accuracy, or delete all
- Owner: Anthony. Due: 2027-01-15. Blocked by: P-3 could use 8 of them
- Expected: No private audio without a purpose and an end date. Measured: 17 audio files
- Check: The folders are gone, or this entry names the one kept set. Result: Counted, not played
- Choice: Delete the August recordings, or keep 8 of them for the on-device speech test? Cost: No money. Deleted recordings cannot be brought back. Recommended: Keep 8 until the P-3 test, then delete all
- Next: Decide after the accuracy test in P-3 or now. Last review: 2026-12-23

## G-28

**Documents did not match what is installed**

- Found: 2026-12-23. Where: docs/HANDOFF.md, register, manual and backlog
- Evidence: Both installed versions, one decision, one risk and one list were out of date
- Severity Medium, priority 2. Status: **Implemented**
- Cause: Installing came after the merge, with no step that asks for the record
- Action: Correct the table, and let the install script ask for it each time
- Owner: Governance thread. Due: 2027-01-10. Blocked by: None
- Expected: The first page someone opens is right. Measured: 8 corrections on December 23. On December 24 the Mac line was four versions behind again
- Check: The table matches the app's version and the signing receipt. Result: December 25, 2026: the table was compared with the installed Mac app, 2.22 build 37, and with the receipts of both phones, 3.17 build 46, right after the installs
- Next: Do the same after the next release. Last review: 2026-12-25

## G-29

**A session that starts from GitHub could not find the rules**

- Found: 2026-12-23. Where: AGENTS.md and README.md
- Evidence: The only pointer was a path on the Mac
- Severity Medium, priority 2. Status: **Implemented**
- Cause: The rules live in another private repository
- Action: Link the two texts and GOVERNANCE.md
- Owner: Governance thread. Due: 2027-01-04. Blocked by: A cloud session needs access to projects-index
- Expected: Every session starts from the same rules. Measured: Not measured yet
- Check: A new cloud session names both texts and says whether it could open them. Result: Not checked in a cloud session
- Next: Ask the first weekly review to report it. Last review: 2026-12-23

## G-32

**OpenAI's live transcription path stops working on February 26, 2027**

- Found: 2026-12-23. Where: shared/PersonalFlowContracts OpenAIRealtimeStreamer
- Evidence: 616 lines, used only without a Deepgram key. 0 uses since December 12. Anthony decided on December 24, 2026 to remove it, as recommended. Moving to the new model would have cost about 2.8 times more a minute
- Severity Medium, priority 2. Status: **Implemented**
- Cause: OpenAI retires the model
- Action: Remove the path. Without a Deepgram key the saved recording is transcribed instead
- Owner: Refactor thread. Due: 2027-01-15. Blocked by: None
- Expected: 616 fewer lines and nothing to migrate. Measured: 960 lines removed and 156 added in 10 files in pull request 84. 0 uses since December 12
- Check: A dictation without a Deepgram key still returns text. Result: Merged on December 24, 2026 as pull request 84. Tests show that a device with an OpenAI key and no Deepgram key starts no live stream and sends the saved recording as a file, and that every saved model name still works. Not yet tried in an installed app
- Next: After the next install, dictate once on a device without a Deepgram key. Then this is Verified. R-2 closes with the install. Last review: 2026-12-24

## G-34

**No recovery steps, and no restore was ever tried**

- Found: 2026-12-23. Where: docs/RECOVERY.md
- Evidence: No document said how to replace a Mac, a phone, a key or the database. A new Mac has no field for the existing sync key, so without the old keychain the synced copy cannot be read (read in the source, not tried)
- Severity Medium, priority 2. Status: **In progress**
- Cause: Backups were added as jobs, without a procedure
- Action: Write the steps, then rehearse one restore on a copy and compare row counts
- Owner: Coordinating session. Due: 2027-01-23. Blocked by: The rehearsal needs the Mac
- Expected: A lost device costs an hour and no text. Measured: 0 restores tried
- Check: This entry names a backup that opened with matching counts. Result: Not checked. A second reader compared the steps with the source and found a way to lose text, now avoided (D-18). Nobody has followed them
- Next: Ask the backup project to rehearse the Personal Flow set. Last review: 2026-12-23

## G-35

**The app this one replaces may still be paid for**

- Found: 2026-12-23. Where: Wispr Flow
- Evidence: Moved to the Trash with its settings on December 24, 2026 at 8:38 AM. Nobody here can see who moved it. Whether it is still paid for is not known
- Severity Medium, priority 2. Status: **Awaiting authorization**
- Cause: Not established
- Action: Cancel the subscription if there is one
- Owner: Anthony. Due: 2027-01-10. Blocked by: None
- Expected: One less fee, and one less place that keeps dictated text. Measured: 1,457,620 KB
- Check: This entry holds the answer. Result: Size and date only. Its files were not opened
- Choice: Is a Wispr Flow subscription still being paid? Cost: Its fee, if any (not known). Recommended: Cancel it if there is one
- Next: Anthony checks for a subscription. Last review: 2026-12-24

## G-45

**The check for rewriting styles does not see most changed meanings**

- Found: 2026-12-24. Where: StyleGuard.swift and TextPipeline.rewriteSystemPrompt
- Evidence: By decision since December 24, 2026 (C-8). The check looks for an empty or far too long text, numbers, days, links, names, and whether it is about the same thing in the same language. What gets through: a lost or turned “not”, a lost “maybe” or “as far as I know”, a limit that turns (“at least” and “up to”), another unit (“days” and “weeks”), a promise or a condition that goes, a sentence that is left out or added, two names or two amounts that trade places, a request that was carried out in few words, and who does what. The check before it had rules for many of these and still missed some: corrections without a correcting word (“positive, uh, negative”), requests at the end such as “in a table”, and swaps such as “the inspection is Monday and the party is Saturday” the other way round
- Severity Medium, priority 2. Status: **Identified**
- Cause: Words can be counted and a meaning cannot. Rules that tried refused 45 of the 308 rewrites of the fifth measurement, and none of those had changed the meaning
- Action: Prevent it in the instruction to Claude, and measure how often it still happens
- Owner: Styles thread. Due: 2027-01-10. Blocked by: None
- Expected: At most 3 in 100 rewrites over all styles and at most 2 in any one style change the meaning, and none a number, amount, day, name or “not”. Measured: In the sixth measurement 32 of the 411 rewrites that got through had changed the meaning, and the check stopped 1 of 33. 21 of the 32 are requests about the text itself with every fact right (C-9), and the other 11 are 2.7 in 100 (W-11). On the texts of the fifth measurement the small check refuses 0 of 267 good rewrites, 1 of 26 arguable ones, 3 of 15 changed ones and 2 of 36 planted mistakes. Those texts were known while it was written, so this says nothing about new dictations. Of the 308 rewrites 15 had changed the meaning, about 5 in 100, before the instructions were changed. That is over the limit of 3. From Mac 2.14 on it affects whoever chooses Professional, Email or AI prompt on the Mac. Their own words stay in Records. In selected text the light styles that came with the app have the small check today, together with the protection of quotes, code and “not”, and the result is shown before it is used
- Check: scripts/check-styles.sh on new dictations, with every rewrite read by somebody who does not work on the styles. Result: Not fixed
- Next: Change the instructions and measure again (W-11). Over the limit, the second reader is measured (P-7). Do not add word rules. Last review: 2026-12-24

## G-46

**No record says whether the family speech service runs the merged fixes**

- Found: 2026-12-24. Where: family/worker
- Evidence: Fixes to the service were merged on December 23, 2026 (7078e83): every speech service is tried and cleanup has a time limit. Neither the repository nor this register says that they were put online. The code may differ from what runs
- Severity Medium, priority 2. Status: **Identified**
- Cause: Putting the service online is a step by hand, and nothing asks for a record of it
- Action: Compare what runs with main, put it online if it differs, and write down the commit and the date
- Owner: Coordinating session. Due: 2027-01-10. Blocked by: Putting it online needs a person who signs in
- Expected: The record names the commit that is online. Measured: Not measured
- Check: Read the version online and compare it with main. Result: Not checked
- Next: The service answers its version under /health from this change on: 2 means the one with several members. Put it online with Update Service, then add the date to docs/HANDOFF.md. Last review: 2026-12-25

## G-49

**A check that had already failed held a Mac for 20 more minutes**

- Found: 2026-12-24. Where: scripts/verify.sh, run by the Verify workflow
- Evidence: On pull request 95 on December 24, 2026 a test file did not compile. The shared suite reported it 6 minutes into the run, and the run went on for 20 minutes with the iPhone build and the simulator self-test while other pull requests waited for a Mac
- Severity Medium, priority 2. Status: **Verified**
- Cause: Every step ran whatever the steps before it had found
- Action: After a failed Swift suite, leave out the iPhone build and the simulator self-test, and keep the result red
- Owner: Coordinating session. Due: 2027-01-10. Blocked by: None
- Expected: A run whose suites fail ends within minutes and still names every failing test. Measured: 9 minutes 23 seconds on the Mac for a red run, against about 26 for the red run on pull request 95. Measured once
- Check: The length of the next red run whose Swift suite failed. Result: Read from GitHub's job times and the job log on December 24, 2026: in run 51720837960 on pull request 110 (commit cbd275b) one of 470 shared tests failed, the three other suites ran and passed, the log shows SKIP for the iPhone build and for the simulator self-test, and the run ended red. The failing test was a timed one from another change
- Outcome: verify.sh prints SKIP for the iPhone build and the simulator self-test once a Swift suite has failed. All suites still run. A passing run is unchanged
- Next: Nothing. A passing run is unchanged, as the release runs since then show. Last review: 2026-12-24

## G-47

**How the libraries on the devices are protected is not written down**

- Found: 2026-12-24. Where: The apps on the Mac and the iPhone
- Evidence: No document says it, and no decision is recorded. The details are in the private governance notes
- Severity Medium, priority 3. Status: **Identified**
- Cause: It was never part of a privacy decision
- Action: Prepare the choice for Anthony, then write the line for the manual
- Owner: Coordinating session. Due: 2027-01-31. Blocked by: None
- Expected: Anthony has decided, and the manual says it. Measured: Not measured
- Check: The manual says it, and the decision is in this register. Result: Not checked
- Next: Prepare the choice for Anthony. Last review: 2026-12-24

## G-7

**Signing and app identifiers are in the source**

- Found: 2026-12-23. Where: ios/Config and shared source
- Evidence: 1 team id, plus bundle and group names. None is a secret
- Severity Low, priority 3. Status: **Identified**
- Cause: Xcode needs them to sign
- Action: Leave them. Moving them out would break fresh clones and the renewal jobs
- Owner: Coordinating session. Due: 2027-01-23. Blocked by: G-3
- Expected: No change needed. Measured: Not applicable
- Check: Anthony has said whether the name in the bundle ids matters. Result: Read December 23, 2026
- Next: Ask when G-3 is decided. Last review: 2026-12-23

## G-11

**About 8.8 GiB of older leftovers remain on the Mac**

- Found: 2026-12-23. Where: Simulators, old build caches, Codex worktrees and one old experiment folder
- Evidence: On December 23 there were 4 simulators, an 817 MiB build cache last changed August 6, 2 old Xcode build folders, 1 merged Codex worktree and 5 empty folders
- Severity Low, priority 3. Status: **In progress**
- Cause: Made by earlier work with no clean-up step
- Action: Remove the caches, the merged worktree and empty folders. Keep the Duo simulator while Duo work continues
- Owner: Coordinating session. Due: 2027-01-04. Blocked by: None
- Expected: Up to 8.8 GiB back. Measured: 9,211,812 KB before (measured, one day). Not measured again
- Check: The folders are gone and the app still opens. Result: December 23, 2026: both finished Codex worktrees, the August build cache (in the Trash) and 5 empty folders are gone. 18 empty Codex folders and 2 Xcode build folders are still there, one of them from the family renewal
- Next: Decide on the empty Codex folders and the Xcode build folders. The old experiment folder waits with G-25. Last review: 2026-12-23

## G-14

**A family relay still runs on the Mac although the cloud relay replaced it**

- Found: 2026-12-23. Where: Mac job app.personalflow.family.local
- Evidence: Always on, 2.5 MB of memory, no network listener. The setup text calls it the older home mode. The app from 3.17 has no home mode
- Severity Low, priority 3. Status: **Awaiting authorization**
- Cause: Left on when the cloud relay arrived
- Action: Switch the job off and keep the app
- Owner: Anthony. Due: 2027-01-04. Blocked by: None
- Expected: One less job on the Mac. Measured: 2.5 MB
- Check: The job is not in the Mac's list and the family phone still dictates. Result: Seen running December 23, 2026
- Choice: Does the family phone still use home mode, or can the relay be switched off? Cost: No money. It can be switched on again. Recommended: Switch it off
- Next: The app no longer has the home mode, so nothing can use this relay any more. Anthony says whether it may be switched off and removed. Last review: 2026-12-25

## G-26

**The renewal log grows without limit and has no times**

- Found: 2026-12-23. Where: Mac job log, written by a launcher outside this repository
- Evidence: 846,325 bytes, 5,871 lines, 72 of them dated
- Severity Low, priority 3. Status: **Identified**
- Cause: The launcher only appends
- Action: Date each run, keep out what is not needed, and trim it
- Owner: Systems project, which owns the launcher. Due: 2027-01-23. Blocked by: None
- Expected: A failed run can be dated from its own log. Measured: 846 KB
- Check: Each run has a time and the file stays under 300 KB. Result: Counted December 23, 2026
- Next: Hand over to the Systems project. Last review: 2026-12-23

## G-30

**The project directive exists twice, word for word**

- Found: 2026-12-23. Where: docs/intelligence/DIRECTIVE.md and projects-index
- Evidence: 0 different lines after the header
- Severity Low, priority 3. Status: **Awaiting authorization**
- Cause: It was given to two projects on one day
- Action: Keep one and link to it
- Owner: Anthony. Due: 2027-01-23. Blocked by: None
- Expected: One text to change. Measured: About 3,950 words held twice
- Check: Only one copy has section 25. Result: Compared December 23, 2026
- Choice: Which copy of the directive stays? Cost: No money. Recommended: The projects-index copy, with a short link here
- Next: Anthony chooses. Last review: 2026-12-23

## G-36

**Codex keeps its own notes on this project**

- Found: 2026-12-23. Where: Codex memory on the Mac
- Evidence: 95 of 1,349 files mention it. Nobody compared them with this register
- Severity Low, priority 3. Status: **Planned**
- Cause: Each assistant saves what it learns in its own place
- Action: Read them once, correct whichever side is out of date and keep personal detail out
- Owner: Coordinating session. Due: 2027-01-23. Blocked by: Needs the Mac
- Expected: Both assistants work from the same facts. Measured: 95 files
- Check: This entry holds the number of differences found and fixed. Result: Counted, not read
- Next: Do it in the first monthly review, on the Mac. Last review: 2026-12-23

## G-37

**Merged branches stay on GitHub**

- Found: 2026-12-23. Where: GitHub branches
- Evidence: On December 23, 18 of 28 branches belonged to merged pull requests, and pull request 20 had conflicted since December 21
- Severity Low, priority 3. Status: **Verified**
- Cause: Nothing deletes a branch after a merge
- Action: Delete finished branches, and delete each new one when its pull request is merged, with the command in GOVERNANCE.md. No GitHub setting changes
- Owner: Coordinating session. Due: 2027-01-15. Blocked by: None
- Expected: Only live work is listed. Measured: 35 finished branches deleted on December 23, and 5 more after their merges (46 to 49 and 37)
- Check: Only main and open work are listed. Result: December 24, 2026, about 12:25 AM: GitHub lists 3 branches, main and the two that pull request 23 needs. The last commit of each branch deleted on December 23 is written down outside the repository. GitHub's automatic deletion is off
- Next: None. The weekly review counts the branches. Last review: 2026-12-24

## G-38

**Changes rarely stated what they should achieve, and accessibility is not checked**

- Found: 2026-12-23. Where: Register and docs/CHECKLISTS.md
- Evidence: 4 of 55 entries said what would prove them wrong. The release checks had 0 accessibility lines
- Severity Low, priority 3. Status: **Implemented**
- Cause: Most entries were written after the work
- Action: State the expectation on active work, and add one accessibility check to each release
- Owner: Governance thread. Due: 2027-01-23. Blocked by: None
- Expected: Results can be compared with what was hoped. Measured: 2 of 2 active initiatives now state one
- Check: Each active initiative has an expectation, and the next release records the accessibility check. Result: Not checked at a release yet
- Next: Look at both in the first monthly review. Last review: 2026-12-23

## G-39

**Three rare ways a style setting can act differently on a second device**

- Found: 2026-12-23. Where: FlowDatabase.swift, tone_profiles and app choices
- Evidence: Found by reading the code in the review of pull request 39. (1) A cleanup strength set for one Mac's app reaches another Mac with the app choices. (2) A Mac that gets the rewriting styles later counts tones chosen in between as old choices and says once that they now rewrite. (3) Hiding a style also sends its place from this device, which can undo a move made elsewhere just before
- Severity Low, priority 3. Status: **Identified**
- Cause: Place and hiding share one time stamp, and app choices and earlier tones carry no version
- Action: Give place and hiding their own time stamps, and store with a choice whether the style reworded when it was chosen
- Owner: Styles thread. Due: 2027-01-23. Blocked by: None
- Expected: Each change on one device undoes nothing on another. Measured: Not seen in use
- Check: One test for each of the three, with two databases that sync. Result: Not fixed
- Next: Fix (2) before the first style is switched on, the others with the next change to sync. Last review: 2026-12-23

## G-40

**The clean-up helper cannot remove a build folder whose checkout is gone**

- Found: 2026-12-23. Where: scripts/clean-worktree.sh
- Evidence: 1 folder of 143 MiB is left from a worktree that was removed without the helper. The helper lists it and cannot remove it
- Severity Low, priority 3. Status: **Implemented**
- Cause: It finds a build folder through its checkout
- Action: clean-worktree.sh --leftover NUMBER removes a listed folder that belongs to no checkout and that no program is using
- Owner: Governance thread. Due: 2027-01-15. Blocked by: None
- Expected: The weekly list needs no work by hand. Measured: 0 folders without a checkout
- Check: The helper removes such a folder and refuses one that is in use. Result: A test covers a folder in use, one with a checkout and one without. Not used for real yet, because the one folder it was for is already gone
- Next: Use it the next time the list shows a folder without a checkout. Last review: 2026-12-23

## G-41

**A recording that waits for Retry during the update to styles can lose its cleanup strength**

- Found: 2026-12-23. Where: FlowDatabase.swift, releaseWaitingRecordings
- Evidence: Reproduced in the same review. With a tone picked by hand and an app on Verbatim, Retry sends the words for cleanup. With Light or Concise it leaves out that instruction
- Severity Low, priority 3. Status: **Implemented**
- Cause: Only the strength for all apps is read, and only Verbatim is carried over
- Action: Read the strength of the recording’s app and store the style that combines both
- Owner: Coordinating session. Due: 2027-01-23. Blocked by: None
- Expected: Retry writes such a recording as the last version would have. Measured: The Mac took this step with 2.9, before the fix. The iPhone takes it with 3.9, which has the fix
- Check: A test with an app’s own Verbatim, Light and Concise. Result: December 24, 2026: a test with Verbatim, Light, Concise and no strength for the app, and with Concise for all apps, failed before the change and passes now. Only recordings on the device itself are changed, and a style deleted on the other device stays deleted. A second reader found both of these points. The tests use the Mac's settings, not a real iPhone
- Next: iPhone 3.9 build 38 with the fix is installed since December 24, 2026. Look at one real Retry of a recording that waited through the update. Last review: 2026-12-24

## G-42

**A device on the last version lists styles it does not know as tones**

- Found: 2026-12-23. Where: EncryptedGistSync.swift and seedDefaultsIfNeeded
- Evidence: Reproduced in the same review. An iPhone that is not updated lists the Mac’s own transforms and kept strengths under Tones. A Mac that goes back lists 18 tones instead of 6, two of them renamed, and sends them on
- Severity Low, priority 3. Status: **Closed**
- Cause: New kinds of style share the tone list that the last version reads
- Action: Send styles for selected text and kept strengths in a field of their own, and store a built-in style only once it is changed
- Owner: Styles thread. Due: 2027-01-23. Blocked by: None
- Expected: The last version shows the tones it had. Measured: No text or setting is lost, and the old keyboard offers only its six tones. A shipped transform that was deleted no longer arrives
- Check: Export from this version, import with the last one, and compare its tone list. Result: Not fixed. The installed versions were read from docs/HANDOFF.md on December 24, 2026
- Outcome: Never fixed in code. It no longer applies: Mac 2.15 and iPhone 3.10 are installed (docs/HANDOFF.md, December 24, 2026), both later than the last versions that read styles as tones. It applies again only if a device goes back to such a version
- Next: Look again only if going back to a version before styles is ever used. Last review: 2026-12-23

## G-43

**Two differences from before styles are meant**

- Found: 2026-12-23. Where: DictationCoordinator.swift and docs/WRITING-AND-MEETINGS.md
- Evidence: Found in the same review. (1) A style picked by name replaces Light, Concise and Verbatim, where a tone used to be combined with them. (2) A keyboard recording found after a crash waits for Retry when the keyboard and Quick Note use different styles
- Severity Low, priority 3. Status: **Closed**
- Cause: One style now stands for tone and strength together, and a found recording does not say whether it was a note or a dictation
- Action: None. The manual says both
- Owner: Styles thread. Due: 2027-01-23. Blocked by: None
- Expected: Nobody is surprised by either. Measured: Reproduced, both light cleanup
- Check: The manual names both. Result: Read in the manual on December 23, 2026
- Outcome: Kept as designed. The manual says both
- Next: None. Last review: 2026-12-23

## G-44

**“May expand text” switched off on a shipped transform is on again after the update to styles**

- Found: 2026-12-23. Where: CleanupStyle.swift, ToneProfile(adopting:)
- Evidence: Reproduced for Prompt engineer, Create a plan, Extract tasks and Structured prompt in the review of pull request 39. The request is the same, and a result four times as long is accepted
- Severity Low, priority 3. Status: **Identified**
- Cause: The built-in freedom of these four is used when the switch is off
- Action: Store the switched-off transform as one that may reword and not add
- Owner: Styles thread. Due: 2027-01-23. Blocked by: None
- Expected: The switch keeps its value through the update. Measured: 4 of 4 transforms affected. The result is still shown before it replaces anything
- Check: One test for each of the four with the switch off. Result: Not fixed
- Next: Fix it with the next change to styles. Last review: 2026-12-23

## G-50

**Records were not updated in the same pull request, and nothing noticed**

- Found: 2026-12-24. Where: AGENTS.md, After, step 2, and the Quick checks
- Evidence: Pull requests 75 and 83 changed no document and no register entry, and 84 only the user manual (audit finding DOC-8). The documents were out of date within hours, and pull request 96 had to catch up
- Severity Low, priority 3. Status: **Implemented**
- Cause: The rule was written down and nothing looked
- Action: Let the quick check write a reminder into the run's summary, never a failure, and add no new written rule
- Owner: Coordinating session. Due: 2027-01-23. Blocked by: None
- Expected: A pull request that removes files or changes the checks and touches nothing under docs shows one line of reminder. Measured: Not yet seen on GitHub
- Check: Whether the next such pull request shows the line, and whether records then follow. Result: Not checked yet
- Outcome: scripts/ci_scope.py has a reminder mode with tests, and the Quick checks call it for pull requests
- Next: Look at the summaries of the next pull requests that remove something. Last review: 2026-12-24
