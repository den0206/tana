"""Exercise build arguments and reject invalid DMG inputs without signing credentials."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


class PackagingTests(unittest.TestCase):
    def test_build_defaults_and_distribution_overrides(self):
        with tempfile.TemporaryDirectory() as directory:
            temporary = Path(directory)
            mock = temporary / "xcodebuild"
            mock.write_text('#!/usr/bin/env python3\nimport json, os, sys\n'
                            'open(os.environ["ARGUMENT_LOG"], "w").write(json.dumps(sys.argv[1:]))\n')
            mock.chmod(0o755)
            environment = os.environ.copy()
            for name in ("CONFIG", "SIGN_IDENTITY", "MARKETING_VERSION", "BUILD_NUMBER"):
                environment.pop(name, None)
            environment.update(PATH=f"{temporary}:{environment['PATH']}",
                               ARGUMENT_LOG=str(temporary / "arguments.json"))
            for overrides, configuration in [({}, "Debug"), ({
                "CONFIG": "release", "SIGN_IDENTITY": "Developer ID Application: Test (TEAM)",
                "MARKETING_VERSION": "1.2.3", "BUILD_NUMBER": "12.2"}, "Release")]:
                subprocess.run(["/bin/bash", str(ROOT / "scripts/build-app.sh")],
                               env=environment | overrides, check=True, capture_output=True)
                arguments = json.loads((temporary / "arguments.json").read_text())
                self.assertEqual(arguments[arguments.index("-configuration") + 1], configuration)
                if overrides:
                    self.assertIn("CODE_SIGN_IDENTITY=" + overrides["SIGN_IDENTITY"], arguments)
                    self.assertIn("MARKETING_VERSION=1.2.3", arguments)
                    self.assertIn("CURRENT_PROJECT_VERSION=12.2", arguments)
                    self.assertIn("CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO", arguments)
                else:
                    self.assertFalse(any(arg.startswith("CODE_SIGN_IDENTITY=") for arg in arguments))

    def test_missing_bundle_is_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            result = subprocess.run(["/bin/bash", str(ROOT / "scripts/make-dmg.sh"),
                                     directory + "/missing.app", directory + "/test.dmg"],
                                    capture_output=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse(Path(directory, "test.dmg").exists())


if __name__ == "__main__":
    unittest.main()
