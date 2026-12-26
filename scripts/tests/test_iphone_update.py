"""Exercise the owner installer with isolated files and fake device/signing tools."""
import fcntl
import json
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from pathlib import Path
from types import SimpleNamespace

SCRIPTS = Path(__file__).resolve().parents[1]


# Fake devicectl. PHONE is the build on the iPhone and INSTALL is what an install prints on failure.
DEVICE = """
import json, os, sys
from pathlib import Path
args = sys.argv[1:]
device = args[args.index("--device")+1] if "--device" in args else "owner"
marker = Path.home() / ("installed" if device == "owner" else "installed-" + device)
bundle = "com.example.flow" if device == "owner" else "com.example.family"
if "list" in args:
    result = {"devices": [{"identifier": name, "hardwareProperties": {"udid": "udid-" + name, "marketingName": "iPhone", "reality": "physical"}, "connectionProperties": {"pairingState": "paired", "transportType": "localNetwork", "tunnelState": "connected"}} for name in os.environ["REACH"].split()]}
elif os.environ["AWAY"] == "yes" or args[args.index("--device")+1] not in os.environ["REACH"].split() or args[args.index("--device")+1] == "other":
    sys.exit(99)
elif "install" in args:
    print("Acquired tunnel connection to device.")
    if os.environ["INSTALL"] and device == "owner": sys.exit(os.environ["INSTALL"])
    marker.touch()
    sys.exit(0)
else:
    version = os.environ["TARGET"] if marker.exists() and os.environ["READBACK"] == "yes" else os.environ["PHONE"]
    result = {"apps": [{"bundleIdentifier": bundle, "version": "3.1", "bundleVersion": version}]}
    if device == "brother" and not marker.exists(): result = {"apps": []}
if "--json-output" in args:
    Path(args[args.index("--json-output")+1]).write_text(json.dumps({"result": result}))
"""
FAMILY_IDS = {"team": "TESTTEAM02", "bid": "com.example.family", "group": "group.com.example.family"}
PHONES = {"team": "TESTTEAM02", "bundle": "com.example.family", "group": "group.com.example.family",
          "phones": [{"id": "0000000a", "name": "First", "device": "sister"},
                     {"id": "0000000b", "name": "Second", "device": "brother"}]}
GIT = ("git", "-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false")


def make_app(app, build, expiry, bid="com.example.flow", group="group.com.example.flow", team="TESTTEAM01"):
    for label, suffix in (("App", ""), ("Keyboard", ".keyboard"), ("Widgets", ".widgets")):
        bundle = app / f"PlugIns/PersonalFlow{label}.appex" if suffix else app
        bundle.mkdir(parents=True, exist_ok=True)
        ent = {"application-identifier": f"{team}.{bid}{suffix}", "com.apple.developer.team-identifier": team,
               "keychain-access-groups": [f"{team}.{bid}.shared"], "com.apple.security.application-groups": [group]}
        for name, value in (
            ("Info.plist", {"CFBundleIdentifier": bid + suffix, "CFBundleVersion": build, "PFBundlePrefix": bid,
                            "PFAppGroup": group, "PFKeychainGroup": f"{team}.{bid}.shared",
                            "CFBundleShortVersionString": "3.1"}),
            ("embedded.mobileprovision", {"ApplicationIdentifierPrefix": [team], "ExpirationDate": expiry,
                                          "Entitlements": ent}),
            ("signed.plist", ent)):
            (bundle / name).write_bytes(plistlib.dumps(value))


