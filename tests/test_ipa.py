from pathlib import Path
import plistlib
import struct
import tempfile
import unittest
import zipfile

from scripts.verify_ipa import validate_macho, verify


class VerifierTests(unittest.TestCase):
    def test_ios_platform_checked_even_for_arm64_simulator(self):
        header = struct.pack("<8I", 0xFEEDFACF, 0x0100000C, 0, 2, 1, 24, 0, 0)
        command = lambda platform: struct.pack("<6I", 0x32, 24, platform, 0, 0, 0)
        validate_macho(header + command(2))
        with self.assertRaises(ValueError):
            validate_macho(header + command(7))

    def test_ipa_requires_bundle_name_even_with_display_name(self):
        info = {
            "CFBundleDisplayName": "RoutePilot",
            "CFBundleExecutable": "RoutePilot",
            "CFBundleIdentifier": "org.routepilot.app",
            "CFBundlePackageType": "APPL",
            "CFBundleSupportedPlatforms": ["iPhoneOS"],
        }
        with tempfile.TemporaryDirectory() as directory:
            ipa_path = Path(directory) / "RoutePilot.ipa"
            with zipfile.ZipFile(ipa_path, "w") as ipa:
                ipa.writestr("Payload/RoutePilot.app/Info.plist", plistlib.dumps(info))

            with self.assertRaisesRegex(ValueError, "CFBundleName"):
                verify(ipa_path)
