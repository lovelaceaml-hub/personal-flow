"""Decisions resign-iphone.sh makes about receipts, builds and failure causes.

Usage: iphone_signing.py hours RECEIPT
       iphone_signing.py expiry RECEIPT NEW_EXPIRY
       iphone_signing.py newest-build RECEIPT [APPS_JSON BUNDLE]
       iphone_signing.py build-failure LOG
       iphone_signing.py install-failure LOG
"""
import json
import re
import sys
from datetime import datetime, timezone
from pathlib import Path

# A compiler error names a file and line. It wins over any signing word in its text.
COMPILER = re.compile(r"\.(swift|h|m|mm|c):\d+(:\d+)?: (fatal )?error:")
FAILED = re.compile(r"error:|errSec|Command CodeSign failed")
SIGNING = re.compile(
    r"provisioning|\bno profiles?\b|\baccounts?\b|\bsigning\b|certificate|codesign|errSec|keychain"
    r"|\bapp ids?\b|bundle identifier|communication with apple|session has expired", re.I)
LOCKED = re.compile(r"\blocked\b|DeviceLocked|\bunlock|passcode", re.I)
REJECTED = re.compile(r"provisioning|\bprofiles?\b|signature|verification ?failed|could not be verified|0xe8008", re.I)
AWAY = re.compile(r"connect|unavailable|unreachable|timed? ?out|tunnel", re.I)


def receipt(path):
    try:
        state = json.loads(Path(path).read_text())
    except (OSError, ValueError):
        return {}
    return state if isinstance(state, dict) else {}


def parse(value):
    return datetime.fromisoformat(value.replace("Z", "+00:00"))


def hours(path):
    """Whole hours until the installed profile expires. Below zero once it has."""
    try:
        left = parse(receipt(path)["expires_at"]) - datetime.now(timezone.utc)
    except (AttributeError, KeyError, TypeError, ValueError):
        return "unknown"
    return int(left.total_seconds() // 3600)


def expiry(path, new):
    """How the new profile's end compares with the one in the receipt."""
    old, new = parse(receipt(path)["expires_at"]), parse(new)
    return "later" if new > old else "earlier" if new < old else "same"


def newest_build(path, apps=None, bundle=None):
    """The highest build known to be on the iPhone, or 0. Xcode installs leave no receipt."""
    builds = [receipt(path).get("build")]
    if apps:
        builds += [app.get("bundleVersion") for app in json.loads(Path(apps).read_text())["result"]["apps"]
                   if app.get("bundleIdentifier") == bundle]
    return max([int(build) for build in map(str, builds) if build.isdecimal()], default=0)


def build_failure(log):
    lines = [line for line in Path(log).read_text(errors="replace").splitlines() if FAILED.search(line)]
    if any(COMPILER.search(line) for line in lines):
        return "build"
    return "signing" if any(SIGNING.search(line) for line in lines) else "build"


def install_failure(log):
    # devicectl reports each connection it makes, even when the install then fails.
    text = "\n".join(line for line in Path(log).read_text(errors="replace").splitlines()
                     if not line.lstrip().startswith("Acquired"))
    for cause, pattern in (("phone", LOCKED), ("signing", REJECTED), ("phone", AWAY)):
        if pattern.search(text):
            return cause
    return "unknown"


COMMANDS = {"hours": hours, "expiry": expiry, "newest-build": newest_build,
            "build-failure": build_failure, "install-failure": install_failure}

if __name__ == "__main__":
    if len(sys.argv) < 3 or sys.argv[1] not in COMMANDS:
        sys.exit(__doc__)
    print(COMMANDS[sys.argv[1]](*sys.argv[2:]))
