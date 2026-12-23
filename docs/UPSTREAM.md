# Upstream implementation review

| Project and inspected revision | License or terms | What informed RoutePilot |
| --- | --- | --- |
| [WaypointApp](https://github.com/raph559/WaypointApp/tree/be9a48a88882d934d6a0e2f3e3d97d97396600d9) | AGPL-3.0 | Reviewed DeviceBridge, file protection, developer-image checks, and cellular evidence. Its tested iOS 26 setup reported a failed new developer connection on cellular alone and a separate guided handoff. RoutePilot probes the existing path directly. |
| [t-location](https://github.com/truongkma/t-location/tree/23e2fdd1c8785b81b1e01119114907200bafd4a9) | AGPL-3.0 | Reviewed StikDebug-derived pairing, DDI and session management. Upstream reports Wi-Fi association for starting and warns cellular-only behavior varies. |
| [locsim](https://github.com/Rockykln/locsim/tree/62d2ac1fad554c368f468423f2163f104a5e2d56) | MIT | Reviewed device-link deadlines, scoped handle lifetime, both Apple developer-image formats, and verified idevice distribution. Its cellular claims include its own tunnel and cannot be transferred to RoutePilot. The dependency license inventory is included with attribution. |
| [idevice](https://github.com/jkcoxson/idevice/tree/49e95846aede47a819177fcd51fcfbf92f1087a1) | MIT with transitive notices | Actual iOS native dependency, pinned to **v0.1.68** with SHA-256 verified against the release API and downloaded archive. RoutePilot uses the library’s RemotePairing, image and location APIs. |
| [pymobiledevice3](https://github.com/doronz88/pymobiledevice3/tree/6bad33d4b0a55af10ca1e4884702a4352126e6de) | GPL-3.0 | Actual Windows USB runtime. Verified APIs against the installed pinned PyPI **11.80.1** wheel. Uses usbmux, trusted Lockdown, USB CoreDevice userspace RSD and DVT. |
| [SideStore](https://github.com/SideStore/SideStore/tree/452e5f97796e8feae1725e7b15f4b1b0923c8a08) and [docs](https://docs.sidestore.io/) | AGPL-3.0 for app | External signing option. Reviewed official Windows installation, trust, provisioning refresh, and local VPN prerequisites. |
| [GeoPort iOS](https://github.com/GeoPortApp/geoport-ios/tree/ae4fe2d68345e0f106dcf88a5867ba17adfeffff) | Proprietary | Public feature and interface reference only. |
| [Vanish Mobile](https://getvanish.app/) | Proprietary | Public description of pin placement, route scheduling, held locations, and the explicit Stop control. |

RoutePilot uses the normal trusted developer channel, retains a single location session, and explicitly sends a clear before closing when possible. It uses no borrowed WaypointApp, t-location, SideStore, or GeoPort implementation or assets. It uses an external local VPN rather than requiring a paid Network Extension entitlement in the app. Apple image bytes are obtained by the device tooling or supplied separately.

## iPhone session interface

GeoPort’s published light and dark screenshots place GPS status and a time display over the map, with a visible restore control. Vanish’s public guide presents a short search, apply, and stop flow. RoutePilot uses its own status card with elapsed session time, background monitoring permission, and a dedicated **Restore GPS** action. [GeoPort iPhone interface](https://geoport.me/ios.html) · [Vanish Mobile guide](https://getvanish.app/iphone-location-spoofer-without-computer)

Selecting a pin and applying it are separate actions. Search suggestions use Apple's MapKit completer. RoutePilot plans driving tracks with OpenStreetMap road data and plays publicly recorded flight tracks from ADS-B Aero. [MapKit search suggestions](https://developer.apple.com/documentation/mapkit/interacting-with-nearby-points-of-interest) · [ADS-B Aero](https://adsb.aero/)

RoutePilot uses Core Location background updates during an explicitly started iPhone GPS session to observe whether iOS resets the simulated point. It pauses route movement while another app is in front. [Apple’s Core Location background sample](https://developer.apple.com/documentation/mapkit/displaying-an-updating-path-of-a-user-s-location-history)

## Cellular evidence

The upstream observations differ by device, iOS version, VPN implementation and whether an existing session is being maintained. RoutePilot uses the same authenticated connection attempt on Wi-Fi and cellular. A successful diagnostics result on a specific cellular setup provides evidence for that setup. No cellular route run was validated during development in this workspace. The guide includes a test for both cold start and loss of Wi-Fi mid-session.
