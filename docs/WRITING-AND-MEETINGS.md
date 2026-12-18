# Writing, recovery and meeting notes

Applies to the 2.2 Mac and 3.1 iPhone release candidates. The [offline design preview](design/six-phases/README.md) uses sample data. The native apps use the controls below.

## Dictation and writing

- Use the dictation hotkey on Mac or the waveform on the keyboard. Smart Auto controls writing tone. Cleanup separately controls how far the transcription can be edited. Automatic keeps the earlier behavior. Verbatim returns the speech recognizer’s text without snippet expansion or polishing. Light and Concise request progressively more editing when the chosen provider can polish. Check the original before relying on a date, price or instruction.
- On Mac, open **Writing & Transforms**. Choose an app or keep the global default. The optional prompt setting applies to an explicit “structure prompt” prefix followed by a colon. The selection shortcut starts disabled. If another app has claimed a shortcut, use the menu action or choose a different shortcut. Compare the proposed text before applying. Return to the same selection before replacing it.
- On iPhone, use **Settings** for writing choices or open the keyboard gear. The keyboard transform panel works with selected text or the last available dictation. It requires a usable provider and access to the same insertion point. Private typing and secure fields disable this action. History edits can be saved separately as notes.
- Keep provider credentials in the system credential store. Live captions need a streaming provider. Private Typing pauses keyboard personalization. It does not change how the configured speech service handles audio.

### Smart formatting and lists

Dictation on Mac and iPhone can turn spoken structure into plain text. Enable **Smart formatting and lists** in writing settings or **Smart dictation formatting** on the keyboard. Existing writing profiles default to on. Verbatim keeps the original transcription.

- Say “Shopping list colon apples comma pears comma and milk” for a titled list.
- Say “First, pack the bags. Second, check the tickets.” for numbered steps.
- Say “Checklist item call Sam. Checklist item buy milk.” for a checklist.
- Use “new line” and “new paragraph” to choose where the text breaks.

Formatting runs locally after transcription. A structured result skips the extra polishing request. Review the output before sending. Ambiguous prose, addresses and quoted text may stay unchanged. The feature uses the selected speech service and does not require another provider.

## Recover text

Look in **History** when a paste fails. Check the original and delivered text before copying or retrying. A recording must be available to retry transcription. If the selection, field or application has changed, Personal Flow may leave the text available for manual use. A status indicating uncertain insertion means the receiving application should be checked before another paste.

## Dictionary and snippets

A vocabulary entry protects a spelling. A snippet expands an intentional phrase. Keep each person's library separate. Encrypted library sync operates only on devices configured for the same vault. Family speech access is independent.

- Search, edit or star entries in **Snippets**. Mark sensitive expansions to mask list previews. This is a display setting. Treat expanded text, clipboard contents, synced data and the receiving app as separate privacy decisions.
- The iPhone keyboard can expand a single token, such as `;agenda`, followed by a space. Enable typed expansion deliberately. Use Undo to restore the literal. The prefix does not turn a normal single letter into a shortcut.
- Paste CSV with `trigger,expansion` headers. Quoted fields can include commas and line breaks. Review existing and repeated triggers before importing. If the library changed during review, refresh the preview before trying again.

## Insights

Use **Insights** on Mac or **Home > Writing insights** on iPhone. The selected period covers retained history. Devices with different retained history may show different totals. The time estimate compares timed dictations with your chosen typing rate. Speech speed uses measured durations and is unavailable without timed words. Saved notes and Mac voice edits are separate from delivered dictations. Processing time excludes the receiving application.

## Meetings

1. Open **Meetings** in the Hub, or **Home > Meetings** on iPhone. Keep Quick Notes for personal memos. On Mac, optionally enable the calendar connection and opt into notices. Opening an upcoming event does not start recording.
2. Obtain everyone's agreement before recording. Name the meeting and check the source. iPhone captures its microphone. On Mac, optional system audio can include other audio playing on the computer. Use headphones and close unrelated audio sources. Source labels distinguish microphone and system inputs, not identified individuals.
3. Start, pause and stop explicitly. Transcription uses the configured provider and may incur usage fees. If a recording fails, reopen the capture sheet to recover or discard available chunks. Keep the app and its storage intact. Successful transcription removes the working audio. The transcript is the retained meeting record.
4. Search locally or use **Ask** for matching passages and time references. Review decisions and actions against the transcript. Optional AI requests require a separate action and may send transcript excerpts to a configured provider. Incomplete evidence or provider failure can return local results instead.
5. Meeting archives are local and separate from the synchronized personal library. There is no automatic upload to a team account. [Connections and MCP](MEETING-CONNECTIONS.md) covers read-only local access to explicitly shared transcript copies. Revoking a share cannot remove copies a client already received.

## Test without live services

Run `bash scripts/verify.sh` on an Apple runner. The release workflow additionally supports an iPhone Duo simulator. Its keyboard and audio smoke checks use a generated tone, a synthetic text field and a read-only test vault. The Mac debug executable accepts `--pf-preview-hub EXISTING_OUTPUT_DIRECTORY` to render sample screens. Use an empty directory. The preview does not start the normal application controller. Never supply personal data to fixtures or include actual device identifiers, transcripts or credential material in public artifacts.

The release workflow packages the Mac application binary and MCP helper together and the unsigned iPhone bundle separately. Verify the source revision and digests for both. Signing and installing are independent of packaging. For a local Mac build from verified cloud artifacts, provide the two executable paths and their hashes through `PF_MAC_EXECUTABLE`, `PF_MAC_SHA256`, `PF_MCP_EXECUTABLE` and `PF_MCP_SHA256` and run `bash scripts/build-macapp.sh --build-only` before installing.
