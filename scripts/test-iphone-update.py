"""Exercise the owner installer with isolated files and fake device/signing tools."""
import json
import os
import plistlib
import shutil
import subprocess
import tempfile
from datetime import datetime, timedelta, timezone
from pathlib import Path

SCRIPT = Path(__file__).with_name("resign-iphone.sh")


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
            f"CURRENT_PROJECT_VERSION = {target}\nMARKETING_VERSION = 3.1\nPF_BUNDLE_ID_PREFIX = com.example.flow\n")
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
        shutil.copyfile(SCRIPT, scripts / "resign-iphone.sh")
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


def main():
    code, installed, built, receipt, pending = scenario()
    assert code == 0 and installed and not built and receipt["build"] == "25" and not pending
    for options in (dict(bad_identity=True), dict(shorter=True), dict(override=True),
                    dict(installed="26"), dict(installed="23")):
        code, installed, built, receipt, pending = scenario(**options)
        assert code != 0 and not installed and not built and receipt["build"] == "24" and pending, options
    code, installed, built, receipt, pending = scenario(readback=False)
    assert code != 0 and installed and not built and receipt["build"] == "24" and pending
    code, installed, built, receipt, pending = scenario(target="24")
    assert code == 0 and not installed and not built and receipt["build"] == "24"
    code, installed, built, receipt, pending = scenario(pending=False)
    assert code == 0 and not installed and not built and receipt["build"] == "24"
    code, installed, built, receipt, pending = scenario(stale=True)
    assert code != 0 and not installed and built and receipt["build"] == "24" and pending
    code, installed, built, receipt, pending = scenario(other_version=True)
    assert code == 0 and not installed and not built and receipt["version"] == "3.0" and pending
    print("Owner staged update, identity, expiry, readback, targeting and skip checks passed.")


if __name__ == "__main__":
    main()
