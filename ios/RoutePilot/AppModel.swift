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
    @Published private(set) var lastConnection = UserDefaults.standard.object(forKey: "routepilot.lastLink") as? Date
    @Published private(set) var pairing = PairingRecord.exists
    @Published private(set) var restoreNeeded = UserDefaults.standard.bool(forKey: "routepilot.restore")
    @Published var deviceMode = false
    @Published var port: String = UserDefaults.standard.string(forKey: "routepilot.port") ?? "49152" {
        didSet { UserDefaults.standard.set(port, forKey: "routepilot.port") }
    }

    let actual = ActualLocation()
    private var link = DeveloperLink()
    private let monitor = NWPathMonitor()
    private var ready = false
    private var task: Task<Void, Never>?
    private var stopping = false
    private var finishing = false
    private var pendingDestination: Place?
    private var backgroundCleanup: UIBackgroundTaskIdentifier = .invalid
    private var notificationUpdate: Task<Void, Never>?
    private var clock = PlaybackClock()
    private var sessionTitle: String?
    private var sessionIsDevice = false
    private var startedOccurrences = UserDefaults.standard.dictionary(forKey: "routepilot.startedOccurrences") as? [String: Double] ?? [:]
    private var storageDamaged = false
    private let file: URL

    init() {
        file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("RoutePilot.json")
        if FileManager.default.fileExists(atPath: file.path) {
            do { data = try Library.decode(Data(contentsOf: file)) }
            catch {
                storageDamaged = true
                self.error = "The saved library could not be read. Import a backup or reset it in Settings."
            }
        }
        actual.suppress(restoreNeeded)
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
            status = "Pairing file imported. Run diagnostics."
        } catch { self.error = error.localizedDescription }
    }

    func removePairing() {
        guard !busy, !playing, !restoreNeeded else { return }
        do {
            try PairingRecord.remove()
            pairing = false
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
        if playing, !busy, playbackDuration == nil { pendingDestination = place }
    }

    func startPoint() {
        guard !busy, let point else { return }
        if playing {
            pendingDestination = point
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

    func startRoute(_ route: Route) {
        let playback = RoutePlayback(route)
        guard let first = playback.points.first else { return }
        launch(title: route.name, first: first, playback: playback)
    }

    func startPlan(_ plan: Plan) {
        guard !busy, !playing, !restoreNeeded,
              let route = data.routes.first(where: { $0.id == plan.routeID }) else { return }
        let playback = RoutePlayback(route)
        guard let first = playback.points.first else { return }
        let active = plan.activeOccurrence(at: Date())
        let mode: Bool
        switch plan.launchMode ?? .reminder {
        case .reminder: mode = deviceMode
        case .foregroundPreview: mode = false
        case .foregroundDevice: mode = true
        }
        if let active {
            startedOccurrences = startedOccurrences.filter { key, _ in data.plans.contains { $0.id.uuidString == key } }
            startedOccurrences[plan.id.uuidString] = active.start.timeIntervalSince1970
            UserDefaults.standard.set(startedOccurrences, forKey: "routepilot.startedOccurrences")
        }
        deviceMode = mode
        selectedTab = 0
        launch(title: plan.name, first: first, playback: playback, cutoff: active?.end)
    }

    func runForegroundSchedules() async {
        let foregroundSince = Date()
        while !Task.isCancelled {
            if !busy, !playing, !restoreNeeded {
                let now = Date()
                let due = data.plans.compactMap { plan -> (Plan, DateInterval)? in
                    guard let mode = plan.launchMode, mode != .reminder,
                          let occurrence = plan.activeOccurrence(at: now), occurrence.start >= foregroundSince,
                          startedOccurrences[plan.id.uuidString] != occurrence.start.timeIntervalSince1970 else { return nil }
                    return (plan, occurrence)
                }
                if let next = due.min(by: { $0.1.start < $1.1.start }) {
                    if next.0.launchMode == .foregroundDevice, !pairing {
                        status = "Import a pairing file before starting a device-wide schedule."
                    } else {
                        startPlan(next.0)
                    }
                }
            }
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
        }
    }

    private func launch(title: String, first: Point, playback: RoutePlayback? = nil,
                        cutoff: Date? = nil, destination: Place? = nil) {
        guard !busy, !playing else { return }
        guard !restoreNeeded else { error = "Restore GPS before starting another test."; return }
        sessionTitle = title
        sessionIsDevice = deviceMode
        previewPath = playback?.points
        busy = true
        progress = 0
        playbackElapsed = 0
        playbackDuration = playback?.duration
        routeSample = nil
        pendingDestination = nil
        paused = false
        clock = PlaybackClock()
        task = Task {
            var activePlayback = playback
            do {
                if sessionIsDevice {
                    try await connect()
                    try Task.checkCancellation()
                    if let cutoff, Date() >= cutoff { await finish(result: "Schedule end reached"); return }
                    setRestoreNeeded(true)
                    try await link.set(first)
                }
                try Task.checkCancellation()
                testPoint = first
                if let destination { remember(destination) }
                playing = true
                busy = false
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                let clockSource = ProcessInfo.processInfo
                clock.resume(at: clockSource.systemUptime)
                while !Task.isCancelled {
                    if let cutoff, Date() >= cutoff {
                        await finish(result: "Schedule end reached")
                        break
                    }
                    if let destination = pendingDestination {
                        pendingDestination = nil
                        if sessionIsDevice { try await link.set(destination.point) }
                        try Task.checkCancellation()
                        if activePlayback != nil, let title = sessionTitle {
                            modify { $0.history.insert(TestHistory(title: title, result: "Switched to map pin"), at: 0) }
                        }
                        sessionTitle = destination.name
                        activePlayback = nil
                        playbackDuration = nil
                        playbackElapsed = 0
                        progress = 0
                        routeSample = nil
                        previewPath = nil
                        paused = false
                        testPoint = destination.point
                        remember(destination)
                        UISelectionFeedbackGenerator().selectionChanged()
                    } else if !paused, let activePlayback {
                        let elapsed = clock.time(at: clockSource.systemUptime)
                        let duration = activePlayback.duration
                        playbackElapsed = min(elapsed, duration)
                        progress = duration > 0 ? min(1, elapsed / duration) : 1
                        if let sample = activePlayback.sample(at: elapsed) {
                            if sessionIsDevice, sample.point != testPoint { try await link.set(sample.point) }
                            try Task.checkCancellation()
                            testPoint = sample.point
                            routeSample = sample
                        }
                        if elapsed >= duration {
                            try await Task.sleep(for: .seconds(1))
                            if pendingDestination == nil {
                                await finish(result: "Completed")
                                break
                            }
                        }
                    }
                    let interval = sessionIsDevice && activePlayback != nil && !paused ? 0.8 : 0.15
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

    func togglePause() {
        guard playing, !busy, playbackDuration != nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if paused { clock.resume(at: now) } else { clock.pause(at: now) }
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
            testPoint = nil; previewPath = nil; routeSample = nil; pendingDestination = nil
            playbackDuration = nil; task = nil; ready = false
        }
        var outcome = result
        if restoreNeeded {
            do {
                if !ready { try await connect() }
                try await link.clear()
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
            UserDefaults.standard.set(lastConnection, forKey: "routepilot.lastLink")
            status = "Developer service connected"
        } catch {
            link.release()
            link = DeveloperLink()
            image = "Unavailable"
            status = error.localizedDescription
            throw error
        }
    }

    private func failLink(_ error: Error) {
        ready = false
        status = error.localizedDescription
        link.release()
        link = DeveloperLink()
    }

    private func setRestoreNeeded(_ value: Bool) {
        restoreNeeded = value
        UserDefaults.standard.set(value, forKey: "routepilot.restore")
        actual.suppress(value)
    }

    func acknowledgeRestart() {
        guard !playing, !busy else { return }
        setRestoreNeeded(false)
        status = "Recovery acknowledged. Request a fresh device fix."
    }

    func wentToBackground() {
        guard playing || busy, backgroundCleanup == .invalid else { return }
        backgroundCleanup = UIApplication.shared.beginBackgroundTask(withName: "RoutePilot cleanup") { [weak self] in
            Task { @MainActor in self?.endBackgroundCleanup() }
        }
        Task {
            await stop()
            endBackgroundCleanup()
        }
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
        UserDefaults.standard.removeObject(forKey: "routepilot.lastLink")
        startedOccurrences = [:]
        UserDefaults.standard.removeObject(forKey: "routepilot.startedOccurrences")
        save(Library())
        refreshReminders()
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
                    content.body = "Open RoutePilot to start your test session."
                    content.userInfo = ["plan": plan.id.uuidString]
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
