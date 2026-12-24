"""Temporarily hide only this family's eligible Xcode profiles while signing."""

import plistlib
import subprocess
import sys
import tempfile
from datetime import datetime, timedelta, timezone
from pathlib import Path


def expiring_profiles(directory, team, bundle, cutoff):
    identifiers = {f"{team}.{bundle}{suffix}" for suffix in ("", ".keyboard", ".widgets")}
    for path in directory.glob("*.mobileprovision"):
        if path.is_symlink() or not path.is_file():
            continue
        result = subprocess.run(["security", "cms", "-D", "-i", str(path)], capture_output=True)
        if result.returncode:
            continue
        profile = plistlib.loads(result.stdout)
        if (
            team in profile.get("TeamIdentifier", [])
            and profile.get("Entitlements", {}).get("application-identifier") in identifiers
            and profile["ExpirationDate"].replace(tzinfo=timezone.utc) <= cutoff
        ):
            yield path


def build_with_fresh_profiles(team, bundle, command):
    home = Path.home() / "Library"
    cache_directories = (
        home / "Developer/Xcode/UserData/Provisioning Profiles",
        home / "MobileDevice/Provisioning Profiles",
    )
    moved = []
    backups = []
    cutoff = datetime.now(timezone.utc) + timedelta(hours=126)
    try:
        for cache in cache_directories:
            profiles = list(expiring_profiles(cache, team, bundle, cutoff))
            if not profiles:
                continue
            backup = Path(tempfile.mkdtemp(prefix=".pf-family-profiles-", dir=cache.parent))
            backups.append(backup)
            for original in profiles:
                temporary = backup / original.name
                original.rename(temporary)
                moved.append((original, temporary))
        return subprocess.run(command).returncode
    finally:
        for original, temporary in moved:
            if not original.exists():
                temporary.rename(original)
            elif original.read_bytes() == temporary.read_bytes():
                temporary.unlink()
        for backup in backups:
            if not any(backup.iterdir()):
                backup.rmdir()
            else:
                print("Preserved an earlier family profile outside the Xcode cache.", file=sys.stderr)


if __name__ == "__main__":
    team, bundle, *command = sys.argv[1:]
    sys.exit(build_with_fresh_profiles(team, bundle, command))
