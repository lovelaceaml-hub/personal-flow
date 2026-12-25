#!/usr/bin/env python3
"""Decide whether the Verify workflow needs the paid Mac runner. Prints true or false.

  files      read changed paths from standard input. False only when every path is one the Mac check cannot test
  simulator  read changed paths from standard input. True when one can change what the simulator self-test sees
  runs       read "status conclusion" of this commit's Mac checks. False only when one passed

Anything unclear means true, so a mistake costs minutes and never skips a test.

One more mode prints a sentence, or nothing, and never fails a check:

  reminder   read "git diff --name-status" lines. A note when files were removed or the checks changed
             and nothing under docs did
"""
import sys

# The quick checks on Linux cover all of these. Notices and fixtures inside ios, shared and bench are
# compared or read by the Mac check, so only the top level counts for loose documents.
FOLDERS = ("docs/", "spikes/")
FILES = {".gitignore", ".github/dependabot.yml", "scripts/project_intelligence.py",
         "scripts/tests/test_project_intelligence.py"}


def needs_mac_for_files(paths):
    paths = [path for path in paths if path]
    return not paths or not all(
        path.startswith(FOLDERS) or path in FILES or ("/" not in path and path.endswith(".md")) for path in paths)


# The simulator self-test runs the real keyboard, the recorder and a dictation through the shared package.
# Unit tests on the Mac leave most of the keyboard's view code out, and a renewal takes main to the phone
# within days, so a change to the iPhone code or to the shared package must pass it before it is merged.
# It adds 15 to 20 Mac minutes.
SIMULATOR_FOLDERS = ("ios/", "shared/")
SIMULATOR_FILES = {"ios", "shared", ".github/workflows/verify.yml", "scripts/verify.sh", "scripts/swift-scratch.sh",
                   "scripts/ci_scope.py"}


def needs_simulator_for_files(paths):
    # Git puts a path with unusual characters in quotes. Read it as the path it is, so it cannot hide.
    paths = [path.lstrip('"') for path in paths if path]
    return not paths or any(path.startswith(SIMULATOR_FOLDERS) or path in SIMULATOR_FILES for path in paths)


def needs_mac_for_runs(lines):
    # A skipped check is "completed skipped", so a draft or a docs change never counts as tested.
    seen = {line.strip() for line in lines}
    return "completed success" not in seen


CHECK_FILES = {"scripts/verify.sh", "scripts/ci_scope.py"}


def records_reminder(lines):
    """Three merges on December 24, 2026 removed features and left the documents and the register as they were."""
    # A renamed file comes as "R100", the old path and the new one. It is moved, not removed.
    changes = [(fields[0], [path.lstrip('"') for path in fields[1:]])
               for fields in (line.split("\t") for line in lines) if len(fields) > 1]
    paths = [path for _, group in changes for path in group]
    if any(path.startswith("docs/") for path in paths):
        return ""
    removed = [group[0] for status, group in changes if status.startswith("D")]
    checks = [path for path in paths if path.startswith(".github/") or path in CHECK_FILES]
    if not removed and not checks:
        return ""
    what = " and ".join(part for part in (f"removes {len(removed)} file{'s' * (len(removed) != 1)}" if removed else "",
                                          "changes the checks" if checks else "") if part)
    return (f"Reminder, not a failure: this change {what}, and nothing under docs changed. AGENTS.md asks for the "
            "register entry in the same pull request, and for a search of the documents when something is removed.")


if __name__ == "__main__":
    modes = {"files": needs_mac_for_files, "simulator": needs_simulator_for_files, "runs": needs_mac_for_runs}
    if len(sys.argv) == 2 and sys.argv[1] == "reminder":
        note = records_reminder(sys.stdin.read().splitlines())
        if note:
            print(note)
        sys.exit(0)
    if len(sys.argv) != 2 or sys.argv[1] not in modes:
        sys.exit(__doc__)
    answer = modes[sys.argv[1]](sys.stdin.read().splitlines())
    print("true" if answer else "false")
