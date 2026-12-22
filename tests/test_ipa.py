import struct
import unittest

from scripts.verify_ipa import validate_macho


class VerifierTests(unittest.TestCase):
    def test_ios_platform_checked_even_for_arm64_simulator(self):
        header = struct.pack("<8I", 0xFEEDFACF, 0x0100000C, 0, 2, 1, 24, 0, 0)
        command = lambda platform: struct.pack("<6I", 0x32, 24, platform, 0, 0, 0)
        validate_macho(header + command(2))
        with self.assertRaises(ValueError):
            validate_macho(header + command(7))
