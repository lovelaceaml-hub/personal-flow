# Personal Flow Desk

Anthony's one private app for this project: where the work is seen, answered and shaped. It is a private Claude artifact that installs as a Mac app. This folder holds its source, code and docs only. Its data lives in the artifact's own private database, never in this public repository. The link is in Anthony's Claude artifacts and in the project's memory.

- [The jobs that keep it fresh, word for word](RUNS.md)
- [What was checked, and how](CHECKED.md)

## The screens

| Group | Screen | What it answers |
| --- | --- | --- |
| Today | Today | What to work first, in order, with the reason and the weight |
| Today | Waiting on you | Everything that needs a yes (D), an answer (Q), a step (R) or a look (S). First five on top, then all the rest |
| Work | The work | Every tracked item, sorted, filtered, in saved views |
| Work | Reminders | Reminders, follow-ups and trackers Anthony sets up |
| Watch | Watch | Deadlines, problems and things going stale, each with the day it turns bad, and what runs by itself |
| Watch | Activity | A live feed: doing, done, received, changed, corrected |
| Results | Results, Reports, Cost | Output, scorecard, who did what, daily and weekly reports, spending |
| Plan | Plan and ideas | Next steps, suggestions, and what was not checked and why |
| Studio | Workbench | The product's parts from the source, real pictures of its screens, an inspector, drafts and an assistant |
| Studio | Versions | Live, code, preview and draft, always marked. Save, name, compare and restore drafts |

## One record, one writer for each part

| Collection | Holds | Written by |
| --- | --- | --- |
| `record` | `register`, `github`, `archive` (only after the repository was replaced), `product`, `jobs`, `measures`, `studio`, `previews`, `plan`, `meta` | Claude runs |
| `waiting` | One document per number: D, Q, R, S | Claude runs and threads |
| `builds` | What a building thread last said about a request, and requests Claude suggested | Claude runs and threads |
| `reports` | Daily and weekly reports | Claude runs |
| `activity` | Lines of the feed. Only ever added | Runs, threads and the app |
| `locks` | Short leases that keep two windows from saving over each other. No content | The app |
| `answers`, `notes`, `reminders`, `views`, `settings`, `quiet`, `holds`, `changes`, `versions`, `drafts`, `usage` | Anthony's own things | Only the app, from Anthony's own press or typing |

The register in `docs/intelligence/register.jsonl` stays the record of the work. The app reads a copy and never writes to it. A run must never write, clear or rewrite one of Anthony's collections. An update of the page does not touch the database at all.

Saves: the database has no transactions, so the last write wins. The app takes a short lease, reads what is stored now, lays the change over it and writes. Notes and drafts are one document each. A deleted reminder keeps its document, so its number is never used again. A save that fails is taken back, stays listed at the top of the screen, and can be tried again.

An answer stores exactly what was on the screen (`shown`). It counts only while the item still says that. If the facts, the cost or the commit change, the app asks again and shows the old answer beside it.

`app/js/rules.js` is the only place that counts, orders, or decides what a yes covers. Screens show what it returns. A number that is wrong is wrong in one place.

### Numbers

D, Q, R, S and B numbers are never reused. Take the next free one after reading every document of the collection, closed ones included. A register entry has a dash (`D-7`, `R-1`) and is a different series. Where a number stands alone, write its kind in front: Decision D8, Defect D-8. If Anthony types "D-8 yes", ask which one: it is never a yes. `links` ties an item to its register entry, and Watch then shows the matter once, unless the entry has the sooner date. The `waiting` collection is the list of record for D, Q, R and S.

### Documents a run writes

- `waiting/D7`: `id`, `kind`, `title`, `severity`, `facts`, `cost`, `recommend`, `since`, and when true `by` with `byWhy`, `worth`, `assume` (Q), `where` and `unblocks` (R), `links` (register entries), `money`, `build` with `tip` (a release decision), `closed: {at, how}`.
- `said: {value, words, at, how, shown}` on a waiting item is an answer Anthony gave in a chat, written only by the thread it was said to: the exact words, the moment, what they were answering, and `R.shownOf(item)` from `rules.js`. The item then shows as answered and planned, with `next` as the plan. If the question changes, it asks again. A scheduled run never writes it, and it never releases a build.
- `builds/B1`: `id`, `status` (one of the nine words), `at`, `session`, `sessionTitle`, `branch`, `pr`, `tip`, `checks`, `tried`, `pics`, `note`, `next`, `closed`, and `request` when Claude suggested it.
- `activity/<id>`: one line, or `rows` with many. Each has `id`, `at` (UTC), `who`, `kind`, `what`, and `ref` or `link`.

