# Verification and physical-device checklist

## Automated verification

| Check | Result |
| --- | --- |
| Python unit and process tests | 17 passed. Coverage includes GPX validation and round trip, coordinate bounds, map projection and imagery selection, local library persistence, address result parsing, worker IPC, connection failure and cleanup, and rejecting a simulator binary or missing bundle name in the IPA verifier. |
| Swift core tests | 11 passed on Swift 6.3.2 for Windows. Coverage includes GPX, coordinate validation, route sampling, playback timing, posted driving limits, gradual acceleration, stop pauses, timed flight tracks, persistence, active schedule intervals, overnight overlap, fixed time zones and DST. |
| OpenStreetMap driving data | A live Swift check calculated a public Berlin road route with 42 sections and 4 mapped stops. It verified playback at or below the supplied limits and found pauses at mapped controls. |
| ADS-B Aero flight data | A live Swift check resolved UA2127 to a recorded UAL2127 flight, decoded its 305 GPS points with timestamps, and looked up 12 recorded LAX–EWR tracks by airport pair. |
| Clash Mi loopback profile | The published profile passed configuration validation with the verified Mihomo v1.19.35 Windows executable. The user reported the loopback connected, the developer image mounted, and **Developer service reached** on their iPhone. |
| Windows distributable | Built the x64 EXE and checked the native Qt workspace. Loaded live OpenStreetMap street tiles, USGS close-up imagery and NASA global satellite tiles. Ran live address search, selected and saved a result, ran and stopped an isolated preview, and changed the theme. The 0.3.0 smoke check moved an isolated pin and verified queued USB commands and restoration using a test worker. The USB runtime was installed and its pairing utility matched its release SHA-256. |
| Native vendor archive | Downloaded via upstream release, confirmed SHA-256, inspected arm64 iPhoneOS and simulator entries and C signatures. |
| iOS application and device package | [GitHub Actions run 51220782359](https://github.com/l33proxy/ipa-iphone/actions/runs/51220782359) built RoutePilot 0.6.0 for the simulator and physical iPhones with Xcode 26.6. All 11 Swift core tests, 8 hosted simulator tests and 1 simulator UI test passed. The hosted tests verify pin confirmation, background hold and reconnection with a test link. A local session check verified starting a drive from an active pin and saving the same driving route for schedules. The downloaded arm64 iPhoneOS IPA passed metadata and checksum checks in Windows. |
| Build diagnostics | The iOS build uses Swift 5 language mode. Xcode reports a Swift 6 migration warning for the Core Location delegate. The upstream simulator archive also reports its newer simulator deployment target. The release device archive linked and passed the required structure check. |
| USB probe in this session | Apple’s USB service responded to the Windows worker. It returned zero connected iPhones during the latest check. |
| Physical iPhone | The user reported a successful developer-service connection. End-to-end playback, scheduling, and restoration on the new build have not been independently verified. |

## Record each test setup

Record iPhone model, iOS version and build, RoutePilot version, wired or untethered mode, VPN provider and version, and test date. Keep the exported diagnostic log separate from pairing files and VPN credentials.

| Scenario | Procedure and expected observation | Status |
| --- | --- | --- |
| IPA installation over USB | In iloader choose **Import IPA**, select the verified archive, complete personal signing, and open RoutePilot on the iPhone. | Pending |
| Pairing picker and USB file sharing | In Apple Devices copy a pairing file into **Files → RoutePilot**. Open RoutePilot’s **Import RemotePairing file**, select the transfer in **On My iPhone → RoutePilot**, and confirm import. Delete the transfer copy. | Pending |
| USB and Trust | On an unlocked phone confirm Trust, detect USB, inspect iOS/model, prepare Apple DDI, then probe DVT. | Pending |
| USB fixed position | Send a coordinate you can distinguish from your actual location. Verify Apple Maps or a test app reports it, then restore and confirm a fresh real fix. | Pending |
| USB route and cancel | Play a short GPX route and stop it before the end. Verify progress in your test app and GPS restoration. Repeat by disconnecting USB mid-route and restoring after reconnect. | Pending |
| Untethered Wi-Fi | Pair and mount once, enable a local VPN with Wi-Fi joined, disconnect USB, probe, set a point and restore. | Pending |
| Confirm location updates | With a fixed device session active, select a second map point and verify that the applied marker stays put. Tap **Update Location**, verify the new point and the continuing session timer, then restore. | Pending |
| Drive Now and scheduled drive | Calculate a drive with mapped controls, start it, and observe acceleration, braking, and stops. Save it through **Save and Schedule** and verify the scheduled run uses the same route. | Pending |
| Recorded flight replay | Search by a flight number or airport pair, load one track, and play it immediately or save it to a schedule. Confirm the reported GPS coordinates follow the displayed track and restore at the end. | Pending |
| Wi-Fi only | Disable cellular data and repeat the Wi-Fi test, including a route and schedule launch. Verify MapKit features separately from local DVT. | Pending |
| Cellular-only cold connection | Restore first, unplug USB, disable Wi-Fi in Settings, and leave the VPN enabled. Start RoutePilot fresh and run diagnostics. Record timeout or success. Only if the handshake succeeds, send one point and clear it. | Pending |
| Wi-Fi to cellular change | While running a short device test on Wi-Fi, disable Wi-Fi. Record whether a new probe is possible after restoring. Return to Wi-Fi to recover if needed. | Pending |
| App switching | Apply a fixed point with background location permission. Open another app for at least two minutes and check the reported position. Return to RoutePilot, check that the session timer continued, move the pin, and restore GPS. | Pending on 0.5.0. The user reported that 0.4.0 restored GPS on app switch. |
| Screen lock / suspension | Apply a pin, lock the screen, wait, and unlock. Check that the last applied point is still active or that RoutePilot re-applies it on return. Verify restoration after **Restore GPS**. | Pending |
| VPN disconnection | End the VPN profile during a test. Return to RoutePilot, reconnect the VPN, then restore. Verify the real fix or restart the phone if necessary. | Pending |
| iPhone restart | Restart after a test interruption. Verify the real GPS fix, acknowledge recovery, then retry diagnostics after mounting a DDI if needed. | Pending |
| iOS update | Update a test device, check Developer Mode and VPN permissions, and verify whether the existing pairing record and developer image still work. Re-pair and remount if needed. | Pending |
| Scheduler, notifications and DST | Schedule overlapping sessions, create an overnight session, change the system zone, tap a scheduled notification and inspect the history after explicit launch. | Pending |
| Foreground scheduled playback | Schedule **iPhone GPS while app is open**, enable **Keep screen awake in RoutePilot**, and observe route playback at the start time. Check that a second run does not start within the same occurrence. Repeat with the screen locked and use the reminder to launch. | Pending |
| Invalid pairing / failed loopback | Try a non-pairing test plist and a stopped VPN. Confirm error messages and that the app allows isolated playback without a developer connection. | Pending |
| Accessibility | Test VoiceOver, larger Dynamic Type, landscape, keyboard focus and Dark Mode. | Pending |
| Restore in both modes | Issue an explicit Restore command, obtain a fresh fix, and compare against a known actual location. | Pending |

Only mark a physical row passed after seeing its expected behavior on the recorded hardware. Restart and verify Maps if any device-wide session cannot be cleared.
