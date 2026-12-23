# RoutePilot

RoutePilot is a GPS development and testing tool for an iPhone you own. The Windows map workspace provides address search, street and satellite maps, saved places, GPX route editing, isolated previews, and trusted USB device testing. The SwiftUI app can also run isolated previews and open a paired Apple developer session through a compatible on-device loopback VPN.

| Component | Includes |
| --- | --- |
| Windows | Interactive map, address and coordinate search, street and satellite layers, saved and recent places, GPX routes and playback, local backup and display settings, USB pairing, developer diagnostics and GPS restoration |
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

iPhone routes use fixed speed or route estimates. Drive Now plans a route between two points and plays it with smooth acceleration, mapped speed limits, and simulated waits at mapped signs and signals. Find a Flight fetches recorded ADS-B Aero GPS tracks by callsign or airport pair. Both trip types can start immediately or be saved to a schedule. Flight replay uses recorded timing and interpolates gaps marked in the route metadata. GPX interchange preserves coordinates and names. JSON library backups preserve route timing, schedules, and location history. Pairing material stays in separate, protected storage and is excluded from exports. MapKit features, road planning, and flight lookups use their respective online services. Saved trips replay locally.

On Windows, visible street tiles come from OpenStreetMap. Satellite mode uses USGS high-detail coverage in the contiguous United States and NASA Blue Marble regional imagery globally. Submitting an address uses Photon. Coordinate entry, local GPX files, and USB commands work independently of place search.

An active iPhone GPS session shows elapsed time and can hold its last position while you switch apps. Route movement pauses and resumes on return. During an active session, the optional background hold compares current iOS location updates with the applied test point. Those updates are used in memory for reset detection. **Restore GPS** stops monitoring and clears the developer position.

Schedules use named time zones and support overnight intervals. New schedules start on iPhone GPS while RoutePilot is open, and keeping the screen awake is enabled while automatic schedules are waiting. Tapping the reminder reopens RoutePilot and starts the route during its scheduled window. Device restart provides a recovery path if iOS interrupted restoration.

RoutePilot source is available under [GPL-3.0](LICENSE). See [third-party notices](THIRD_PARTY_NOTICES.md) for component licenses.
