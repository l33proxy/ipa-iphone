# Troubleshooting

| Symptom | Check |
| --- | --- |
| No USB device | Unlock the iPhone, try a known data cable and direct port, and verify that Apple Devices or iTunes can see it. Restart the Apple Mobile Device Service if it is stopped. |
| Missing Windows runtime | Extract the whole Windows bundle. Double-click **Windows-Setup.cmd** and open RoutePilot again. |
| Running scripts is disabled | Use **Windows-Setup.cmd**, which starts Windows PowerShell with a process-only execution policy. In PowerShell, you can also run `powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File .\Windows-Setup.ps1` from the extracted folder. |
| Trust or pairing failure | Confirm the prompt and passcode on your iPhone. Replug if no prompt arrives. If you reset location/privacy, pair again in any affected apps. |
| iloader says “Failed to get main app name” | Download the current **RoutePilot.ipa** from the installation guide and select it again in **Import IPA**. The original 0.2.0 archive was missing the bundle name required by iloader. |
| Import RemotePairing file does not open Files | Install RoutePilot 0.3.0 or later. Open it once, then copy your RemotePairing record to **RoutePilot** in **Apple Devices → Files**. On the phone, use **Connection → Import RemotePairing file → Browse → On My iPhone → RoutePilot**. |
| Wrong pairing file | RoutePilot for iPhone reads a RemotePairing record for this device. Export a fresh one in idevice_pair and remove transfer copies. |
| Loopback timeout | Join Wi-Fi, select **RoutePilot Loopback** in Clash Mi and check that it says **Connected**. Allow RoutePilot under **Settings → Privacy & Security → Local Network**, then run diagnostics. Check the RemotePairing file and the developer service port if the connection still fails. [Loopback setup](INSTALLATION.md#install-the-developer-loopback-on-iphone) |
| GPS changes back when switching apps | Update to RoutePilot 0.5.0 or later. Turn on **Settings → Keep GPS when switching apps** in RoutePilot. On the iPhone, go to **Settings → Privacy & Security → Location Services → RoutePilot** and select **While Using the App**. Keep the loopback VPN connected. The session card shows **Background location monitoring on** when Core Location updates are enabled. |
| Developer image unavailable | Use **Mount developer image** on Windows with the iPhone unlocked, connected and in Developer Mode. Image personalization may use Apple servers. Update compatible tooling if the iOS or hardware combination needs a newer image. |
| Files mount fails | Select the directory containing the Apple image assets, not the DMG alone. Verify device/build compatibility. Try the Windows mount flow if Files access or personalization fails. |
| Developer service errors after an update | Confirm Developer Mode, VPN configuration and Local Network permission. Recreate the pairing record if necessary and mount a compatible developer image again. |
| App or SideStore expires | Refresh both apps before expiration. After SideStore expiry, reconnect to Windows and repair SideStore using iloader before reinstalling or refreshing RoutePilot. |
| No actual-location marker | Grant When In Use location access and tap the location button. During device-wide testing RoutePilot suppresses its actual-location marker. After restoration, request a new fix. |
| Reminder absent | Allow notifications in iOS Settings and enable reminders in RoutePilot. Open RoutePilot periodically so it can renew the queue of upcoming reminders. A reminder only opens the schedule. |
| Cellular-only timeout | Record the iOS build and VPN provider in the checklist, then join Wi-Fi and retry. An upstream app’s successful result does not establish support for your setup. |

## Get back to normal GPS

1. With the original testing connection still available, select **Restore GPS** on Windows or **Restore normal GPS** in iOS RoutePilot.
2. If the cable or VPN disconnected, reconnect it and retry the restore command. The iPhone app records a pending restore request across launches.
3. Open Apple Maps, request your location, and confirm a fresh real fix. The restore status describes the command result, while Maps verifies the location behavior.
4. If the command fails or the phone still reports the test location, restart the iPhone and check a fresh Maps fix again. On RoutePilot’s Connection screen, acknowledge the restart only after verifying restoration.
5. After restart, unlock the phone before trying to use the protected pairing record. Re-enable the local VPN and run diagnostics. If the developer image was removed by restart, mount it again from Windows or from compatible Apple assets in Files. If an OS update invalidated pairing, create and import a new RemotePairing record.

Windows’s exported diagnostic log contains timestamps and operation names plus error categories. Avoid attaching pairing files, Apple credentials, tunnel configurations, or a RoutePilot library backup to a public report.
