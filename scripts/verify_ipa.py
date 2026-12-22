"""Verify that the ZIP contains an unsigned physical-device iOS application."""
from pathlib import PurePosixPath
import plistlib
import struct
import sys
import zipfile


def validate_macho(binary):
    magic, cpu, _, kind, command_count, command_bytes, _, _ = struct.unpack_from("<8I", binary)
    if magic != 0xFEEDFACF or cpu != 0x0100000C or kind != 2:
        raise ValueError("Expected a thin arm64 Mach-O executable.")
    offset = 32
    end = offset + command_bytes
    if end > len(binary):
        raise ValueError("Truncated Mach-O commands.")
    platforms = set()
    for _ in range(command_count):
        command, size = struct.unpack_from("<2I", binary, offset)
        if size < 8 or offset + size > end:
            raise ValueError("Invalid Mach-O load command.")
        if command == 0x32:
            if size < 24:
                raise ValueError("Invalid LC_BUILD_VERSION.")
            platforms.add(struct.unpack_from("<I", binary, offset + 8)[0])
        offset += size
    if platforms != {2} or offset != end:
        raise ValueError(f"Expected iOS-device platform 2. Found {platforms}.")


def verify(path):
    prefix = "Payload/RoutePilot.app/"
    with zipfile.ZipFile(path) as ipa:
        names = ipa.namelist()
        if not names or len(names) != len(set(names)) or ipa.testzip():
            raise ValueError("Corrupt or ambiguous IPA archive.")
        for name in names:
            if ((name != "Payload/" and not name.startswith(prefix))
                    or ".." in PurePosixPath(name).parts or "\\" in name):
                raise ValueError(f"Unexpected IPA member: {name}")
            if "_CodeSignature" in PurePosixPath(name).parts or name.endswith("embedded.mobileprovision"):
                raise ValueError("Expected an app without provisioning or bundle signature.")
        info = plistlib.loads(ipa.read(prefix + "Info.plist"))
        if (info.get("CFBundlePackageType") != "APPL" or info.get("CFBundleIdentifier") != "org.routepilot.app"
                or info.get("CFBundleSupportedPlatforms") != ["iPhoneOS"]):
            raise ValueError("Incorrect iOS application metadata.")
        if info.get("CFBundleExecutable") != "RoutePilot":
            raise ValueError("Unexpected CFBundleExecutable.")
        if info.get("CFBundleName") != "RoutePilot":
            raise ValueError("Expected CFBundleName to be RoutePilot for IPA installers.")
        validate_macho(ipa.read(prefix + "RoutePilot"))
        for asset in ["Assets.car", "THIRD_PARTY_NOTICES.md", "IDEVICE_LICENSES.md", "LICENSE"]:
            if prefix + asset not in names:
                raise ValueError(f"Missing app resource: {asset}")
    return info["CFBundleShortVersionString"]


if __name__ == "__main__":
    print(f"Verified iPhoneOS arm64 RoutePilot {verify(sys.argv[1])}")
