"""verify.sh leaves out the iPhone build and the simulator once a Swift suite has failed.

The script runs in a copy with stand-ins for swift, xcodebuild, xcrun, plutil and python3, so nothing is compiled
and no Apple tool is needed.
"""
import os
import pathlib
import shutil
import subprocess
import tempfile
import unittest

SCRIPTS = pathlib.Path(__file__).resolve().parents[1]
PACKAGES = ("shared/PersonalFlowContracts", "mac-app", "ios/KeyboardCore", "ios/AppCore")

# Fails in the package named by FAILING_SUITE, the way a test file that does not compile does.
SWIFT = """#!/bin/bash
echo "swift $(basename "$PWD") $*" >> "$CALLS"
case " $* " in *" --show-bin-path "*) echo /nowhere; exit 0 ;; esac
if [ "$(basename "$PWD")" = "$FAILING_SUITE" ]; then echo "error: cannot find 'missing' in scope"; exit 1; fi
echo "Test run with 3 tests in 1 suite passed after 0.1 seconds."
"""
RECORD = """#!/bin/bash
echo "{name} $*" >> "$CALLS"
exit {code}
"""


class VerifyStopsEarlyTests(unittest.TestCase):
    def setUp(self):
        self.root = pathlib.Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.root, ignore_errors=True)
        (self.root / "scripts").mkdir()
        for name in ("verify.sh", "swift-scratch.sh"):
            shutil.copy(SCRIPTS / name, self.root / "scripts" / name)
        for package in PACKAGES:
            (self.root / package).mkdir(parents=True)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.calls = self.root / "calls"
        self.calls.write_text("")
        self.tool("swift", SWIFT)
        # xcodebuild fails here: the app it would make does not exist. Only whether it was asked matters.
        self.tool("xcodebuild", RECORD.format(name="xcodebuild", code=1))
        self.tool("xcrun", RECORD.format(name="xcrun", code=0))
        self.tool("plutil", "#!/bin/bash\nexit 0\n")
        # The script's own Python checks, these tests among them, are not what is tested here.
        self.tool("python3", "#!/bin/bash\nexit 0\n")
        subprocess.run(["git", "init", "-q"], cwd=self.root, check=True)

    def tool(self, name, text):
        path = self.bin / name
        path.write_text(text)
        path.chmod(0o755)

    def verify(self, failing, *args):
        env = dict(os.environ, PATH=f"{self.bin}:/usr/bin:/bin", CALLS=str(self.calls), FAILING_SUITE=failing,
                   MAC_BUILD_LOCKED="1", PF_SCRATCH_ROOT=str(self.root / "scratch"), TMPDIR=str(self.root),
                   GIT_CONFIG_GLOBAL="/dev/null")
        env.pop("PF_SWIFT_JOBS", None)
        result = subprocess.run(["/bin/bash", str(self.root / "scripts/verify.sh"), *args], cwd=self.root, env=env,
                                capture_output=True, text=True, timeout=120)
        return result, self.calls.read_text()

    def test_a_failed_suite_skips_the_iphone_build_and_the_simulator(self):
        result, calls = self.verify("KeyboardCore", "--simulator", "MADE-UP-DEVICE")
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("  FAIL swift test: ios/KeyboardCore", result.stdout)
        # The other suites still ran, so one run shows every failing test.
        for package in ("shared/PersonalFlowContracts", "mac-app", "ios/AppCore"):
            self.assertIn(f"  OK   swift test: {package} (3 passed)", result.stdout)
            self.assertIn(f"swift {pathlib.Path(package).name} test", calls)
        self.assertIn("  SKIP iOS app build: a Swift suite failed", result.stdout)
        self.assertIn("  SKIP iOS Simulator self-test: a Swift suite failed", result.stdout)
        self.assertNotIn("xcodebuild", calls)
        self.assertNotIn("simctl", calls)
        self.assertIn("== Personal Flow verification: RED ==", result.stdout)

    def test_passing_suites_still_build_the_iphone_app(self):
        result, calls = self.verify("none")
        for package in PACKAGES:
            self.assertIn(f"  OK   swift test: {package} (3 passed)", result.stdout)
        self.assertNotIn("SKIP", result.stdout)
        self.assertIn("xcodebuild -project ios/PersonalFlow.xcodeproj", calls)


if __name__ == "__main__":
    unittest.main()
