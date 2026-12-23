import Foundation
import Network
import RouteCore
import SwiftUI
import UIKit
import UserNotifications

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var data = Library()
    @Published var selectedTab = 0
    @Published var requestedPlan: UUID?
    @Published var requestedScheduleRoute: UUID?
    @Published private(set) var point: Place?
    @Published var error: String?
    @Published private(set) var testPoint: Point?
    @Published private(set) var previewPath: [Point]?
    @Published private(set) var progress = 0.0
    @Published private(set) var playbackElapsed = 0.0
    @Published private(set) var playbackDuration: Double?
    @Published private(set) var routeSample: RoutePlayback.Sample?
    @Published private(set) var paused = false
    @Published private(set) var busy = false
    @Published private(set) var playing = false
    @Published private(set) var status = "Disconnected"
    @Published private(set) var image = "Unchecked"
    @Published private(set) var path = "Checking"
    @Published private(set) var lastConnection: Date?
    @Published private(set) var pairing: Bool
    @Published private(set) var restoreNeeded: Bool
    @Published private(set) var deviceMode: Bool
    @Published private(set) var sessionTitle: String?
    @Published private(set) var sessionStartedAt: Date?
    @Published private(set) var locationHoldState: LocationHoldState = .off
    @Published var port: String {
        didSet { defaults.set(port, forKey: "routepilot.port") }
    }

    let actual = ActualLocation()
    private var link: any DeviceLocationLink
    private let makeLink: () -> any DeviceLocationLink
    private let locationMonitor: any SessionLocationMonitoring
    private let monitor = NWPathMonitor()
    private var ready = false
    private var task: Task<Void, Never>?
    private var stopping = false
    private var finishing = false
    private enum SessionChange {
        case point(Place)
        case route(String, RoutePlayback)

        var firstPosition: (name: String, point: Point, route: RoutePlayback?, place: Place?)? {
            switch self {
            case .point(let place): return (place.name, place.point, nil, place)
            case .route(let name, let route): return route.points.first.map { (name, $0, route, nil) }
            }
        }
    }
    private var pendingChange: SessionChange?
    private var reapplyPosition = false
    private var lastDeviceWrite: Date?
    private var inBackground = false
    private var pausedForBackground = false
    private var backgroundCleanup: UIBackgroundTaskIdentifier = .invalid
    private var notificationUpdate: Task<Void, Never>?
    private var clock = PlaybackClock()
    private var sessionIsDevice = false
    private var startedOccurrences: [String: Double]
    private var attemptedOccurrences: [String: Double] = [:]
    private var storageDamaged = false
    private let file: URL
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard, libraryFile: URL? = nil, hasPairing: Bool = PairingRecord.exists,
         makeLink: @escaping () -> any DeviceLocationLink = { DeveloperLink() },
         locationMonitor: (any SessionLocationMonitoring)? = nil) {
        self.defaults = defaults
        self.makeLink = makeLink
        link = makeLink()
        self.locationMonitor = locationMonitor ?? SessionLocationMonitor()
        file = libraryFile ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("RoutePilot.json")
        pairing = hasPairing
        restoreNeeded = defaults.bool(forKey: "routepilot.restore")
        lastConnection = hasPairing ? defaults.object(forKey: "routepilot.lastLink") as? Date : nil
        deviceMode = hasPairing && (defaults.object(forKey: "routepilot.deviceMode") as? Bool ?? true)
        port = defaults.string(forKey: "routepilot.port") ?? "49152"
        startedOccurrences = defaults.dictionary(forKey: "routepilot.startedOccurrences") as? [String: Double] ?? [:]
        if hasPairing { status = "Pairing saved. Connects when you start." }
        if FileManager.default.fileExists(atPath: file.path) {
            do { data = try Library.decode(Data(contentsOf: file)) }
            catch {
                storageDamaged = true
                self.error = "The saved library could not be read. Import a backup or reset it in Settings."
            }
        }
        actual.suppress(restoreNeeded)
        self.locationMonitor.onState = { [weak self] in self?.locationHoldState = $0 }
        self.locationMonitor.onFix = { [weak self] in self?.verifyHeldPosition($0) }
        monitor.pathUpdateHandler = { [weak self] path in
            let description: String
            if path.usesInterfaceType(.wifi) { description = "Wi-Fi" }
            else if path.usesInterfaceType(.cellular) { description = "Cellular" }
            else if path.usesInterfaceType(.wiredEthernet) { description = "Ethernet" }
            else { description = path.status == .satisfied ? "Other interface" : "Offline" }
            Task { @MainActor in self?.path = description }
        }
        monitor.start(queue: DispatchQueue(label: "org.routepilot.network"))
    }

    var displayDeviceMode: Bool { sessionTitle == nil ? deviceMode : sessionIsDevice }
    var holdsLocationInBackground: Bool { data.preferences.keepLocationInBackground ?? true }

    var waitsWithScreenAwake: Bool {
        data.preferences.keepScreenAwake ?? data.plans.contains { $0.enabled && $0.startsInForeground }
    }

    var keepsScreenAwake: Bool { sessionTitle != nil || waitsWithScreenAwake }

    func setDeviceMode(_ enabled: Bool) {
        guard !busy, !playing, !restoreNeeded else { return }
        deviceMode = enabled
        defaults.set(enabled, forKey: "routepilot.deviceMode")
    }

    func setLocationHoldEnabled(_ enabled: Bool) {
        modify { $0.preferences.keepLocationInBackground = enabled }
        guard sessionIsDevice, playing else { return }
        if holdsLocationInBackground { locationMonitor.start() } else { locationMonitor.stop() }
    }

    func modify(_ edit: (inout Library) -> Void) {
        guard !storageDamaged else { error = "Import a backup or reset the unreadable library first."; return }
        var candidate = data
        edit(&candidate)
        save(candidate)
    }

    func save(_ candidate: Library) {
        do {
            let encoded = try candidate.encode()
            _ = try Library.decode(encoded)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoded.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            let oldPlans = data.plans
            let oldNotifications = data.preferences.notifications
            data = candidate
            storageDamaged = false
            if oldPlans != data.plans || oldNotifications != data.preferences.notifications { refreshReminders() }
        } catch { self.error = "Local data could not be saved. \(error.localizedDescription)" }
    }

    func importPairing(_ url: URL) {
        guard !busy, !playing, !restoreNeeded else { return }
        do {
            try PairingRecord.store(from: url)
            link.release()
            ready = false
            image = "Unchecked"
            pairing = true
            deviceMode = defaults.object(forKey: "routepilot.deviceMode") as? Bool ?? true
            status = "Pairing file imported. Connects when you start."
        } catch { self.error = error.localizedDescription }
    }

    func removePairing() {
        guard !busy, !playing, !restoreNeeded else { return }
        do {
            try PairingRecord.remove()
            pairing = false
            deviceMode = false
            lastConnection = nil
            defaults.removeObject(forKey: "routepilot.lastLink")
            ready = false
            image = "Unchecked"
            status = "Disconnected"
            link.release()
        } catch { self.error = "The pairing record could not be removed." }
    }

    func probe() {
        guard !busy, !playing, !restoreNeeded else { return }
        busy = true
        task = Task {
            defer { busy = false; task = nil }
            do {
                try await connect()
                status = "Developer service reached"
                link.release()
                ready = false
                try Task.checkCancellation()
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } catch is CancellationError {
                status = "Connection check cancelled"
            } catch {
                failLink(error)
            }
        }
    }

    func mountImage(_ folder: URL) {
        guard !busy, !playing, !restoreNeeded else { return }
        guard let number = UInt16(port), number > 0 else { error = "Enter a valid loopback port."; return }
        busy = true
        image = "Mounting"
        status = "Preparing an Apple developer image…"
        let cryptex = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
        task = Task {
            defer { busy = false; task = nil }
            do {
                image = try await link.mount(folder: folder, port: number, cryptex: cryptex)
                status = "Image setup completed. Run connection diagnostics."
            } catch {
                image = "Mount failed"
                failLink(error)
            }
        }
    }

    func selectDestination(_ place: Place) {
        point = place
    }

    func startPoint() {
        guard !busy, let point else { return }
        if playing {
            guard playbackDuration != nil || point.point != testPoint else { return }
            pendingChange = .point(point)
        } else {
            launch(title: point.name, first: point.point, destination: point)
        }
    }

    private func remember(_ point: Place) {
        guard data.recent.first?.point != point.point else { return }
        modify { library in
            library.recent.removeAll { $0.point == point.point }
            library.recent.insert(point, at: 0)
            library.recent = Array(library.recent.prefix(15))
        }
    }

    @discardableResult
    func startRoute(_ route: Route) -> Bool {
        guard !busy else { return false }
        let playback = RoutePlayback(route)
        guard let first = playback.points.first else { return false }
        if playing {
            pendingChange = .route(route.name, playback)
        } else {
            guard !restoreNeeded else { error = "Restore GPS before starting another session."; return false }
            guard !deviceMode || pairing else { error = "Import this iPhone’s RemotePairing file in Connection."; return false }
            launch(title: route.name, first: first, playback: playback)
        }
        selectedTab = 0
        return true
    }

    func scheduleRoute(_ route: Route) {
        modify { library in
            if !library.routes.contains(where: { $0.id == route.id }) { library.routes.append(route) }
        }
        guard data.routes.contains(where: { $0.id == route.id }) else { return }
        requestedScheduleRoute = route.id
        selectedTab = 2
    }

    @discardableResult
    func startPlan(_ plan: Plan, occurrence requiredOccurrence: DateInterval? = nil) -> Bool {
        guard !busy, !playing, !restoreNeeded else { return false }
        guard let route = data.routes.first(where: { $0.id == plan.routeID }) else {
            error = "Choose a saved route for this schedule."
            return false
        }
        let playback = RoutePlayback(route)
        guard let first = playback.points.first else { return false }
        let active = plan.activeOccurrence(at: Date())
        if let requiredOccurrence, requiredOccurrence != active { return false }
        let mode: Bool
        switch plan.launchMode ?? .reminder {
        case .reminder: mode = deviceMode
        case .foregroundPreview: mode = false
        case .foregroundDevice: mode = true
        }
        if let active {
            attemptedOccurrences[plan.id.uuidString] = active.start.timeIntervalSince1970
        }
        guard !mode || pairing else {
            error = "Import this iPhone’s RemotePairing file in Connection to start the scheduled route."
            return false
        }
        selectedTab = 0
        launch(title: plan.name, first: first, playback: playback, cutoff: active?.end, device: mode) { [weak self] in
            if let active { self?.markStarted(plan.id, occurrence: active) }
        }
        return true
    }

    func openScheduleReminder(planID: UUID, occurrenceStart: Date?) {
        guard let plan = data.plans.first(where: { $0.id == planID }) else { return }
        if plan.startsInForeground, let occurrenceStart,
           let active = plan.activeOccurrence(at: Date()), abs(active.start.timeIntervalSince(occurrenceStart)) < 0.01 {
            if startedOccurrences[plan.id.uuidString] == active.start.timeIntervalSince1970 { return }
            if startPlan(plan, occurrence: active) { return }
        }
        requestedPlan = planID
        selectedTab = 2
    }

    private func markStarted(_ id: UUID, occurrence: DateInterval) {
        let ids = Set(data.plans.map { $0.id.uuidString })
        startedOccurrences = startedOccurrences.filter { ids.contains($0.key) }
        startedOccurrences[id.uuidString] = occurrence.start.timeIntervalSince1970
        defaults.set(startedOccurrences, forKey: "routepilot.startedOccurrences")
    }

    func runForegroundSchedules() async {
        while !Task.isCancelled {
            if !busy, !playing, !restoreNeeded {
                let now = Date()
                let due = data.plans.compactMap { plan -> (Plan, DateInterval)? in
                    let key = plan.id.uuidString
                    guard plan.startsInForeground, let occurrence = plan.activeOccurrence(at: now),
                          startedOccurrences[key] != occurrence.start.timeIntervalSince1970,
                          attemptedOccurrences[key] != occurrence.start.timeIntervalSince1970 else { return nil }
                    return (plan, occurrence)
                }
                if let next = due.min(by: { $0.1.start < $1.1.start }) {
                    startPlan(next.0, occurrence: next.1)
                }
            }
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
        }
    }

    private func launch(title: String, first: Point, playback: RoutePlayback? = nil,
                        cutoff: Date? = nil, destination: Place? = nil, device: Bool? = nil,
                        onStart: (() -> Void)? = nil) {
        guard !busy, !playing else { return }
        guard !restoreNeeded else { error = "Restore GPS before starting another test."; return }
        guard !(device ?? deviceMode) || pairing else {
            error = "Import this iPhone’s RemotePairing file in Connection."
            return
        }
        sessionTitle = title
        sessionIsDevice = device ?? deviceMode
        previewPath = playback?.points
        busy = true
        progress = 0
        playbackElapsed = 0
        playbackDuration = playback?.duration
        routeSample = nil
        pendingChange = nil
        reapplyPosition = false
        pausedForBackground = false
        paused = false
        clock = PlaybackClock()
        if sessionIsDevice && holdsLocationInBackground { locationMonitor.start() }
        task = Task {
            var activePlayback = playback
            do {
                if sessionIsDevice {
                    try await connect()
                    try Task.checkCancellation()
                    if let cutoff, Date() >= cutoff { await finish(result: "Schedule end reached"); return }
                    setRestoreNeeded(true)
                    try await applyDevicePosition(first, reconnecting: false)
                }
                try Task.checkCancellation()
                testPoint = first
                if let destination { remember(destination) }
                sessionStartedAt = Date()
                playing = true
                busy = false
                onStart?()
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                let clockSource = ProcessInfo.processInfo
                clock.resume(at: clockSource.systemUptime)
                if inBackground { pauseRouteForBackground() }
                while !Task.isCancelled {
                    if let cutoff, Date() >= cutoff {
                        await finish(result: "Schedule end reached")
                        break
                    }
                    if let change = pendingChange?.firstPosition {
                        pendingChange = nil
                        if sessionIsDevice { try await applyDevicePosition(change.point) }
                        try Task.checkCancellation()
                        if activePlayback != nil, let title = sessionTitle {
                            let result = change.route == nil ? "Switched to map pin" : "Switched to another route"
                            modify { $0.history.insert(TestHistory(title: title, result: result), at: 0) }
                        }
                        sessionTitle = change.name
                        activePlayback = change.route
                        playbackDuration = change.route?.duration
                        playbackElapsed = 0
                        progress = 0
                        routeSample = nil
                        previewPath = change.route?.points
                        paused = false
                        pausedForBackground = false
                        clock = PlaybackClock()
                        clock.resume(at: clockSource.systemUptime)
                        if inBackground { pauseRouteForBackground() }
                        testPoint = change.point
                        if let place = change.place { remember(place) }
                        UISelectionFeedbackGenerator().selectionChanged()
                    } else if reapplyPosition, sessionIsDevice, let testPoint {
                        try await applyDevicePosition(testPoint)
                        if pausedForBackground && !inBackground {
                            pausedForBackground = false
                            clock.resume(at: clockSource.systemUptime)
                            paused = false
                        }
                    } else if !paused, let activePlayback {
                        let elapsed = clock.time(at: clockSource.systemUptime)
                        let duration = activePlayback.duration
                        playbackElapsed = min(elapsed, duration)
                        progress = duration > 0 ? min(1, elapsed / duration) : 1
                        if let sample = activePlayback.sample(at: elapsed) {
                            if sessionIsDevice, sample.point != testPoint { try await applyDevicePosition(sample.point) }
                            try Task.checkCancellation()
                            testPoint = sample.point
                            routeSample = sample
                        }
                        if elapsed >= duration {
                            try await Task.sleep(for: .seconds(1))
                            if pendingChange == nil {
                                await finish(result: "Completed")
                                break
                            }
                        }
                    }
                    let interval = inBackground ? 0.85 : (sessionIsDevice && activePlayback != nil && !paused ? 0.8 : 0.15)
                    try await Task.sleep(for: .seconds(interval))
                }
            } catch is CancellationError {
                // The caller that cancelled the task owns cleanup.
            } catch {
                let message = error.localizedDescription
                await finish(result: "Failed")
                self.error = restoreNeeded ? message + " Restore GPS is still pending." : message
            }
        }
    }

    private func applyDevicePosition(_ point: Point, reconnecting: Bool = true) async throws {
        reapplyPosition = false
        do {
            try await link.set(point)
        } catch where reconnecting && !Task.isCancelled {
            try await connect()
            try Task.checkCancellation()
            try await link.set(point)
        }
        lastDeviceWrite = Date()
    }

    private func verifyHeldPosition(_ fix: SessionLocationFix) {
        guard sessionIsDevice, playing, !busy, !finishing, playbackDuration == nil || paused,
              let testPoint, let lastDeviceWrite,
              Date().timeIntervalSince(lastDeviceWrite) >= 5,
              fix.timestamp >= lastDeviceWrite, abs(fix.timestamp.timeIntervalSinceNow) <= 15,
              testPoint.distance(to: fix.point) > max(200, fix.accuracy * 2) else { return }
        reapplyPosition = true
    }

    func togglePause() {
        guard playing, !busy, playbackDuration != nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if paused { clock.resume(at: now) } else { clock.pause(at: now) }
        pausedForBackground = false
        paused.toggle()
    }

    func restart(_ route: Route) async {
        await stop()
        startRoute(route)
    }

    func restoreGPS() async {
        if !playing, !busy, !restoreNeeded, pairing { setRestoreNeeded(true) }
        await stop()
    }

    func stop() async {
        guard !stopping, !finishing, playing || busy || restoreNeeded else { return }
        stopping = true
        defer { stopping = false }
        let operation = task
        operation?.cancel()
        busy = true
        await operation?.value
        await finish(result: "Stopped")
    }

    private func finish(result: String) async {
        finishing = true
        busy = true
        defer {
            busy = false; playing = false; paused = false; finishing = false
            testPoint = nil; previewPath = nil; routeSample = nil; pendingChange = nil
            playbackDuration = nil; task = nil; ready = false
            sessionStartedAt = nil; lastDeviceWrite = nil; reapplyPosition = false; pausedForBackground = false
            locationMonitor.stop()
        }
        var outcome = result
        if restoreNeeded {
            do {
                if !ready { try await connect() }
                do { try await link.clear() } catch where !Task.isCancelled {
                    try await connect()
                    try await link.clear()
                }
                setRestoreNeeded(false)
                status = "Restore command sent. Check a fresh real fix."
            } catch {
                failLink(error)
                status = "Restore pending. Reconnect or restart iPhone and check Maps."
                outcome = result + " · restore pending"
            }
        } else if ready {
            link.release()
            status = "Disconnected"
        }
        if let title = sessionTitle {
            sessionTitle = nil
            modify { library in library.history.insert(TestHistory(title: title, result: outcome), at: 0) }
        }
    }

    private func connect() async throws {
        ready = false
        guard let number = UInt16(port), number > 0 else { throw LinkError.failure("Enter a valid loopback port.") }
        status = "Opening local developer connection…"
        image = "Checking"
        do {
            image = try await link.prepare(port: number)
            ready = true
            lastConnection = Date()
            defaults.set(lastConnection, forKey: "routepilot.lastLink")
            status = "Developer service connected"
        } catch {
            link.release()
            link = makeLink()
            image = "Unavailable"
            status = error.localizedDescription
            throw error
        }
    }

    private func failLink(_ error: Error) {
        ready = false
        status = error.localizedDescription
        link.release()
        link = makeLink()
    }

    private func setRestoreNeeded(_ value: Bool) {
        restoreNeeded = value
        defaults.set(value, forKey: "routepilot.restore")
        actual.suppress(value)
    }

    func acknowledgeRestart() {
        guard !playing, !busy else { return }
        setRestoreNeeded(false)
        status = "Recovery acknowledged. Request a fresh device fix."
    }

    func wentToBackground() {
        inBackground = true
        if sessionTitle != nil, sessionIsDevice, holdsLocationInBackground, !finishing {
            pauseRouteForBackground()
            return
        }
        guard playing || busy, backgroundCleanup == .invalid else { return }
        backgroundCleanup = UIApplication.shared.beginBackgroundTask(withName: "RoutePilot cleanup") { [weak self] in
            Task { @MainActor in self?.endBackgroundCleanup() }
        }
        Task {
            await stop()
            endBackgroundCleanup()
        }
    }

    func becameActive() {
        guard inBackground else { return }
        inBackground = false
        if playing, sessionIsDevice, holdsLocationInBackground { reapplyPosition = true }
    }

    private func pauseRouteForBackground() {
        guard playing, playbackDuration != nil, !paused else { return }
        clock.pause(at: ProcessInfo.processInfo.systemUptime)
        paused = true
        pausedForBackground = true
    }

    private func endBackgroundCleanup() {
        guard backgroundCleanup != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundCleanup)
        backgroundCleanup = .invalid
    }

    func reset() {
        guard !playing, !busy, !restoreNeeded else { return }
        removePairing()
        port = "49152"
        deviceMode = false
        lastConnection = nil
        defaults.removeObject(forKey: "routepilot.lastLink")
        defaults.removeObject(forKey: "routepilot.deviceMode")
        startedOccurrences = [:]
        attemptedOccurrences = [:]
        defaults.removeObject(forKey: "routepilot.startedOccurrences")
        defaults.removeObject(forKey: "routepilot.offeredReminders")
        save(Library())
        refreshReminders()
    }

    func offerScheduleReminders() {
        guard !data.preferences.notifications, !defaults.bool(forKey: "routepilot.offeredReminders") else { return }
        setRemindersEnabled(true)
    }

    func setRemindersEnabled(_ enabled: Bool) {
        defaults.set(true, forKey: "routepilot.offeredReminders")
        modify { $0.preferences.notifications = enabled }
        if enabled { refreshReminders(requestPermission: true) }
    }

    func refreshReminders(requestPermission: Bool = false) {
        let previous = notificationUpdate
        previous?.cancel()
        notificationUpdate = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            let center = UNUserNotificationCenter.current()
            let existing = await center.pendingNotificationRequests()
            center.removePendingNotificationRequests(withIdentifiers: existing.map(\.identifier).filter { $0.hasPrefix("routepilot.") })
            guard data.preferences.notifications, !Task.isCancelled else { return }
            do {
                if requestPermission {
                    let granted = try await center.requestAuthorization(options: [.alert, .sound])
                    if !granted {
                        modify { $0.preferences.notifications = false }
                        error = "Enable RoutePilot notifications in iOS Settings."
                        return
                    }
                }
                let start = Date()
                let stop = start.addingTimeInterval(90 * 86400)
                let reminders = data.plans.flatMap { plan in
                    plan.occurrences(from: start, through: stop).filter { $0.start > start }.map { (plan, $0.start) }
                }.sorted { $0.1 < $1.1 }.prefix(60)
                for (plan, date) in reminders {
                    try Task.checkCancellation()
                    let content = UNMutableNotificationContent()
                    content.title = plan.name
                    content.body = plan.startsInForeground ? "Tap to open RoutePilot and start this route." : "Tap to view this scheduled route."
                    content.userInfo = ["plan": plan.id.uuidString, "start": date.timeIntervalSince1970, "auto": plan.startsInForeground]
                    content.sound = .default
                    let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
                    try await center.add(UNNotificationRequest(
                        identifier: "routepilot.\(plan.id).\(Int(date.timeIntervalSince1970))", content: content, trigger: trigger))
                }
            } catch is CancellationError {
            } catch { self.error = "One or more notification reminders could not be scheduled." }
        }
    }
}
