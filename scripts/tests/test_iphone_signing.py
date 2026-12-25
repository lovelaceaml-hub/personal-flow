"""Call the installer's decisions directly, without fake tools. Made-up devices only."""
import contextlib
import importlib.util
import io
import json
import pathlib
import plistlib
import subprocess
import sys
import tempfile
import unittest

PATH = pathlib.Path(__file__).resolve().parents[1] / "iphone_signing.py"
spec = importlib.util.spec_from_file_location("iphone_signing", PATH)
signing = importlib.util.module_from_spec(spec)
spec.loader.exec_module(signing)


def phone(name, **changes):
    hardware = {"marketingName": "iPhone", "reality": "physical", "udid": "udid-" + name}
    connection = {"pairingState": "paired", "transportType": "localNetwork", "tunnelState": "connected"}
    for key, value in changes.items():
        (hardware if key in hardware or key == "productType" else connection)[key] = value
    return {"identifier": name, "hardwareProperties": hardware, "connectionProperties": connection}


class DeviceTests(unittest.TestCase):
    def choose(self, devices, receipt=None, preferred=""):
        with tempfile.TemporaryDirectory(prefix="test-flow-device-") as tmp:
            folder = pathlib.Path(tmp)
            (folder / "devices.json").write_text(json.dumps({"result": {"devices": devices}}))
            if receipt is not None:
                (folder / "receipt.json").write_text(receipt)
            return signing.device(folder / "devices.json", folder / "receipt.json", preferred)

    def test_the_only_phone_in_reach_is_chosen(self):
        self.assertEqual(self.choose([phone("one")]), "one")
        self.assertIsNone(self.choose([]))

    def test_two_phones_need_a_choice(self):
        with self.assertRaises(SystemExit) as stopped:
            self.choose([phone("one"), phone("two")])
        self.assertIn("PF_IOS_DEVICE", str(stopped.exception))

    def test_the_receipts_phone_is_chosen_among_several(self):
        receipt = json.dumps({"device_id": "two"})
        self.assertEqual(self.choose([phone("one"), phone("two")], receipt), "two")
        # Its phone is away, so nothing is chosen. Another phone never stands in for it.
        self.assertIsNone(self.choose([phone("one")], receipt))

    def test_the_named_phone_wins_over_the_receipt(self):
        receipt = json.dumps({"device_id": "two"})
        self.assertEqual(self.choose([phone("one"), phone("two")], receipt, "one"), "one")
        self.assertEqual(self.choose([phone("one"), phone("two")], receipt, "udid-one"), "one")
        self.assertIsNone(self.choose([phone("two")], receipt, "one"))

    def test_an_unreadable_receipt_names_no_phone(self):
        self.assertEqual(self.choose([phone("one")], "not json"), "one")

    def test_a_family_phone_is_never_taken_for_the_owners(self):
        with tempfile.TemporaryDirectory(prefix="test-flow-device-") as tmp:
            folder = pathlib.Path(tmp)
            (folder / "phones.json").write_text(json.dumps({
                "team": "TESTTEAM01", "bundle": "com.example.family", "group": "group.com.example.family",
                "phones": [{"id": "0000000a", "name": "First", "device": "two"}]}))
            for devices, expected in ([phone("two")], None), ([phone("one"), phone("two")], "one"):
                (folder / "devices.json").write_text(json.dumps({"result": {"devices": devices}}))
                self.assertEqual(signing.device(folder / "devices.json", folder / "none.json", "", folder / "phones.json"), expected)

    def test_only_a_paired_iphone_in_reach_counts(self):
        others = [phone("simulator", reality="simulated"), phone("tablet", marketingName="iPad"),
                  phone("stranger", pairingState="unpaired"), phone("asleep", tunnelState="unavailable"),
                  phone("gone", transportType="none", tunnelState="disconnected")]
        self.assertIsNone(self.choose(others))
        self.assertEqual(self.choose(others + [phone("wired", transportType="wired", tunnelState="disconnected")]),
                         "wired")
        self.assertEqual(self.choose(others + [phone("typed", marketingName="", productType="iPhone19,4")]), "typed")
        self.assertEqual(self.choose(others + [phone("near", transportType="none", tunnelState="available")]), "near")


class ReceiptTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory(prefix="test-flow-receipt-")
        self.addCleanup(folder.cleanup)
        self.folder = pathlib.Path(folder.name)
        self.app = self.folder / "Personal Flow.app"
        self.app.mkdir()
        (self.app / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundleIdentifier": "com.example.flow", "CFBundleVersion": "25", "CFBundleShortVersionString": "3.1"}))
        self.receipt = self.folder / "receipt.json"
        self.receipt.write_text('{"build": "24"}')

    def write(self, build="25", commit="abc123", dirty=""):
        apps = self.folder / "apps.json"
        apps.write_text(json.dumps({"result": {"apps": [
            {"bundleIdentifier": "com.example.flow", "version": "3.1", "bundleVersion": build}]}}))
        printed = io.StringIO()
        with contextlib.redirect_stdout(printed):
            signing.record(self.receipt, "one", "2031-01-08T10:00:00Z", apps, self.app, commit, dirty)
        return printed.getvalue(), json.loads(self.receipt.read_text())

    def test_each_value_lands_under_its_own_name(self):
        printed, receipt = self.write()
        self.assertEqual(printed, "Verified Personal Flow 3.1 build 25 on the iPhone.\n")
        refreshed = receipt.pop("refreshed_at")
        self.assertRegex(refreshed, r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$")
        self.assertEqual(receipt, {"device_id": "one", "expires_at": "2031-01-08T10:00:00Z", "build": "25",
                                   "version": "3.1", "source_commit": "abc123", "source_dirty": False})
        self.assertEqual(signing.hours(self.receipt) > 0, True)
        self.assertEqual([path.name for path in self.folder.iterdir() if path.name.startswith("tmp")], [])

    def test_uncommitted_source_is_marked_and_unknown_source_is_left_out(self):
        self.assertIs(self.write(dirty="1")[1]["source_dirty"], True)
        self.assertNotIn("source_commit", self.write(commit="")[1])

    def test_another_build_on_the_phone_leaves_the_receipt_alone(self):
        with self.assertRaises(SystemExit) as stopped:
            self.write(build="24")
        self.assertIn("did not match", str(stopped.exception))
        self.assertEqual(self.receipt.read_text(), '{"build": "24"}')


class CommandLineTests(unittest.TestCase):
    """What the shell script reads back from each call."""
    def run_module(self, *arguments):
        return subprocess.run([sys.executable, "-B", str(PATH), *arguments], capture_output=True, text=True)

    def test_an_answer_is_printed_and_no_answer_prints_nothing(self):
        with tempfile.TemporaryDirectory(prefix="test-flow-cli-") as tmp:
            folder = pathlib.Path(tmp)
            (folder / "none.json").write_text(json.dumps({"result": {"devices": []}}))
            (folder / "one.json").write_text(json.dumps({"result": {"devices": [phone("one")]}}))
            receipt = str(folder / "missing.json")
            self.assertEqual(self.run_module("device", str(folder / "none.json"), receipt, "").stdout, "")
            self.assertEqual(self.run_module("device", str(folder / "one.json"), receipt, "").stdout, "one\n")
            # Zero is an answer.
            self.assertEqual(self.run_module("newest-build", receipt).stdout, "0\n")
            self.assertEqual(self.run_module("hours", receipt).stdout, "unknown\n")

    def test_an_unknown_command_explains_the_usage(self):
        result = self.run_module("bogus", "x")
        self.assertEqual((result.returncode, result.stdout), (1, ""))
        self.assertIn("Usage:", result.stderr)


if __name__ == "__main__":
    unittest.main()
