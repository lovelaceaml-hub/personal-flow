# Quick edits, keyboard revision 1

The build 25 keyboard left the middle of the top row empty when a message was selected. Revision 1 uses that space for Clean up and Format, keeping the gear, microphone and key positions. The approved interaction on December 17, 2026 applies short edits immediately, provides Undo and previews longer changes.

Open [the interactive example](preview.html) with the fictional draft. Compare [the previous toolbar](before.png) and [the editing toolbar](after.png). Its buttons illustrate the flow. Only the native keyboard reads or changes a real field.

Check both color schemes and narrow phone sizes. With text selected, try a cleanup, Undo, each list style and a long paragraph. Switch fields during preview. The previous text must stay unchanged. Review the simulator images for selection, formatting and preview alongside that exercise.

## Mounted keyboard

The native simulator used a temporary text field and fictional content. See the [selection toolbar](quick-edit.png), [format choices](format.png) and [long-edit preview](edit-preview.png). The test also changes the selection between choosing a format and applying it, then checks that the new text is untouched.

## Performance checks

Run `python3 scripts/benchmark-typing.py` from the repository. Pass `3d6e482` as the optional argument for the build 25 baseline. The runner compiles the Swift engines in release mode with an isolated temporary resource directory. It uses only bundled and synthetic data. Each timing has 50 warm-up operations followed by 1,200 measured operations.

Two runs on the same Mac produced these median ranges, in microseconds.

| Local operation | Build 25 | Build 26 |
| --- | ---: | ---: |
| Rank a correction | 168–183 | 112–119 |
| Look up predictions with 256 dictionary entries | 785–893 | 56–80 |
| Update in-memory learning | 664–785 | 8–9 |

The correction sweep included 989 generated one-word mutations and 490 missing-space pairs. Both revisions made 1,411 correct automatic replacements, offered 63 more as choices and left five unchanged. There were no incorrect automatic replacements in this set. The generator skips existing dictionary words. This benchmark excludes app rendering, system spell checking, disk writes and input latency on a physical phone.
