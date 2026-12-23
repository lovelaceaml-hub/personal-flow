"""Exercise the owner installer with isolated files and fake device/signing tools."""
import json
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parents[1]


def scenario(*, installed="24", target="25", bad_identity=False, shorter=False,
             override=False, readback=True, pending=True, stale=False, other_version=False):
    with tempfile.TemporaryDirectory(prefix="test-flow-update-") as tmp:
        root = Path(tmp)
        home = root / "home"
        state_dir = home / ".personal-flow"
        state_dir.mkdir(parents=True)
        config = root / "ios/Config"
        config.mkdir(parents=True)
        (config / "Shared.xcconfig").write_text(
            f"CURRENT_PROJECT_VERSION = {target}\nMARKETING_VERSION = 3.1\nPF_BUNDLE_ID_PREFIX = com.example.flow\n"
            "DEVELOPMENT_TEAM = TESTTEAM01\n")
        app = state_dir / ("Pending-" + target) / "Personal Flow.app"
        if pending:
            app.mkdir(parents=True)
        expiry = datetime.now(timezone.utc).replace(tzinfo=None) + timedelta(days=5)
        old_expiry = (expiry - timedelta(days=1)).isoformat() + "Z"
        if shorter:
            old_expiry = (expiry + timedelta(days=1)).isoformat() + "Z"
        if stale:
            old_expiry = (datetime.now(timezone.utc) - timedelta(hours=1)).isoformat()
        receipt = dict(device_id="owner", version="3.0" if other_version else "3.1", build="24", expires_at=old_expiry)
        status = state_dir / "iphone-signing-status.json"
        status.write_text(json.dumps(receipt))
        for label, suffix in [("App", ""), ("Keyboard", ".keyboard"), ("Widgets", ".widgets")]:
            bundle = app if not suffix else app / f"PlugIns/PersonalFlow{label}.appex"
            if pending:
                bundle.mkdir(parents=True, exist_ok=True)
                (bundle / "Info.plist").write_bytes(plistlib.dumps({
                    "CFBundleIdentifier": "com.example.flow" + suffix,
                    "CFBundleVersion": target, "CFBundleShortVersionString": "3.1"}))
                bid = "TEST.com.example.flow" + suffix
                if bad_identity:
                    bid = "TEST.other" + suffix
                ent = {"application-identifier": bid, "com.apple.developer.team-identifier": "TEST"}
                (bundle / "embedded.mobileprovision").write_bytes(plistlib.dumps({
                    "ApplicationIdentifierPrefix": ["TEST"], "ExpirationDate": expiry,
                    "Entitlements": ent}))
                (bundle / "signed.plist").write_bytes(plistlib.dumps(ent))
            (config / (label + ".entitlements")).write_bytes(plistlib.dumps({}))
        scripts = root / "scripts"
        scripts.mkdir()
        for name in ("resign-iphone.sh", "refresh_profiles.py"):
            shutil.copyfile(SCRIPTS / name, scripts / name)
        bin_dir = root / "bin"
        bin_dir.mkdir()
        tools = {
            "codesign": 'if [ "$1" = "-d" ]; then cat "${@: -1}/signed.plist"; fi',
            "security": 'cat "${@: -1}"',
            "xcodebuild": 'touch "$HOME/build-called"; exit 1',
            "osascript": "exit 0",
            "xcrun": 'exec python3 "$HOME/device.py" "$@"',
        }
        for name, body in tools.items():
            tool = bin_dir / name
            tool.write_text("#!/bin/bash\n" + body + "\n")
            tool.chmod(0o700)
        (home / "device.py").write_text("""
import json, os, sys
from pathlib import Path
args = sys.argv[1:]
home = Path.home()
marker = home / "installed"
if "list" in args:
    result = {"devices": [{"identifier": name, "hardwareProperties": {"marketingName": "iPhone", "reality": "physical"}, "connectionProperties": {"pairingState": "paired", "transportType": "localNetwork", "tunnelState": "connected"}} for name in ["owner", "other"]]}
elif "install" in args:
    if args[args.index("--device")+1] != "owner": sys.exit(99)
    marker.touch()
    sys.exit(0)
else:
    if args[args.index("--device")+1] != "owner": sys.exit(99)
    version = os.environ["TARGET"] if marker.exists() and os.environ["READBACK"] == "yes" else os.environ["INSTALLED"]
    result = {"apps": [{"bundleIdentifier": "com.example.flow", "version": "3.1", "bundleVersion": version}]}
out = json.dumps({"result": result})
if "--json-output" in args:
    path = args[args.index("--json-output")+1]
    if path == "-": print(out)
    else: Path(path).write_text(out)
""")
        env = dict(os.environ, HOME=str(home), PATH=str(bin_dir) + ":/usr/bin:/bin",
                   PF_SIGNER_LOCKED="1", TARGET=target, INSTALLED=installed,
                   READBACK="yes" if readback else "no")
        env.pop("PF_IOS_DEVICE", None)
        if override:
            env["PF_IOS_DEVICE"] = "other"
        result = subprocess.run(["/bin/bash", str(scripts / "resign-iphone.sh"), "--auto"],
                                env=env, capture_output=True, text=True)
        return (result.returncode, (home / "installed").exists(),
                (home / "build-called").exists(), json.loads(status.read_text()), app.exists())



class StagedUpdateTests(unittest.TestCase):
    def check(self, expected, **options):
        code, installed, built, receipt, pending = scenario(**options)
        actual = dict(ok=code == 0, installed=installed, built=built,
                      build=receipt["build"], pending=pending)
        self.assertEqual(actual, {**actual, **expected}, options)

    def test_staged_update_installs(self):
        self.check(dict(ok=True, installed=True, built=False, build="25", pending=False))

    def test_unsafe_updates_stop(self):
        for options in (dict(bad_identity=True), dict(shorter=True), dict(override=True),
                        dict(installed="26"), dict(installed="23")):
            with self.subTest(options):
                self.check(dict(ok=False, installed=False, built=False, build="24", pending=True), **options)

    def test_receipt_needs_readback(self):
        self.check(dict(ok=False, installed=True, build="24", pending=True), readback=False)

    def test_nothing_to_install(self):
        for options in (dict(target="24"), dict(pending=False), dict(other_version=True)):
            with self.subTest(options):
                self.check(dict(ok=True, installed=False, built=False, build="24"), **options)

    def test_expired_profile_rebuilds(self):
        self.check(dict(ok=False, installed=False, built=True, build="24", pending=True), stale=True)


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
                [sys.executable, "-B", str(SCRIPTS / "refresh_profiles.py"), "TESTTEAM01", "com.example.flow",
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