def run(*args, target="25", receipt="24", phone=None, hours=130, new_hours=168,
        built=None, build="", install="", away=False, readback=True,
        branch="main", edit=None, locked=False, busy=False, phones=None, family=None, wrong=None,
        reach="owner other", script="resign-iphone.sh", env_more=None, old_app=True):
    """Run the installer once. `build` is shell run by the fake xcodebuild and `edit` is a file to dirty.

    `phones` is the list of family phones, `family` their receipts by id and `wrong` the ids of a bad family build.
    """
    with tempfile.TemporaryDirectory(prefix="test-flow-update-") as tmp:
        root = Path(tmp)
        home, scripts, config, bin_dir = root / "home", root / "scripts", root / "ios/Config", root / "bin"
        state_dir = home / ".personal-flow"
        for folder in (state_dir, scripts, config, bin_dir):
            folder.mkdir(parents=True)
        (config / "Shared.xcconfig").write_text(
            f"CURRENT_PROJECT_VERSION = {target}\nMARKETING_VERSION = 3.1\nPF_BUNDLE_ID_PREFIX = com.example.flow\n"
            "PF_APP_GROUP = group.com.example.flow\n"
            "DEVELOPMENT_TEAM = TESTTEAM01\n")
        for label in ("App", "Keyboard", "Widgets"):
            (config / (label + ".entitlements")).write_bytes(plistlib.dumps({
                "com.apple.security.application-groups": ["$(PF_APP_GROUP)"],
                "keychain-access-groups": ["$(AppIdentifierPrefix)$(PF_BUNDLE_ID_PREFIX).shared"]}))
        for source in SCRIPTS.glob("*"):
            if source.name in ("resign-iphone.sh", "add-family-phone.sh", "refresh_profiles.py", "iphone_signing.py"):
                shutil.copyfile(source, scripts / source.name)
        env = dict(os.environ, HOME=str(home), PATH=f"{bin_dir}:/usr/bin:/bin", GIT_CONFIG_GLOBAL="/dev/null")
        for command in (("init", "-q", "-b", branch), ("add", "ios", "scripts"), ("commit", "-qm", "Source")):
            subprocess.run([*GIT, *command], cwd=root, env=env, check=True)
        commit = subprocess.run(["git", "rev-parse", "HEAD"], cwd=root, env=env, check=True,
                                capture_output=True, text=True).stdout.strip()
        if edit:
            (root / edit).parent.mkdir(exist_ok=True)
            (root / edit).write_text("edited")

        now = datetime.now(timezone.utc).replace(tzinfo=None, microsecond=0)  # A profile holds whole seconds.
        status = state_dir / "iphone-signing-status.json"
        status.write_text(json.dumps(dict(device_id="owner", version="3.1", build=receipt,
                                          expires_at=(now + timedelta(hours=hours)).isoformat() + "Z")))
        derived = root / "derived"
        product = derived / "Build/Products/Release-iphoneos/Personal Flow.app"
        make_app(product, built or target, now + timedelta(hours=new_hours))
        make_app(root / "derived-family/Build/Products/Release-iphoneos/Personal Flow.app", built or target,
                 now + timedelta(hours=new_hours), **{**FAMILY_IDS, **(wrong or {})})
        if phones is not None:
            (state_dir / "phones.json").write_text(json.dumps(phones))
        (state_dir / "phones").mkdir()
        for name, (build_there, left) in (family or {}).items():
            (state_dir / f"phones/{name}.json").write_text(json.dumps(dict(
                device_id=name, version="3.1", build=build_there, expires_at=(now + timedelta(hours=left)).isoformat() + "Z")))
        old = home / "Library/Application Support/Personal Flow Family Renewal"
        (old / "Source-30/ios/Config").mkdir(parents=True)
        if old_app:
            (old / "iphone-signing-status.json").write_text(json.dumps(dict(
                device_id="sister", version="3.1", build="30", expires_at=(now + timedelta(hours=150)).isoformat() + "Z")))
        (old / "Source-30/ios/Config/Shared.xcconfig").write_text(
            "DEVELOPMENT_TEAM = TESTTEAM02\nPF_BUNDLE_ID_PREFIX = com.example.family\nPF_APP_GROUP = group.com.example.family\n")

        for name, body in {
            "codesign": 'if [ "$1" = "-d" ]; then cat "${@: -1}/signed.plist"; fi',
            "security": 'cat "${@: -1}"',
            "xcodebuild": f'touch "$HOME/build-called"; echo "$*" >> "$HOME/builds"; cd "{root}"; {build}',
            "osascript": 'printf "%s\\n" "$*" >> "$HOME/notices"',
            "xcrun": 'exec python3 "$HOME/device.py" "$@"',
        }.items():
            (bin_dir / name).write_text("#!/bin/bash\n" + body + "\n")
            (bin_dir / name).chmod(0o700)
        # The system python3 is a slow launcher, and each run starts Python several times.
        (bin_dir / "python3").symlink_to(sys.executable)
        (home / "device.py").write_text(DEVICE)
        env.update(TARGET=target, PHONE=phone or receipt, INSTALL=install, REACH=reach, AWAY="yes" if away else "no",
                   READBACK="yes" if readback else "no", PF_IOS_DERIVED_DATA=str(derived))
        for name in ("PF_IOS_DEVICE", "PF_SIGNER_LOCKED", "MAC_BUILD_LOCKED", "PF_PHONE"):
            env.pop(name, None)
        env.update(env_more or {})
        with open(state_dir / ".iphone-signing.lock", "w") as lock, open(home / ".mac-build.lock", "w") as turn:
            if locked:
                fcntl.flock(lock, fcntl.LOCK_EX)
            if busy:
                fcntl.flock(turn, fcntl.LOCK_EX)
                env["PF_BUILD_WAIT"] = "1"
            result = subprocess.run(["/bin/bash", str(scripts / script), *(args or ("--auto",))],
                                    env=env, capture_output=True, text=True)
        notices = home / "notices"
        listing = state_dir / "phones.json"
        builds = home / "builds"
        return SimpleNamespace(
            ok=result.returncode == 0, installed=(home / "installed").exists(),
            built=(home / "build-called").exists(), receipt=json.loads(status.read_text()),
            notices=notices.read_text().splitlines() if notices.exists() else [], commit=commit,
            output=result.stdout + result.stderr,
            builds=builds.read_text().splitlines() if builds.exists() else [],
            phones=json.loads(listing.read_text()) if listing.exists() else None,
            family={path.stem: json.loads(path.read_text()) for path in (state_dir / "phones").glob("*.json")},
            on_family=sorted(path.name.removeprefix("installed-") for path in home.glob("installed-*")))


