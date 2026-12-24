#!/usr/bin/env python3
"""Decide whether the Verify workflow needs the paid Mac runner. Prints true or false.

  files      read changed paths from standard input. False only when every path is one the Mac check cannot test
  simulator  read changed paths from standard input. True when one can change what the simulator self-test sees
  runs       read "status conclusion" of this commit's Mac checks. False only when one passed

Anything unclear means true, so a mistake costs minutes and never skips a test.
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


if __name__ == "__main__":
    modes = {"files": needs_mac_for_files, "simulator": needs_simulator_for_files, "runs": needs_mac_for_runs}
    if len(sys.argv) != 2 or sys.argv[1] not in modes:
        sys.exit(__doc__)
    answer = modes[sys.argv[1]](sys.stdin.read().splitlines())
    print("true" if answer else "false")