## The loop

1. Anthony marks changes in the Workbench and asks for them to be built. That makes a tracked item, B and a number, with the before, the after and the files it touches. A Claude thread can suggest one the same way.
2. A run or thread writes `builds/B…` with `In progress`, its own name and the time. The app calls it running only while a named thread was heard from in the last 6 hours.
3. The change is made on a branch and opened as a pull request. GitHub's check builds and tests it. Nothing installed changes.
4. When the check passes, the thread writes `Awaiting authorization` with the commit in `tip`, and adds a D item with `build` and the same `tip`.
5. Anthony says yes or no in the app. A yes is stored with the commit it was given for. If the builder's note or the pull request, as last read, ends at another commit, the app says that the yes no longer covers it.
6. A thread on the Mac reads the yes. **First it compares the commit in the answer (`forTip`) with where the pull request ends at that moment**, for example with `gh pr view NUMBER --json headRefOid`. If they differ, nothing is released: other tools can push into a branch by themselves (G-15). It writes the new commit into `builds` and asks again. If they are the same, it merges that exact commit with `gh pr merge NUMBER --merge --match-head-commit COMMIT` and releases by [the release checklist](../CHECKLISTS.md), looks at the real result, then writes `Implemented` or `Verified`, closes the D item and adds an Activity line.

The app itself cannot merge, release, delete, send or buy anything. It asks for no file access and runs no commands.

## What Studio can and cannot do

Personal Flow is a native iPhone and Mac app. A web page cannot run one inside itself, and there is no signed-in web version to open. So Studio shows:

- the map of the product, read from the Swift source by `tools/pf_record.py`. New views appear after the next refresh;
- real pictures, from the simulator and from GitHub's check, each with its build, its day and whether that code is live;
- the real values in a view's source, and controls to say what should change.

It cannot run the app, change a setting in it, or show a change before it is built. Every change to a native app needs code, so each one becomes a build request. There are no tablet, TV or family phone pictures, and the screens say so.

## Change the app

1. Edit the files in `app/`. Plain HTML, CSS and scripts. There is no build step.
2. Run the tests:

   ```bash
   node --test docs/project-app/tests/rules.test.js docs/project-app/tests/store.test.js
   ```

   ```bash
   node docs/project-app/tests/break-rules.mjs
   ```

   ```bash
   python3 -m unittest docs/project-app/tests/test_pf_record.py
   ```

3. Open it in a browser with the test harness, using documents from a folder outside the repository, and run `await pressAll()` and `await pressPanels()` in the page:

   ```bash
   python3 docs/project-app/tests/dev/dev_server.py --data FOLDER
   ```

4. Add a line to `PF.CHANGES` in `app/js/screens-more.js`.
5. Publish the files of `app/` to the same artifact with `publish_files`, giving the live version. Group page changes: each new version makes the Mac app ask for its permissions again. Figures never need a new version.

Pictures: list them in a file outside the repository, prepare them with `tools/pf_pictures.py`, upload them as the artifact's assets, and write `record/previews`. Only pictures with made-up words in them. Give each one the `commit` it was made from and the `files` it shows. The Mac and the iPhone are installed on different days, so a picture is compared with the commit of its own app: the iPhone's comes from the signing file, the Mac's from “Installed from” in the table of [HANDOFF.md](../HANDOFF.md#installed). A picture made from older code is marked Earlier by itself. When a screen is replaced, write why in the picture's `gone`, for example "Replaced in 3.8 by the new layout". It then shows only under Old screens.

## Rules a test guards

Each is broken on purpose by `tests/break-rules.mjs`, which fails if no test notices: only Anthony's own words are a yes, silence is pending, a yes covers only the words and the exact build that were shown, two windows never take one number or save over each other, saved is said only when it is, no list is cut short, a close deadline cannot be put to sleep, a source that was not read is never zero, every figure says its day, no up or down from figures that are behind, numbers are never reused, made is not verified, nothing shows as running without a named thread, and the app writes only its own collections.