class InstallerTests(unittest.TestCase):
    defaults = {}

    def check(self, expected, *args, notice=None, result=None, **options):
        """Compare the outcome. `notice` is text the only notice must have, or "" for no notice."""
        result = result or run(*args, **{**self.defaults, **options})
        actual = {**vars(result), "build": result.receipt["build"]}
        self.assertEqual({key: actual[key] for key in expected}, expected, (options, result.output))
        if notice is not None:
            self.assertEqual(len(result.notices), 1 if notice else 0, (options, result.notices, result.output))
            self.assertIn(notice, "".join(result.notices))
        return result

    def check_each(self, expected, cases, *args):
        """Check (options, notice) cases. They only wait on processes, so they run side by side."""
        with ThreadPoolExecutor(6) as pool:
            results = list(pool.map(lambda case: run(*args, **{**self.defaults, **case[0]}), cases))
        for (options, notice), result in zip(cases, results):
            with self.subTest(options):
                self.check(expected, notice=notice, result=result, **options)


class RenewalTests(InstallerTests):
    """Scheduled renewals with 20 hours left unless a test says otherwise."""
    defaults = dict(hours=20)
    stopped = dict(ok=False, installed=False)

    def test_renewal_installs_and_records_its_source(self):
        # An edit outside the app's sources does not hold a renewal back.
        result = self.check(dict(ok=True, installed=True, built=True, build="25"), edit="docs/note.md", notice="")
        self.assertEqual((result.receipt.get("source_commit"), result.receipt.get("source_dirty")),
                         (result.commit, False))

    def test_nothing_happens_before_the_window(self):
        self.check(dict(ok=True, installed=False, built=False, build="24"), target="24", hours=130, notice="")

    def test_a_renewal_happens_every_other_day(self):
        # Installed at 11:30 PM, so the later checks see 159, 144, 135 and then 120 hours.
        # Installed at 8:00 AM, they see 152, 144, 128 and then 120.
        for hours in (159, 152, 144, 135, 128):
            self.check(dict(ok=True, installed=False, built=False), target="24", hours=hours, notice="")
        self.check(dict(ok=True, installed=True, built=True), target="24", hours=120, notice="")

    def test_a_newer_build_goes_out_at_the_next_check_with_a_new_profile(self):
        self.check(dict(ok=True, installed=True, built=True, build="25"), hours=160, notice="")
        # Apple may hand back the same profile. The update is still worth installing, a shorter one is not.
        self.check(dict(ok=True, installed=True, build="25"), hours=160, new_hours=160, notice="")
        self.check(dict(self.stopped, built=True, build="24"), hours=160, new_hours=100, notice="")
        self.check(dict(ok=True, installed=False, build="24"), hours=160, away=True, notice="")

    def test_the_profile_is_refreshed_when_it_should_be(self):
        # The fake build leaves the window it was called with in the receipt's folder.
        record = 'ps -o args= -p $PPID | grep -o "refresh_profiles.py [0-9]*"; exit 1'
        for args, options, window in (((), dict(target="24"), 126), ((), {}, 168), (("--force",), dict(target="24"), 168)):
            result = run(*args, **{**self.defaults, **options}, build=record)
            self.assertIn(f"refresh_profiles.py {window}", result.output, options)

    def test_an_early_failure_is_quiet_because_more_tries_follow(self):
        self.check(dict(self.stopped, built=True), hours=120, build="exit 1", notice="")
        self.check(dict(self.stopped, built=True), target="24", hours=120, new_hours=120, notice="")
        self.check(dict(ok=True, installed=False), hours=120, away=True, notice="")
        self.check(dict(self.stopped, built=False), hours=120, branch="feature", notice="on feature")

    def test_expired_profile_rebuilds(self):
        self.check(dict(self.stopped, built=True, build="24"), hours=-1, build="exit 1", notice="has expired")

    def test_receipt_needs_readback(self):
        self.check(dict(ok=False, installed=True, build="24"), readback=False, notice="did not confirm")

    def test_receipt_lost_during_the_build_is_not_blamed_on_the_profile(self):
        # The old expiry cannot be compared, so the run stops without saying Apple did not extend it.
        spoil = 'printf \'{"build": "24"}\' > "$HOME/.personal-flow/iphone-signing-status.json"'
        result = self.check(dict(self.stopped, built=True), build=spoil, notice="did not pass its checks")
        self.assertNotIn("did not extend", result.output)

    def test_same_build_renews(self):
        self.check(dict(ok=True, installed=True, build="24"), target="24", notice="")

    def test_older_build_is_refused(self):
        for mode, notice in (("--auto", "older build 25"), ("--force", "")):
            self.check_each(dict(self.stopped, built=False), [
                (dict(receipt="26"), notice), (dict(phone="26"), notice)], mode)

    def test_older_build_needs_its_own_flag(self):
        self.check(dict(ok=True, installed=True, build="25"), "--force", "--allow-older", receipt="26")
        self.check(dict(ok=False, installed=False, built=False), "--auto", "--allow-older", receipt="26")

    def test_unfinished_checkout_is_refused(self):
        self.check_each(dict(self.stopped, built=False), [
            (dict(edit="ios/New.swift"), "uncommitted"), (dict(edit="ios/Config/App.entitlements"), "uncommitted"),
            (dict(branch="feature"), "on feature")])

    def test_checkout_that_changes_during_the_build_is_refused(self):
        commit = " ".join(GIT) + " commit -q --allow-empty -m Later"
        self.check_each(dict(self.stopped, built=True), [
            (dict(build="touch ios/New.swift"), "uncommitted"), (dict(build=commit), "changed during the build")])

    def test_force_installs_an_unfinished_checkout_and_says_so(self):
        result = self.check(dict(ok=True, installed=True), "--force", edit="ios/New.swift", branch="feature", notice="")
        self.assertEqual((result.receipt.get("source_commit"), result.receipt.get("source_dirty")),
                         (result.commit, True))

    def test_product_with_another_build_is_refused(self):
        self.check(dict(self.stopped, built=True), built="23", notice="did not pass its checks")

    def test_each_failure_has_its_own_notice(self):
        compiler = 'echo "/x/AccountView.swift:3:1: error: cannot find signing in scope"; exit 65'
        account = 'echo "error: No Accounts: Add a new account in Accounts settings."; exit 65'
        keychain = 'echo "Personal Flow.app: errSecInternalComponent"; echo "Command CodeSign failed"; exit 65'
        self.check_each(self.stopped, [
            (dict(build=compiler), "did not build"),
            (dict(build=account), "Apple account or signing failed"),
            (dict(build=keychain), "Apple account or signing failed"),
            (dict(target="24", new_hours=20), "did not extend"),
            (dict(install="ERROR: The device is locked."), "locked or away"),
            (dict(install="ERROR: A valid provisioning profile was not found."), "rejected"),
            (dict(install="ERROR: Not enough storage."), "did not accept"),
        ])

    def test_unreachable_phone_is_reported(self):
        self.check(dict(ok=True, installed=False, built=False), away=True, notice="locked or away")
        self.check(self.stopped, away=True, hours=-1, notice="has expired")

    def test_busy_lock_is_reported_in_the_window(self):
        idle = dict(installed=False, built=False)
        self.check(dict(idle, ok=True), locked=True, notice="still running")
        self.check(dict(idle, ok=True), locked=True, hours=120, notice="")
        self.check(dict(idle, ok=False), "--force", locked=True, notice="")

    def test_another_build_on_this_mac_goes_first(self):
        result = self.check(dict(ok=False, installed=False, built=False, build="24"), busy=True, hours=20,
                            notice="kept this Mac busy")
        self.assertIn("Waiting for it", result.output)


