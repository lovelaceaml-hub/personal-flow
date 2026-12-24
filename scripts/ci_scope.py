#!/usr/bin/env python3
"""Decide whether the Verify workflow needs the paid Mac runner. Prints true or false.

  files  read changed paths from standard input. False only when every path is one the Mac check cannot test
  runs   read "status conclusion" of this commit's Mac checks. False only when one passed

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


def needs_mac_for_runs(lines):
    # A skipped check is "completed skipped", so a draft or a docs change never counts as tested.
    seen = {line.strip() for line in lines}
    return "completed success" not in seen


if __name__ == "__main__":
    if sys.argv[1:] not in (["files"], ["runs"]):
        sys.exit(__doc__)
    lines = sys.stdin.read().splitlines()
    answer = needs_mac_for_files(lines) if sys.argv[1] == "files" else needs_mac_for_runs(lines)
    print("true" if answer else "false")
