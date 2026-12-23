import SwiftUI
import UIKit
import UserNotifications

@MainActor
final class NotificationDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    static var pending: (plan: UUID, start: Date?)?
    static let tapped = Notification.Name("RoutePilot.notificationTap")
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        if let value = info["plan"] as? String, let id = UUID(uuidString: value) {
            Self.pending = (id, (info["start"] as? Double).map(Date.init(timeIntervalSince1970:)))
            NotificationCenter.default.post(name: Self.tapped, object: nil)
        }
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        (notification.request.content.userInfo["auto"] as? Bool) == true ? [] : [.banner, .sound]
    }
}

@main
@MainActor
struct RoutePilotApp: App {
    @UIApplicationDelegateAdaptor(NotificationDelegate.self) private var delegate
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            TabView(selection: $model.selectedTab) {
                PilotMap(model: model, actual: model.actual)
                    .tabItem { Label("Map", systemImage: "map") }.tag(0)
                RoutesView(model: model)
                    .tabItem { Label("Routes", systemImage: "point.topleft.down.to.point.bottomright.curvepath") }.tag(1)
                ScheduleView(model: model)
                    .tabItem { Label("Schedule", systemImage: "calendar") }.tag(2)
                ConnectionView(model: model)
                    .tabItem { Label("Connection", systemImage: "cable.connector") }.tag(3)
                SettingsView(model: model)
                    .tabItem { Label("Settings", systemImage: "gearshape") }.tag(4)
            }
            .tint(Color(red: 0.02, green: 0.52, blue: 0.47))
            .preferredColorScheme(model.data.preferences.appearance == "Dark" ? .dark :
                                  model.data.preferences.appearance == "Light" ? .light : nil)
            .alert("RoutePilot", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
                Button("OK", role: .cancel) { model.error = nil }
            } message: { Text(model.error ?? "") }
            .onReceive(NotificationCenter.default.publisher(for: NotificationDelegate.tapped)) { _ in
                if phase == .active { openPlan() }
            }
            .onChange(of: phase, initial: true) { _, value in
                updateIdleTimer(value)
                if value == .background { model.wentToBackground() }
                if value == .active { model.becameActive(); openPlan(); model.refreshReminders() }
            }
            .onChange(of: model.keepsScreenAwake) { _, _ in updateIdleTimer(phase) }
            .task(id: phase) {
                if phase == .active { await model.runForegroundSchedules() }
            }
        }
    }

    private func updateIdleTimer(_ phase: ScenePhase) {
        UIApplication.shared.isIdleTimerDisabled = phase == .active && model.keepsScreenAwake
    }

    private func openPlan() {
        guard let reminder = NotificationDelegate.pending else { return }
        NotificationDelegate.pending = nil
        model.openScheduleReminder(planID: reminder.plan, occurrenceStart: reminder.start)
    }
}
