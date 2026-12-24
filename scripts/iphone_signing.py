"""Decisions resign-iphone.sh makes about receipts, builds and failure causes.

Usage: iphone_signing.py hours RECEIPT
       iphone_signing.py expiry RECEIPT NEW_EXPIRY
       iphone_signing.py newest-build RECEIPT [APPS_JSON BUNDLE]
       iphone_signing.py device DEVICES_JSON RECEIPT PREFERRED
       iphone_signing.py profiles APP ROOT BUILD VERSION
       iphone_signing.py record RECEIPT DEVICE EXPIRY APPS_JSON APP COMMIT DIRTY
       iphone_signing.py build-failure LOG
       iphone_signing.py install-failure LOG
"""
import fnmatch
import json
import os
import plistlib
import re
import subprocess
import sys
import tempfile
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


def device(devices, receipt_path, preferred):
    """The identifier of the iPhone to install on, or nothing when the intended one is not in reach.

    The phone in PF_IOS_DEVICE comes first, then the one in the receipt, then the only phone in reach.
    """
    if not preferred:
        try:
            preferred = json.loads(Path(receipt_path).read_text()).get("device_id", "")
        except (OSError, ValueError):
            pass

    eligible = []
    for device in json.loads(Path(devices).read_text())["result"]["devices"]:
        hardware = device.get("hardwareProperties", {})
        connection = device.get("connectionProperties", {})
        if hardware.get("reality") == "simulated":
            continue
        if not any(hardware.get(key, "").startswith("iPhone") for key in ("marketingName", "productType")):
            continue
        if connection.get("pairingState") == "paired" and (
            connection.get("tunnelState") in ("connected", "available")
            or (connection.get("transportType") in ("wired", "localNetwork")
                and connection.get("tunnelState") != "unavailable")
        ):
            eligible.append(device)
    if preferred:
        for device in eligible:
            if preferred in (device["identifier"], device.get("hardwareProperties", {}).get("udid")):
                return device["identifier"]
    elif len(eligible) == 1:
        return eligible[0]["identifier"]
    elif len(eligible) > 1:
        sys.exit("More than one iPhone is paired. Set PF_IOS_DEVICE to the intended phone’s identifier.")
    return None


def profiles(app, root, target_build, target_version):
    """Check the built app and both extensions, and return the earliest end of their three profiles.

    Each must be the expected version and build, carry a profile that has not expired, and be signed
    with every entitlement its target asks for. TARGET_BUNDLE in the environment is the app's bundle id.
    """
    app, root = Path(app), Path(root)
    expires_at = []
    for bundle, config in (
        (app, "App"),
        (app / "PlugIns/PersonalFlowKeyboard.appex", "Keyboard"),
        (app / "PlugIns/PersonalFlowWidgets.appex", "Widgets"),
    ):
        profile = bundle / "embedded.mobileprovision"
        granted = plistlib.loads(subprocess.check_output(["security", "cms", "-D", "-i", profile]))
        requires = plistlib.loads((root / f"ios/Config/{config}.entitlements").read_bytes())
        signed = plistlib.loads(subprocess.check_output(
            ["codesign", "-d", "--entitlements", "-", "--xml", bundle], stderr=subprocess.DEVNULL
        ))
        info = plistlib.loads((bundle / "Info.plist").read_bytes())
        suffix = {"App": "", "Keyboard": ".keyboard", "Widgets": ".widgets"}[config]
        bid = os.environ["TARGET_BUNDLE"] + suffix
        if (info.get("CFBundleIdentifier"), str(info.get("CFBundleVersion")), info.get("CFBundleShortVersionString")) != (bid, target_build, target_version):
            sys.exit(f"{config} is not version {target_version} build {target_build}.")
        expiry = granted["ExpirationDate"].replace(tzinfo=timezone.utc)
        if expiry <= datetime.now(timezone.utc):
            sys.exit(f"{config} provisioning profile is expired.")
        for entitlement in requires:
            rules = granted["Entitlements"].get(entitlement, [])
            values = signed.get(entitlement, [])
            expected = [value.replace("$(AppIdentifierPrefix)", granted["ApplicationIdentifierPrefix"][0] + ".")
                        for value in requires[entitlement]]
            if any(value not in values or not any(fnmatch.fnmatchcase(value, rule) for rule in rules)
                   for value in expected):
                sys.exit(f"{config} is missing a required entitlement: {entitlement}")
        expires_at.append(expiry)
    return min(expires_at).strftime("%Y-%m-%dT%H:%M:%SZ")


def record(target, device_id, expires_at, apps, app, commit, dirty):
    """Write the receipt, but only when the iPhone reports the version that was just installed."""
    target = Path(target)
    info = plistlib.loads((Path(app) / "Info.plist").read_bytes())
    apps = json.loads(Path(apps).read_text())["result"]["apps"]
    if not any(app.get("bundleIdentifier") == info["CFBundleIdentifier"]
               and app.get("bundleVersion") == info["CFBundleVersion"]
               and app.get("version") == info["CFBundleShortVersionString"] for app in apps):
        sys.exit("Installed version did not match. Signing status was not updated.")
    source = {"source_commit": commit, "source_dirty": bool(dirty)} if commit else {}
    print(f'Verified Personal Flow {info["CFBundleShortVersionString"]} build {info["CFBundleVersion"]} on the iPhone.')
    with tempfile.NamedTemporaryFile(mode="w", dir=target.parent, delete=False) as output:
        json.dump({
            "device_id": device_id,
            "expires_at": expires_at,
            "build": info["CFBundleVersion"],
            "version": info["CFBundleShortVersionString"],
            "refreshed_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            **source,
        }, output)
        output.write("\n")
    os.replace(output.name, target)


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


COMMANDS = {"hours": hours, "expiry": expiry, "newest-build": newest_build, "device": device,
            "profiles": profiles, "record": record,
            "build-failure": build_failure, "install-failure": install_failure}

if __name__ == "__main__":
    if len(sys.argv) < 3 or sys.argv[1] not in COMMANDS:
        sys.exit(__doc__)
    answer = COMMANDS[sys.argv[1]](*sys.argv[2:])
    # No device and a written receipt have nothing to print.
    if answer is not None:
        print(answer)
