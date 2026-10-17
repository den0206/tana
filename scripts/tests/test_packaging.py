"""Exercise build arguments and reject invalid DMG inputs without signing credentials."""
import json
import datetime
import hashlib
import importlib.util
import plistlib
import textwrap
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


class PackagingTests(unittest.TestCase):
    def test_release_profile_must_match_team_app_certificate_and_expiry(self):
        workflow = (ROOT / '.github/workflows/release.yml').read_text()
        check = textwrap.dedent(workflow.split("          python3 - <<'PYPROFILE'\n", 1)[1].split('          PYPROFILE', 1)[0])
        certificate = b'fixture-certificate'
        profile = {'TeamIdentifier': ['TEST123456'],
                   'Entitlements': {'com.apple.application-identifier': 'TEST123456.com.den0206.tana'},
                   'ExpirationDate': datetime.datetime(2099, 1, 1), 'DeveloperCertificates': [certificate]}
        for changes, accepted in [({}, True), ({'TeamIdentifier': ['OTHER']}, False),
                                   ({'Entitlements': {'com.apple.application-identifier': 'TEST123456.other'}}, False),
                                   ({'ExpirationDate': datetime.datetime(2000, 1, 1)}, False),
                                   ({'DeveloperCertificates': [b'other']}, False)]:
            with self.subTest(changes=changes), tempfile.TemporaryDirectory() as directory:
                Path(directory, 'profile.plist').write_bytes(plistlib.dumps(profile | changes))
                environment = os.environ | {'RUNNER_TEMP': directory, 'APPLE_TEAM_ID': 'TEST123456',
                                             'MAS_SIGN_IDENTITY': hashlib.sha1(certificate).hexdigest().upper()}
                result = subprocess.run(['python3', '-c', check], env=environment, capture_output=True)
                self.assertEqual(result.returncode == 0, accepted, result.stderr)

    def test_changelog_notes_and_cut(self):
        spec = importlib.util.spec_from_file_location('release_changelog', ROOT / 'scripts/release-changelog.py')
        changelog = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(changelog)
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory, 'CHANGELOG.md')
            path.write_text('# Changelog\n\n## [Unreleased]\n\n### Added\n\n- New.\n\n## [0.1.0] - 2026-10-17\n\n- Old.\n')
            changelog.main(['cut', '0.2.0', '2026-11-01'], path)
            changelog.main(['cut', '0.2.0', '2026-11-02'], path)
            self.assertEqual(path.read_text(), '# Changelog\n\n## [Unreleased]\n\n## [0.2.0] - 2026-11-01\n\n'
                             '### Added\n\n- New.\n\n## [0.1.0] - 2026-10-17\n\n- Old.\n')
            with self.assertRaises(SystemExit):
                changelog.main(['notes'], path)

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
