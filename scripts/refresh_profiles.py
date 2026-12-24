"""Run a signing build with this app's expiring Xcode profiles moved aside.

Xcode reuses a cached profile until it expires, so a rebuild alone never extends a
7-day profile. Usage: refresh_profiles.py HOURS TEAM BUNDLE COMMAND...
Profiles with fewer than HOURS left are moved aside.
"""
import plistlib
import shutil
import signal
import subprocess
import sys
import tempfile
from datetime import datetime, timedelta, timezone
from pathlib import Path

SUFFIXES = ("", ".keyboard", ".widgets")
CACHES = (
    "Library/Developer/Xcode/UserData/Provisioning Profiles",
    "Library/MobileDevice/Provisioning Profiles",
)


def expiring_profiles(directory, team, bundle, cutoff):
    identifiers = {f"{team}.{bundle}{suffix}" for suffix in SUFFIXES}
    for path in sorted(directory.glob("*.mobileprovision")):
        if path.is_symlink() or not path.is_file():
            continue
        decoded = subprocess.run(["security", "cms", "-D", "-i", str(path)], capture_output=True)
        if decoded.returncode:
            continue
        profile = plistlib.loads(decoded.stdout)
        if (profile.get("Entitlements", {}).get("application-identifier") in identifiers
                and profile["ExpirationDate"].replace(tzinfo=timezone.utc) <= cutoff):
            yield path


def build(hours, team, bundle, command):
    cutoff = datetime.now(timezone.utc) + timedelta(hours=hours)
    moved, backups = [], []
    prefix = f".pf-profiles-{bundle}-"
    try:
        for cache in (Path.home() / name for name in CACHES):
            for leftover in cache.parent.glob(prefix + "*"):
                recover(leftover, cache)
            profiles = list(expiring_profiles(cache, team, bundle, cutoff))
            if not profiles:
                continue
            backup = Path(tempfile.mkdtemp(prefix=prefix, dir=cache.parent))
            backups.append(backup)
            for original in profiles:
                hidden = backup / original.name
                original.rename(hidden)
                moved.append((original, hidden))
        status = subprocess.run(command).returncode
    except BaseException:
        restore(moved, backups)
        raise
    if status:
        restore(moved, backups)
    else:
        # The build succeeded with fresh profiles. The old ones are superseded.
        for _, hidden in moved:
            hidden.unlink()
        for backup in backups:
            backup.rmdir()
    return status


def recover(leftover, cache):
    """Put back profiles from a run that was killed before it could."""
    cache.mkdir(parents=True, exist_ok=True)
    for hidden in leftover.glob("*.mobileprovision"):
        if not (cache / hidden.name).exists():
            hidden.rename(cache / hidden.name)
    shutil.rmtree(leftover)


def restore(moved, backups):
    for original, hidden in moved:
        if original.exists():
            hidden.unlink()
        else:
            hidden.rename(original)
    for backup in backups:
        backup.rmdir()


if __name__ == "__main__":
    if len(sys.argv) < 5:
        sys.exit("Usage: refresh_profiles.py HOURS TEAM BUNDLE COMMAND...")
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    sys.exit(build(int(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4:]))
