# Install and use RoutePilot

## Windows 11

1. Extract the **RoutePilot-Windows.zip** package to a folder. Keep the EXE, setup script, and lock file together for the first setup.
2. Install the [Apple Devices app](https://apps.microsoft.com/detail/9np83lwlpz9k) or [iTunes for Windows](https://support.apple.com/106372). Open it once and verify it recognizes an unlocked, USB-connected iPhone. Confirm **Trust This Computer** on the phone and enter its passcode.
3. For USB testing, install [Python 3.12 for Windows](https://www.python.org/downloads/release/python-31210/) using the **Windows installer (64-bit)** with the **Python launcher** enabled. An existing Python 3.12 managed by uv also works. The portable map workspace opens without Python or an iPhone.
4. Double-click **Windows-Setup.cmd** in the extracted package. It opens Windows PowerShell with `RemoteSigned` for that process, installs pinned packages, and verifies the pairing utility. If you prefer to run setup from PowerShell, open it in the extracted folder and run:

   ```powershell
   powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File .\Windows-Setup.ps1
   ```

   If Windows reports that the verified RoutePilot script was downloaded and is unsigned, right-click **Windows-Setup.ps1**, choose **Properties → Unblock**, then run **Windows-Setup.cmd** again. A policy enforced by your organization still applies.

5. Open **RoutePilot-Windows.exe**, choose **Connection → Detect USB → Pair / Trust**, and confirm any Trust prompt on the phone. Select **Mount developer image** and **Probe developer service**. The pinned pymobiledevice3 library selects the image. Internet access may be needed to download it and personalize it through Apple.
6. In **Map**, search for an address, enter coordinates, or click the map. Choose **Street** or **Satellite**. Select **iPhone · USB** and **Apply to iPhone**, or import a GPX track in **Routes** and choose **Play on iPhone**. Click a new destination during a fixed test to move the test pin. Keep USB connected until you select **Restore GPS** and see a real fix in Apple Maps. Start with **Isolated preview** to try the workflow on the Windows map.

## Get and sign the IPA

Use the supplied **RoutePilot.ipa** or download the [RoutePilot 0.6.0 GitHub artifact](https://github.com/l33proxy/ipa-iphone/actions/runs/51220782359/artifacts/17616116881) and extract its ZIP. The IPA targets arm64 iPhones on iOS 17.4 or later and needs personal signing before installation. Follow [Building](BUILDING.md) when compiling your own IPA.

If upgrading, use the same Apple Account and installer to keep the existing app data when iOS allows it. Before deleting an old installation, export the library from **Settings → Export backup**. You will need to reimport the pairing record after deletion.

### Direct USB installation with iloader

This works when LocalDevVPN is unavailable. Connect and unlock the iPhone on Windows, confirm **Trust** on the phone, and use the [official Windows iloader](https://iloader.app/). Sign in with your Apple Account, select your iPhone, choose **Import IPA**, and select **RoutePilot.ipa**. Follow iOS’s developer-app trust prompt if shown. Repeat the cable installation before your free provisioning expires if you continue to use USB signing.

### Install and refresh with SideStore

1. If SideStore is already installed, continue to the next step. Otherwise install [iloader](https://iloader.app/) on Windows. Connect and unlock the iPhone and confirm the Trust prompt. Follow SideStore’s [Windows prerequisites](https://docs.sidestore.io/docs/installation/prerequisites) and [install guide](https://docs.sidestore.io/docs/installation/install.html). In iloader, choose **Install SideStore (Stable)**. Use the same Apple Account when SideStore asks you to sign in. Follow the developer-app trust step for your iOS version.
2. Ensure iOS **Settings → Privacy & Security → Developer Mode** is enabled. Enabling it can require a restart, confirmation, and passcode. Join Wi-Fi and connect the compatible local VPN required by your SideStore setup.
   - If you have LocalDevVPN, connect it from its app.
   - If LocalDevVPN is unavailable, use an existing WireGuard installation with a [SideStore-compatible tunnel](https://docs.sidestore.io/docs/advanced/alternative#wireguard). In SideStore versions that expose **Settings → User Customizations**, enable **EMProxy (WireGuard) Server**, restart SideStore, and use **Export WireGuard Config**. Import the resulting file as its own tunnel and turn it on in WireGuard. Availability depends on the SideStore and iOS versions.
3. Copy the IPA to Files. In SideStore, open **My Apps**, tap **+**, select **RoutePilot.ipa**, and let SideStore sign and install it. Open RoutePilot after installation.
4. Apple free Personal Team provisioning expires after **7 days**. In SideStore, refresh both SideStore and RoutePilot before expiry, using the Wi-Fi and VPN setup specified by SideStore. If SideStore itself expires, repeat setup from Windows. RoutePilot itself has no login. [Apple Personal Team limits](https://developer.apple.com/help/account/basics/about-your-developer-account/)

## Prepare phone-only developer sessions

### Install the developer loopback on iPhone

Install the free **Clash Mi** app by Supernova Nebula LLC. On Wi-Fi, open **Clash Mi → + → Add Profile Link**. Paste the [RoutePilot loopback profile URL](https://raw.githubusercontent.com/l33proxy/ipa-iphone/main/docs/RoutePilot-Loopback.yaml), name it **RoutePilot Loopback**, and tap **Add**. Select that profile and tap **Connect**. Tap **Allow** if iOS asks to add a VPN configuration. Select Clash Mi as the active VPN if another VPN is running. The profile routes the developer address `10.7.0.1` back to your own iPhone. [Clash Mi on the App Store](https://apps.apple.com/app/id6744321968) · [Clash Mi loopback setup reference](https://iamgasgass.github.io/iLoaderX/loopback.html)

### Pair once and verify with USB disconnected

1. Connect and unlock the phone on Windows. In RoutePilot’s **Connection** tab choose **Open pairing utility** under **Phone setup**. Select the USB iPhone in **idevice_pair**, choose **Remote pairing → Create**, then choose **Save to file…**. Confirm any matching code or pairing prompt shown by your own iPhone. Use a **RemotePairing** record, usually a `.mobiledevicepairing` file. The ordinary USB Lockdown record serves a different protocol. [idevice_pair v1.2.0 usage](https://github.com/jkcoxson/idevice_pair/tree/v1.2.0)
2. Leave USB connected and open **Apple Devices** on Windows. Select your iPhone, open **Files**, and drag the record onto **RoutePilot**. On the iPhone, open **RoutePilot → Connection → Import RemotePairing file**. In the picker, choose **Browse → On My iPhone → RoutePilot**, then tap the record. Wait for **Pairing file imported** and delete the transfer copy from Files. RoutePilot keeps its imported copy in protected storage. [Apple Devices file sharing](https://support.apple.com/en-us/120402)
3. Mount the developer image using the Windows companion while USB is attached, or prepare an extracted compatible Apple image folder and use **Connection → Mount developer image from Files**. On supported iOS 17.4–26 devices the folder contains Apple’s `Image.dmg`, `Image.dmg.trustcache`, and `BuildManifest.plist`. The iOS 27 path expects Apple Cryptex1 assets. The exact device and OS must be supported by the image. The Windows mount is the simplest first attempt.
4. Join Wi-Fi and enable **RoutePilot Loopback** in Clash Mi. Allow RoutePilot local network access if prompted. If you already have a working developer loopback VPN, you can use its configuration for **10.7.0.1** instead.
5. In RoutePilot, **Connection → Run connection diagnostics**. The default RemotePairing port is **49152**. Enter a different local service port only if your own VPN or pairing tooling identifies one. A successful probe reaches the Apple developer location channel.
6. Restore any Windows test first. Unplug USB and run diagnostics on the iPhone once to confirm the setup. With a saved pairing record, RoutePilot defaults to **Use iPhone GPS** and reconnects when you start a point or route. Keep RoutePilot open during route playback. Use **Restore normal GPS** before disconnecting the VPN.
7. For cellular-only verification, restore first, unplug USB, turn off Wi-Fi in Settings, keep the loopback VPN enabled, and run diagnostics again using [the physical-device checklist](DEVICE_TESTING.md). Rejoin Wi-Fi if iOS makes the local service unreachable. RoutePilot has no server or PC dependency during a functioning phone-only session.

## Move a pin or play a scheduled route

1. On **Map**, tap the search bar and start typing an address or place. Apple Maps suggestions appear as you type. Choose a result or tap the map to select a destination, then tap **Apply to iPhone**. When prompted, choose **Allow While Using App** so RoutePilot can monitor the applied GPS location during an active session. The session card shows elapsed time and background permission status. To move a fixed pin, select a different destination and tap **Update Location**. Use **Restore GPS** to end the session.
2. On **Routes**, create a route and add waypoints. Choose **Driving**, **Walking**, or **Drive, then walk**. For the mixed mode, use at least three waypoints. The second-to-last is where driving ends, and the final waypoint is where walking ends. Tap **Calculate directions** and **Save**.
3. For posted driving limits, enable **Use mapped road speed limits** before calculating. The optional public Valhalla service receives the driving waypoints and returns road geometry and available OpenStreetMap limits. Playback caps speed on sections with a mapped limit and uses your selected pace where no limit is available. Apple Maps provides estimated travel times for its driving and walking routes. Saved routes play without fetching directions again. GPX interchange keeps the name and coordinates. Use **Export backup** to preserve timing settings and schedules.
4. On **Schedule**, tap **+**, choose a saved route, pick the dates and times, and tap **Save**. New schedules default to **iPhone GPS while app is open**. RoutePilot keeps the screen awake while enabled automatic schedules are waiting, unless you turn off **Keep screen awake for schedules** in Settings. Set **Launch** to **iPhone GPS while app is open** on any existing reminder-only schedule you want to run automatically.
5. Switch apps with **Settings → Keep GPS when switching apps** enabled to hold the active pin. Route playback pauses at the last applied point and resumes when you return. Press **Switch to pin** in the map if you want to end route movement and choose a new hold point. iOS may interrupt an active hold if it terminates RoutePilot or the developer tunnel disconnects. [Apple’s background location example](https://developer.apple.com/documentation/mapkit/displaying-an-updating-path-of-a-user-s-location-history)
6. If the phone is locked or RoutePilot is closed when a schedule comes due, tap its reminder before the scheduled end. RoutePilot opens and starts the route if its window is still active. An automatic schedule can also start when you reopen RoutePilot within the window. RoutePilot sends the restore command when playback or the window ends, once iOS allows it to run. [Apple’s iOS timer and background guidance](https://developer.apple.com/forums/thread/127444)

## Drive now or replay a flight

1. On **Map → Trips → Drive Now**, choose **From** and **To**, then tap **Calculate drive**. Choose **Drive Now** to start or **Save and Schedule** to use the same route later. Playback accelerates and brakes smoothly, caps speed where OpenStreetMap supplies a limit, and uses short simulated pauses at mapped signs and signals. The app shows coverage for the calculated route. Signal phases and waits are simulated. [Valhalla speed data](https://valhalla.github.io/valhalla/concepts/speeds/)
2. On **Map → Trips → Find a Flight**, enter an airline flight number or callsign, or both airport codes. Tap **Find recorded flights**, choose the record with the dates and airports you want, and tap **Fly Now** or **Save and Schedule**. The archive covers its latest seven days and can contain partial tracks. RoutePilot replays the available GPS positions at their recorded pace and interpolates gaps indicated in the route details. [ADS-B Aero archive](https://adsb.aero/)

## Remove RoutePilot

Restore GPS, confirm a fresh location in Apple Maps, and export your library if you want a copy. Remove the pairing record in **Connection**, then delete RoutePilot on iOS. Delete remaining transfer copies and backups if you no longer need them. Keep SideStore, LocalDevVPN or your WireGuard profile if another app uses them.

On Windows, close the companion and delete its extracted folder. Remove the **RoutePilot** folder under **%LOCALAPPDATA%** to uninstall the Python virtual environment and pairing utility. The app does not remove Apple Devices, iTunes, Python, or computer trust. To revoke existing trust, use iOS’s **Reset Location & Privacy** command, then pair required tools again.
