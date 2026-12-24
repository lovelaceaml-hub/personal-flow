"""Call the installer's decisions directly, without fake tools. Made-up devices only."""
import importlib.util
import json
import pathlib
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

    def test_only_a_paired_iphone_in_reach_counts(self):
        others = [phone("simulator", reality="simulated"), phone("tablet", marketingName="iPad"),
                  phone("stranger", pairingState="unpaired"), phone("asleep", tunnelState="unavailable"),
                  phone("gone", transportType="none", tunnelState="disconnected")]
        self.assertIsNone(self.choose(others))
        self.assertEqual(self.choose(others + [phone("wired", transportType="wired", tunnelState="disconnected")]),
                         "wired")
        self.assertEqual(self.choose(others + [phone("typed", marketingName="", productType="iPhone19,4")]), "typed")


if __name__ == "__main__":
    unittest.main()