class FamilyPhoneTests(InstallerTests):
    """The same job serves the owner's iPhone and then each family phone."""
    defaults = dict(hours=20, reach="owner sister brother", phones=PHONES)

    def test_every_phone_gets_the_build_under_its_own_ids(self):
        # The second one was never installed, so Xcode may have to add it to the team.
        result = self.check(dict(ok=True, installed=True, on_family=["brother", "sister"]), family={"0000000a": ("24", 20)})
        self.assertEqual({name: receipt["build"] for name, receipt in result.family.items()},
                         {"0000000a": "25", "0000000b": "25"})
        ids = [[word for word in line.split() if word.startswith(("DEVELOPMENT_TEAM", "PF_"))] for line in result.builds]
        family = ["DEVELOPMENT_TEAM=TESTTEAM02", "PF_BUNDLE_ID_PREFIX=com.example.family",
                  "PF_APP_GROUP=group.com.example.family"]
        self.assertEqual(ids, [["DEVELOPMENT_TEAM=TESTTEAM01", "PF_BUNDLE_ID_PREFIX=com.example.flow",
                                "PF_APP_GROUP=group.com.example.flow"], family, family])
        self.assertEqual(["platform=iOS,id=udid-brother -allowProvisioningDeviceRegistration" in line
                          for line in result.builds], [False, False, True])
        self.assertNotIn("First", result.output)

    def test_one_failure_does_not_stop_the_others(self):
        result = self.check(dict(ok=False, installed=False, on_family=["brother", "sister"]),
                            install="ERROR: Not enough storage.", family={"0000000a": ("24", 20)})
        self.assertIn("did not accept", "".join(result.notices))
        self.check(dict(ok=True, installed=True, on_family=["brother"]), reach="owner brother",
                   family={"0000000a": ("24", 100), "0000000b": ("24", 100)})

    def test_only_one_phone_when_asked(self):
        only = {"PF_PHONE": "0000000a"}
        self.check(dict(ok=True, installed=False, on_family=["sister"]), "--force", env_more=only)
        self.check(dict(ok=True, installed=True, on_family=[]), "--force", env_more={"PF_PHONE": "owner"})
        self.check(dict(ok=False, installed=False, on_family=[]), "--force", env_more={"PF_PHONE": "ffffffff"})

    def test_a_build_with_other_ids_never_replaces_the_app(self):
        # It would open an empty library.
        for wrong in ({"group": "group.com.example.flow"}, {"team": "TESTTEAM01"}):
            result = self.check(dict(ok=False, installed=True, on_family=[]), wrong=wrong, family={
                "0000000a": ("24", 20), "0000000b": ("24", 20)})
            self.assertIn("this phone's ids", result.output)

    def test_a_listed_phone_that_never_got_the_app_is_quiet(self):
        self.check(dict(ok=True, installed=True, on_family=[]), reach="owner", notice="")

    def test_the_owners_app_never_goes_on_a_family_phone(self):
        broken = dict(PHONES, phones=PHONES["phones"][:1])
        spoil = {"PF_PHONE": "owner", "PF_IOS_DEVICE": ""}
        result = run("--force", hours=20, reach="sister", phones=broken, env_more=spoil)
        self.assertEqual((result.ok, result.on_family), (False, []))

    def test_a_damaged_list_is_reported_and_kept(self):
        result = self.check(dict(ok=False, installed=True), phones={"phones": PHONES["phones"]})
        self.assertIn("could not be read", result.output)
        self.assertEqual(result.phones, {"phones": PHONES["phones"]})

    def test_a_new_phone_is_added_and_installed(self):
        add = dict(script="add-family-phone.sh", phones=dict(PHONES, phones=PHONES["phones"][:1]))
        result = self.check(dict(ok=True, installed=False, on_family=["brother"]), "Brother", **add)
        added = result.phones["phones"][-1]
        self.assertEqual((added["name"], added["device"], result.family[added["id"]]["build"]), ("Brother", "brother", "25"))
        self.assertIn(f"Family phone {added['id']}", result.output)
        self.assertNotIn("Brother", result.output)
        for reach in ("owner", "owner sister brother cousin"):
            result = self.check(dict(ok=False, built=False), "Brother", **{**add, "reach": reach},
                                family={"0000000a": ("24", 20)})
            self.assertEqual(result.phones, add["phones"])

    def test_a_removed_phone_gets_nothing_more(self):
        result = run("--remove", "0000000a", script="add-family-phone.sh", phones=PHONES, family={"0000000a": ("24", 20)})
        self.assertEqual((result.ok, result.built, result.family), (True, False, {}))
        self.assertEqual(result.phones, {**PHONES, "phones": PHONES["phones"][1:]})
        self.assertFalse(run("--remove", "ffffffff", script="add-family-phone.sh", phones=PHONES).ok)

    def test_the_first_family_phone_gets_ids_that_say_nothing_about_a_person(self):
        result = run("Brother", script="add-family-phone.sh", reach="owner brother", old_app=False)
        self.assertRegex(result.phones["bundle"], r"^app\.personalflow\.family[0-9a-f]{10}$")
        self.assertEqual((result.phones["group"], result.phones["team"]), ("group." + result.phones["bundle"], "TESTTEAM01"))

    def test_the_phone_with_the_earlier_family_app_goes_first(self):
        # New ids on the list would shut it out for good.
        result = self.check(dict(ok=False, built=False, phones=None), "Brother", script="add-family-phone.sh",
                            phones=None, reach="owner brother")
        self.assertIn("--move", result.output)

    def test_the_phone_with_the_earlier_family_app_keeps_its_ids(self):
        move = dict(script="add-family-phone.sh", phones=None, reach="owner sister")
        result = self.check(dict(ok=True, installed=False, on_family=["sister"]), "--move", "Sister", target="31", **move)
        self.assertEqual(result.phones, {**PHONES, "phones": [{"id": "00000001", "name": "Sister", "device": "sister"}]})
        self.assertEqual(result.family["00000001"]["build"], "31")
        # That phone has build 30, and its receipt came along.
        self.check(dict(ok=False, built=False, on_family=[]), "--move", "Sister", target="25", **move)
        # Ids that are already in use are never replaced.
        result = self.check(dict(ok=False, built=False), "--move", "Sister", target="31", **{**move, "phones": PHONES})
        self.assertEqual(result.phones, PHONES)


