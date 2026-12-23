# Changelog

## 0.6.0 for iPhone

- Adds an explicit Update Location action and Apple Maps autocomplete.
- Adds immediate driving routes with speed limits, gradual acceleration and braking, and simulated waits at mapped road controls.
- Adds recorded airline flight lookup and GPS track replay using the public ADS-B Aero archive. Driving and flight routes can be saved to the same scheduler.

## 0.5.0 for iPhone

- Keeps an active iPhone GPS pin when switching apps, with optional background location monitoring and automatic recovery from a detected reset.
- Holds the last route point while away and resumes playback from it on return.
- Shows a running GPS session timer, hold status, and a distinct Restore GPS action on the map.

## 0.4.0 for iPhone

- Starts paired installations in iPhone GPS mode and reconnects on demand.
- Defaults new schedules to iPhone GPS, keeps the screen awake while waiting, and starts an active route from its reminder.
- Prevents duplicate scheduled runs after the first position is applied and keeps failed starts available for manual retry.

## 0.3.0

- Fixed the RemotePairing Files picker and enabled Apple Devices file sharing for transfer copies.
- Added live pin changes within a single developer or isolated session on iPhone and Windows.
- Added travel-time pacing, optional OpenStreetMap road speed limits and drive-then-walk routes.
- Added opt-in schedule launches while RoutePilot is open and the screen is awake.

## 0.2.0

- Rebuilt Windows around a native map workspace with live street and satellite layers, place search, local libraries, GPX, and isolated or USB playback.
- Refined the iPhone map toolbar, address and coordinate search, layer controls and route overlay.
- Added the bundle name that iloader requires to import the IPA.

## Windows installer update

- Added a double-click setup launcher with a process-scoped PowerShell policy.
- Fixed Windows PowerShell 5.1 fallback to an existing Python 3.12 managed by uv.

## 0.1.0

- Added the Windows USB companion with developer session, restore and diagnostic controls.
- Added the SwiftUI app, isolated playback, local developer service integration, route planning, GPX, and a reminder-assisted scheduler.
- Added the signed-by-user IPA build workflow and physical-device validation checklist.
