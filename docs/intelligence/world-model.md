# Project map

How Personal Flow works, what it depends on, and where it can break. Update it in the same change that alters a part or a link.

## From speech to text

```mermaid
flowchart LR
  Mac["Mac hotkey"] --> Audio
  Key["iPhone keyboard"] --> Audio
  Note["Quick Note"] --> Audio
  Audio["Audio saved on the device"] --> Live["Live transcription<br/>Deepgram only"]
  Audio --> File["Saved audio<br/>Groq, OpenAI, Deepgram"]
  Live --> Clean["Snippets, words, cleanup style<br/>Light: Groq, Claude, OpenAI<br/>Rewriting styles: Claude only"]
  File --> Clean
  Clean --> Guard["Meaning checks"]
  Guard --> Land["Paste or insert"]
  Guard --> History["History, 30 days"]
  Land -. "not recorded today" .-> Ledger["Measurements (W-4)"]
  History --> Sync["Encrypted sync"]
```

## Who owns what

| Part | Owner | It must never |
| --- | --- | --- |
| Capture, providers, storage, sync | `shared/PersonalFlowContracts` | Send audio before it is saved |
| Keyboard | `ios/KeyboardCore` | Store typed text or swipe traces |
| iPhone app | `ios/AppCore` | Move a control because of learning |
| Mac app and Hub | `mac-app` | Paste into a secure field |
| Family phones | `family/worker`, `FamilyConnection` in the shared package and `scripts/add-family-phone.sh` | Hold a key of the owner, or join the owner's vault |
| Personal Flow Desk, the private app for this project | `docs/project-app` | Hold dictated text, or record an answer Anthony did not give |
| Building, signing, renewal | `scripts` | Put an older app on the phone |
| Checks before a merge | `verify.yml` and `ci_scope.py` | Skip the Mac check for a file it does not know |

## What it depends on

| Dependency | If it fails | Protection today |
| --- | --- | --- |
| Apple free signing, 7 days | App and keyboard stop opening | Renewed about every other day, with two tries a day |
| Deepgram, OpenAI, Groq, Anthropic | Slower or uncleaned text | Backup order, Retry in Records |
| GitHub Gist | Devices drift apart | Each device keeps its own copy |
| The Mac being awake | The phone's app is not renewed | None beyond a Mac notice |

## Loops worth knowing

- A service that goes silent gets a share of the time and is asked after the others for a few minutes (D-7). A rewriting style can only be written by Claude, so after a failure it is passed over for a minute and light cleanup steps in.
- More history makes each sync bigger. Dictations in a row share a sync, and deletions and edits do not wait (D-8).
- Corrections teach words, and words improve recognition. Nobody can see yet whether a word helps, because hits are not counted (W-4).
- Installing before merging undoes itself at the next renewal (L-3).

## What we cannot see yet

Whether text landed, whether it was edited, and which provider failed first. Waiting times are stored for each dictation, but the apps show only the average, not the slowest. W-4 exists to answer those.