class ProfileRefreshTests(unittest.TestCase):
    """Xcode reuses a cached profile, so an expiring one must be absent during the build."""

    def run_build(self, body, interrupted=()):
        with tempfile.TemporaryDirectory(prefix="test-flow-profiles-") as tmp:
            home = Path(tmp)
            cache = home / "Library/Developer/Xcode/UserData/Provisioning Profiles"
            cache.mkdir(parents=True)
            now = datetime.now(timezone.utc).replace(tzinfo=None)
            for name, bid, hours in (("app", "com.example.flow", 20), ("keyboard", "com.example.flow.keyboard", 20),
                                     ("fresh", "com.example.flow.widgets", 150), ("other", "com.example.family", 20)):
                (cache / f"{name}.mobileprovision").write_bytes(plistlib.dumps({
                    "ExpirationDate": now + timedelta(hours=hours),
                    "Entitlements": {"application-identifier": "TESTTEAM01." + bid}}))
            if interrupted:
                leftover = cache.parent / ".pf-profiles-com.example.flow-old"
                leftover.mkdir()
                for name in interrupted:
                    (cache / f"{name}.mobileprovision").rename(leftover / f"{name}.mobileprovision")
            bin_dir = home / "bin"
            bin_dir.mkdir()
            tool = bin_dir / "security"
            tool.write_text('#!/bin/bash\ncat "${@: -1}"\n')
            tool.chmod(0o700)
            result = subprocess.run(
                [sys.executable, "-B", str(SCRIPTS / "refresh_profiles.py"), "126", "TESTTEAM01", "com.example.flow",
                 "/bin/bash", "-c", f'cd "$0"; ls > "$HOME/seen"; {body}', str(cache)],
                env=dict(os.environ, HOME=str(home), PATH=f"{bin_dir}:/usr/bin:/bin"))
            leftovers = list(cache.parent.glob(".pf-profiles-*"))
            self.assertEqual(leftovers, [])
            names = {path.stem for path in cache.glob("*.mobileprovision")}
            seen = {Path(line).stem for line in (home / "seen").read_text().split()}
            return result.returncode, seen, names

    def test_only_this_apps_expiring_profiles_are_hidden(self):
        code, seen, after = self.run_build("touch renewed.mobileprovision")
        self.assertEqual((code, seen), (0, {"fresh", "other"}))
        self.assertEqual(after, {"fresh", "other", "renewed"})

    def test_failed_build_restores_profiles(self):
        code, _, after = self.run_build("exit 65")
        self.assertEqual(code, 65)
        self.assertEqual(after, {"app", "keyboard", "fresh", "other"})

    def test_stopped_build_restores_profiles(self):
        code, _, after = self.run_build('kill -TERM "$PPID"; exec sleep 20')
        self.assertEqual(code, 143)
        self.assertEqual(after, {"app", "keyboard", "fresh", "other"})

    def test_profiles_from_a_killed_run_come_back(self):
        code, seen, after = self.run_build("exit 65", interrupted=("app", "fresh"))
        self.assertEqual((code, seen), (65, {"fresh", "other"}))
        self.assertEqual(after, {"app", "keyboard", "fresh", "other"})


if __name__ == "__main__":
    unittest.main()
