# Personal Flow iPhone design review

Version `pf-ios-20261216-r1` is a private, fictional-data design review. Flow Wave is the leading direction requested for the prototype. Flow Wave, Voice Deck, keyboard settings, app settings and the app icon await Anthony’s review. Design feedback applies to the displayed version. It does not authorize a release.

## Open the board on the Mac

From the checkout root, choose a private directory outside the checkout. Use a new directory for testing to keep synthetic QA decisions out of the actual review.

```sh
review_store="/path/to/private/feedback-folder"
mkdir -p -m 700 "$review_store"
python3 -B docs/design/review/preview.py "$review_store" --port 0
```

Open the exact `http://127.0.0.1:…/` address printed by the process. The port identifies the browser’s local cache. Reuse a fixed port if you want the same browser cache after restarting. The saved server record belongs to the folder and version and survives changing ports. Keep the terminal process running while reviewing. The server serves a fixed file allowlist on IPv4 loopback and checks the expected Host and Origin, same-origin request metadata when present, and a write header. Any person or program using the Mac and able to access its localhost may reach the review. Store the record in a folder only your account can read. Stop the server when the review is finished.

In **Feedback**, select a checklist item, inspect it, and choose **Approve & next**, **Request adjustment**, or **Skip**. Reopen a saved item to revisit it. **Undo change** restores the previous decision from this browser session. **Read saved feedback** reads the persisted record back to the board. A brief Mac outage leaves browser changes pending. Read back again to retry. When the server returns a newer revision, the board displays a choice between loading it and replacing it with this tab’s complete copy. Export either copy first if you need to retain both. A JSON export includes the tab’s current decisions and any unsubmitted draft on the active item.

Direct readback, using the exact same private directory:

```sh
python3 -B docs/design/review/preview.py "$review_store" --read
```

## Build the offline review for Drive

1. Put the team’s synthetic simulator PNGs in [evidence/](evidence/), then open **Before & after** and verify the matches and labels. See the [capture names](evidence/README.md).
2. Export to a fresh temporary HTML path, outside the review source folder:

   ```sh
   python3 -B docs/design/review/export.py "/path/to/temp/Personal Flow iPhone Design Review 2026.html"
   ```

3. Check the embed count in the terminal and open the resulting file in a browser. Missing files display **Capture pending**. The export embeds CSS, JS, and each available capture. It works locally without a server or any external connection.
4. Upload the verified HTML to the existing private Drive project folder. Download and open the file in a browser for the interactive review. Drive’s built-in HTML preview may render a static view. Feedback remains in the browser’s local storage for that file when permitted. Moving the HTML or opening it in another browser may change the storage area. Export JSON to retain or share the decisions privately. The HTML export contains no feedback.

## Design record

The baseline graphs and default values come from the keyboard extension, companion Settings view and shared configuration. The clickable settings and recording controls follow native revision `72708b0`. Native captures are identified by source in the coordinator’s comparison record. The source of the **before** mock behavior is the code, with runtime confirmation reserved for the simulator/device comparison. The two microphone examples demonstrate experience with and without live partials. They do not assign a cause to either iPhone. The proposals use synthetic content, native system typography and locally drawn marks. Apple’s guidance informed targets and the keyboard structure. Wispr’s first-party setup guide informed the standalone mic-check and retry examples. [Apple accessibility guidance](https://developer.apple.com/design/human-interface-guidelines/accessibility) · [Apple custom keyboards](https://developer.apple.com/documentation/uikit/creating-a-custom-keyboard) · [Wispr iPhone setup guide](https://docs.wisprflow.ai/articles/7453988911-set-up-the-flow-keyboard-on-iphone)

| Item ID | Review target | Initial status |
| --- | --- | --- |
| `direction` | App, keyboard, and mic language | Pending |
| `mic` | Idle waveform, listening, batch, insertion, and recovery | Pending |
| `keyboard` | Gear, common controls, subpages, and privacy | Pending |
| `app` | Practice, microphone check, dictation, setup, and sync | Pending |
| `icon` | App icon as seen in captured system surfaces | Pending |

Flow Wave centers readable live words, retains the neutral keybed and keeps the writing tone beside a two-by-two grid for Typing, Swipe, Privacy and Layout. Its system type and soft grouped rows keep advanced controls discoverable in smaller screens. Voice Deck uses a wide signature key, a flat two-position keyboard-settings structure, and a denser category index in the app. Its indigo ink, uppercase group headers and left rule create a recognizable silhouette at a small size. Both avoid keyboard branding, a permanent voice overlay, and decorative status color.

Browser controls are simulations. They model the routes, defaults and representative result states. They use no microphone, camera, network service, credentials, actual swipe recognition or provider decisions. Native Dynamic Type, VoiceOver, keyboard switching, typing accuracy and installation remain separate validation steps.
