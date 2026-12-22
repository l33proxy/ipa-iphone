# RoutePilot

RoutePilot is a local GPS development and testing tool for an iPhone you own. The Windows companion controls an Apple developer location session over trusted USB. The SwiftUI app includes isolated playback and can open a paired Apple developer session through a compatible on-device loopback VPN.

| Component | Includes |
| --- | --- |
| Windows | USB discovery, model/version, Trust pairing, developer-image setup, developer channel check, fixed coordinates, distance-based GPX playback, GPS restore, and redacted diagnostics |
| iPhone | MapKit map and search, coordinate entry and pin placement, saved places, GPX routes, directions, playback, recurring schedules, session history, diagnostics, and data import/export |
| Build | macOS test and physical-device IPA workflow, Windows EXE and ZIP builder, pinned dependency checks, and an IPA verifier |

**Verification** is recorded in [DEVICE_TESTING.md](docs/DEVICE_TESTING.md). This Windows workspace can build the companion. The iOS app requires Xcode for compilation and IPA packaging.

## Start here

- [Installation](docs/INSTALLATION.md) covers the Windows setup, the IPA, and both connection modes.
- [Building](docs/BUILDING.md) explains how to get the IPA from GitHub Actions or build it on a Mac.
- [Troubleshooting](docs/TROUBLESHOOTING.md) includes device and GPS recovery.
- [Upstream review](docs/UPSTREAM.md) records the integrations, versions, and cellular evidence.

## Modes and data

Isolated mode feeds test positions to RoutePilot’s own UI. Device-wide developer mode feeds positions to Apple’s DVT location service. Other apps may receive the developer location and may identify or reject it. Use **Restore normal GPS** and verify a fresh device fix after every device-wide session.

Routes use constant playback speed and sample by distance. GPX track segments import individually. GPX interchange preserves coordinates and names. Speed is configurable in RoutePilot. Routes, saved places, settings, schedules and history live in the app’s local library. An explicit export creates a portable JSON file. An exported JSON library can contain location history. Pairing material stays in separate, protected storage and is excluded from exports. MapKit network features use Apple services. Apple’s image personalization and personal signing may require internet access.

Schedules use fixed named time zones for recurring wall times, handle overnight intervals, and create reminders. Opening a reminder lets you launch the session manually. The app requests short cleanup time when it moves to the background. Device restart provides a recovery path if iOS interrupted restoration.

RoutePilot source is available under [GPL-3.0](LICENSE). See [third-party notices](THIRD_PARTY_NOTICES.md) for component licenses.
