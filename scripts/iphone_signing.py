"""Decisions resign-iphone.sh makes about receipts, builds and failure causes.

Usage: iphone_signing.py hours RECEIPT
       iphone_signing.py expiry RECEIPT NEW_EXPIRY
       iphone_signing.py newest-build RECEIPT [APPS_JSON BUNDLE]
       iphone_signing.py device DEVICES_JSON RECEIPT PREFERRED PHONES
       iphone_signing.py udid DEVICES_JSON DEVICE
       iphone_signing.py phones PHONES
       iphone_signing.py phone PHONES ID
       iphone_signing.py add-phone PHONES OWNER_RECEIPT OLD_RECEIPT DEVICES_JSON TEAM NAME
       iphone_signing.py remove-phone PHONES ID
       iphone_signing.py move-phone PHONES OWNER_RECEIPT OLD_RECEIPT OLD_XCCONFIG NAME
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
import secrets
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


def in_reach(devices):
    """The paired iPhones that can be asked something now."""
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
    return eligible


def names(device):
    return {device["identifier"], device.get("hardwareProperties", {}).get("udid")}


def device(devices, receipt_path, preferred, phones=None):
    """The identifier of the iPhone to install on, or nothing when the intended one is not in reach.

    The phone in PF_IOS_DEVICE comes first, then the one in the receipt, then the only phone in reach
    that is not on the list of family phones.
    """
    preferred = preferred or receipt(receipt_path).get("device_id", "")
    eligible = in_reach(devices)
    if preferred:
        for device in eligible:
            if preferred in names(device):
                return device["identifier"]
        return None
    family = {phone["device"] for phone in listed(phones)["phones"]} if phones else set()
    eligible = [device for device in eligible if not names(device) & family]
    if len(eligible) == 1:
        return eligible[0]["identifier"]
    elif len(eligible) > 1:
        sys.exit("More than one iPhone is paired. Set PF_IOS_DEVICE to the intended phone’s identifier.")
    return None


def udid(devices, wanted):
    """The number Apple knows the iPhone by, which Xcode needs to add it to the team."""
    for device in in_reach(devices):
        if device["identifier"] == wanted:
            return device.get("hardwareProperties", {}).get("udid")
    return None


# The list of family phones is private and stays on this Mac:
# {"team": ..., "bundle": ..., "group": ..., "phones": [{"id": ..., "name": ..., "device": ...}]}
# Every family phone gets the same ids, because Apple limits how many a free team may make.
# `id` is also the member of the family service whose phone it is.
IDS = {"team": r"[A-Z0-9]{10}", "bundle": r"[a-zA-Z0-9]+([.][a-zA-Z0-9-]+)+", "group": r"group([.][a-zA-Z0-9-]+)+"}
# How the service calls the one phone it knew before it had members.
FIRST = "00000001"


def listed(path):
    path = Path(path)
    if not path.exists():
        return {"phones": []}
    phones = json.loads(path.read_text())  # A damaged list stops the run. Starting a new one would lose the phones.
    for key, form in IDS.items():
        if not re.fullmatch(form, phones[key]):
            sys.exit(f"The list of family phones has no usable {key}.")
    if any(not re.fullmatch("[0-9a-f]{8}", phone["id"]) for phone in phones["phones"]):
        sys.exit("The list of family phones has an unusable id.")
    return phones


def phone_ids(path):
    return "\n".join(phone["id"] for phone in listed(path)["phones"]) or None


def phone(path, wanted):
    """What the installer needs for one family phone: device, team, bundle and group."""
    phones = listed(path)
    for phone in phones["phones"]:
        if phone["id"] == wanted:
            return " ".join([phone["device"], phones["team"], phones["bundle"], phones["group"]])
    sys.exit("This phone is not on the list of family phones.")


def write(target, value):
    target = Path(target)
    target.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(mode="w", dir=target.parent, delete=False) as output:
        json.dump(value, output)
        output.write("\n")
    os.replace(output.name, target)


def enter(path, phones, name, device_id, member):
    phones["phones"].append({"id": member, "name": name.strip() or "Family phone", "device": device_id})
    write(path, phones)
    return member


def add_phone(path, owner_receipt, old_receipt, devices, team, name):
    """Put the one new iPhone in reach on the list and print its id. A phone already on it keeps its id."""
    phones = listed(path)
    owner = receipt(owner_receipt).get("device_id")
    if not owner:
        sys.exit("Install Personal Flow on your own iPhone first, so that the two are not mixed up.")
    if "bundle" not in phones and Path(old_receipt).exists():
        # The list takes the ids of its first phone. With new ones, the phone that has a family app could never move.
        sys.exit("Move the iPhone with the earlier family app first: scripts/add-family-phone.sh --move NAME")
    family = {phone["device"]: phone["id"] for phone in phones["phones"]}
    others = [device for device in in_reach(devices) if owner not in names(device)]
    new = [device for device in others if not names(device) & family.keys()]
    if not new:
        waiting = [family[known] for device in others for known in names(device) & family.keys()
                   if not (Path(path).parent / "phones" / f"{family[known]}.json").exists()]
        if len(waiting) == 1:
            return waiting[0]
        sys.exit("No new iPhone is in reach. Connect it with a cable, unlock it and tap Trust.")
    if len(new) > 1:
        sys.exit("More than one new iPhone is in reach. Connect only the one to add.")
    if "bundle" not in phones:
        bundle = "app.personalflow.family" + secrets.token_hex(5)
        phones = {"team": team, "bundle": bundle, "group": "group." + bundle, "phones": []}
    return enter(path, phones, name, new[0]["identifier"], secrets.token_hex(4))


def remove_phone(path, wanted):
    """Take a phone off the list. It gets no more updates, and the app on it is left alone."""
    phones = listed(path)
    if wanted not in [phone["id"] for phone in phones["phones"]]:
        sys.exit("This phone is not on the list of family phones.")
    write(path, {**phones, "phones": [phone for phone in phones["phones"] if phone["id"] != wanted]})
    (Path(path).parent / "phones" / f"{wanted}.json").unlink(missing_ok=True)


def move_phone(path, owner_receipt, old_receipt, old_config, name):
    """List the phone that had a family app of its own, under the ids it already has, so that its library stays.

    Its receipt comes along, so the installer knows which build it has and how long its profile lasts.
    """
    phones, old = listed(path), receipt(old_receipt)
    if any(phone["id"] == FIRST for phone in phones["phones"]):
        return FIRST
    if "bundle" in phones:
        sys.exit("Family phones with other ids are already on the list. Nothing was changed.")
    if not old.get("device_id") or not str(old.get("build")).isdecimal() or old["device_id"] == receipt(owner_receipt).get("device_id"):
        sys.exit("The earlier family app left no usable receipt. Nothing was changed.")
    settings = dict(re.findall(r"^(\w+) *= *(\S+) *$", Path(old_config).read_text(), re.M))
    ids = {key: settings.get(name, "") for key, name in
           (("team", "DEVELOPMENT_TEAM"), ("bundle", "PF_BUNDLE_ID_PREFIX"), ("group", "PF_APP_GROUP"))}
    if any(not re.fullmatch(form, ids[key]) for key, form in IDS.items()):
        sys.exit("The earlier family app has no usable ids. Nothing was changed.")
    write(Path(path).parent / "phones" / f"{FIRST}.json", old)
    return enter(path, {**ids, "phones": []}, name, old["device_id"], FIRST)


def profiles(app, root, target_build, target_version):
    """Check the built app and both extensions, and return the earliest end of their three profiles.

    Each must be the expected version and build, carry a profile that has not expired, and be signed
    with every entitlement its target asks for. TARGET_BUNDLE, TARGET_GROUP and TARGET_TEAM in the environment are the
    ids this phone's library is kept under. An app with others would open an empty one.
    """
    app, root = Path(app), Path(root)
    bundle_id, group, team = (os.environ[name] for name in ("TARGET_BUNDLE", "TARGET_GROUP", "TARGET_TEAM"))
    own = {"PFBundlePrefix": bundle_id, "PFAppGroup": group, "PFKeychainGroup": f"{team}.{bundle_id}.shared"}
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
        bid = bundle_id + suffix
        if (info.get("CFBundleIdentifier"), str(info.get("CFBundleVersion")), info.get("CFBundleShortVersionString")) != (bid, target_build, target_version):
            sys.exit(f"{config} is not version {target_version} build {target_build}.")
        if any(info.get(key) != value for key, value in own.items()) or granted["ApplicationIdentifierPrefix"][0] != team:
            sys.exit(f"{config} was not built with this phone's ids.")
        expiry = granted["ExpirationDate"].replace(tzinfo=timezone.utc)
        if expiry <= datetime.now(timezone.utc):
            sys.exit(f"{config} provisioning profile is expired.")
        for entitlement in requires:
            rules = granted["Entitlements"].get(entitlement, [])
            values = signed.get(entitlement, [])
            expected = [value.replace("$(AppIdentifierPrefix)", team + ".").replace("$(PF_BUNDLE_ID_PREFIX)", bundle_id)
                        .replace("$(PF_APP_GROUP)", group)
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
    write(target, {
        "device_id": device_id,
        "expires_at": expires_at,
        "build": info["CFBundleVersion"],
        "version": info["CFBundleShortVersionString"],
        "refreshed_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        **source,
    })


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
            "udid": udid, "phones": phone_ids, "phone": phone, "add-phone": add_phone, "move-phone": move_phone,
            "remove-phone": remove_phone,
            "profiles": profiles, "record": record,
            "build-failure": build_failure, "install-failure": install_failure}

if __name__ == "__main__":
    if len(sys.argv) < 3 or sys.argv[1] not in COMMANDS:
        sys.exit(__doc__)
    answer = COMMANDS[sys.argv[1]](*sys.argv[2:])
    # No device and a written receipt have nothing to print.
    if answer is not None:
        print(answer)
