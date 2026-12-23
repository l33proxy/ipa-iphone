import RouteCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ConnectionView: View {
    @ObservedObject var model: AppModel
    @State private var importKind: ImportKind?
    @State private var restarted = false

    private enum ImportKind: String, Identifiable {
        case pairing, image
        var id: Self { self }
        var types: [UTType] { self == .pairing ? [.item] : [.folder] }
        var title: String { self == .pairing ? "Choose RemotePairing file" : "Choose developer image folder" }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Test mode") {
                    Toggle("Use iPhone GPS", isOn: Binding(get: { model.deviceMode }, set: model.setDeviceMode))
                        .disabled(model.busy || model.playing || model.restoreNeeded)
                    Text(model.deviceMode
                         ? "Apple’s developer service changes the location reported by this iPhone. Restore GPS after the test."
                         : "Isolated tests send positions only to RoutePilot’s playback UI.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Diagnostics") {
                    LabeledContent("Developer service", value: model.status)
                    if let start = model.sessionStartedAt, model.displayDeviceMode {
                        LabeledContent("Session time") { Text(start, style: .timer).monospacedDigit() }
                        LabeledContent("GPS in background", value: model.locationHoldState.label)
                    }
                    LabeledContent("Pairing", value: model.pairing ? "File present" : "Import needed")
                    LabeledContent("Developer image", value: model.image)
                    LabeledContent("Network", value: model.path)
                    LabeledContent("Loopback VPN", value: model.status.hasPrefix("Developer service") ? "Last probe reached loopback" : "Check in iOS Settings")
                    LabeledContent("Device", value: "iOS " + UIDevice.current.systemVersion)
                    LabeledContent("Minimum", value: "iOS 17.4")
                    if let date = model.lastConnection { LabeledContent("Last successful connection", value: date.formatted()) }
                    TextField("Local pairing port", text: $model.port).keyboardType(.numberPad)
                        .disabled(model.busy || model.playing)
                    Button("Run connection diagnostics", action: model.probe)
                        .disabled(!model.pairing || model.busy || model.playing || model.restoreNeeded)
                    Button("Restore normal GPS") { Task { await model.restoreGPS() } }
                        .disabled(!model.pairing && !model.restoreNeeded && !model.playing)
                    if model.restoreNeeded {
                        Button("I restarted the iPhone") { restarted = true }
                            .disabled(model.busy || model.playing)
                    }
                }
                Section("Setup and recovery") {
                    Button("Import RemotePairing file") { importKind = .pairing }
                        .disabled(model.busy || model.playing || model.restoreNeeded)
                        .accessibilityIdentifier("importRemotePairing")
                    if model.pairing {
                        Button("Remove pairing file", role: .destructive, action: model.removePairing)
                            .disabled(model.busy || model.playing || model.restoreNeeded)
                    }
                    Button("Mount developer image from Files") { importKind = .image }
                        .disabled(!model.pairing || model.busy || model.playing || model.restoreNeeded)
                    Text("Copy a RemotePairing record to RoutePilot with Apple Devices file sharing, then choose it in Files. On Wi-Fi, turn on your developer loopback VPN and allow Local Network access before running diagnostics.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if model.path == "Cellular" {
                        Text("Cellular-only support depends on whether iOS exposes the local developer service. Run diagnostics or join Wi-Fi if it times out.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Link("Open idevice_pair setup", destination: URL(string: "https://github.com/jkcoxson/idevice_pair/releases/tag/v1.2.0")!)
                    Link("Open SideStore documentation", destination: URL(string: "https://docs.sidestore.io/")!)
                }
            }
            .navigationTitle("Connection")
            .confirmationDialog("Confirm that iPhone restarted and Maps shows a real location.", isPresented: $restarted) {
                Button("Confirm restart") { model.acknowledgeRestart() }
                Button("Cancel", role: .cancel) {}
            }
        }
        .sheet(item: $importKind) { kind in
            DeveloperFilePicker(types: kind.types, title: kind.title) { url in
                importKind = nil
                guard let url else { return }
                switch kind {
                case .pairing: model.importPairing(url)
                case .image: model.mountImage(url)
                }
            }
        }
    }
}

private struct DeveloperFilePicker: UIViewControllerRepresentable {
    let types: [UTType]
    let title: String
    let completion: (URL?) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: false)
        picker.title = title
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(completion: completion) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let completion: (URL?) -> Void

        init(completion: @escaping (URL?) -> Void) { self.completion = completion }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            completion(urls.first)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { completion(nil) }
    }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State private var output: DataDocument?
    @State private var exporting = false
    @State private var importing = false
    @State private var resetting = false
    @State private var history = false
    @State private var backup: Library?

    var body: some View {
        NavigationStack {
            Form {
                Section("Display") {
                    picker("Appearance", ["System", "Light", "Dark"], \.appearance)
                    picker("Distance", ["Kilometers", "Miles"], \.distance)
                    picker("Speed", ["km/h", "mph", "m/s"], \.speed)
                    picker("Default map type", ["Standard", "Satellite", "Hybrid"], \.map)
                }
                Section("Notifications") {
                    Toggle("Test session reminders", isOn: Binding(
                        get: { model.data.preferences.notifications },
                        set: model.setRemindersEnabled))
                    Toggle("Keep screen awake for schedules", isOn: Binding(
                        get: { model.waitsWithScreenAwake },
                        set: { value in model.modify { $0.preferences.keepScreenAwake = value } }))
                }
                Section("Application data") {
                    Button("Export backup") {
                        do { output = DataDocument(try model.data.encode()); exporting = true }
                        catch { model.error = error.localizedDescription }
                    }
                    Button("Import backup") { importing = true }.disabled(model.busy || model.playing)
                    Button("Clear session and recent history", role: .destructive) { history = true }
                    Button("Reset application", role: .destructive) { resetting = true }
                        .disabled(model.busy || model.playing || model.restoreNeeded)
                }
                Section("GPS and connection") {
                    Toggle("Keep GPS when switching apps", isOn: Binding(
                        get: { model.holdsLocationInBackground }, set: model.setLocationHoldEnabled))
                    Button("Connection diagnostics") { model.selectedTab = 3 }
                    Button("Restore normal GPS") { Task { await model.restoreGPS() } }
                        .disabled(!model.pairing && !model.restoreNeeded && !model.playing)
                }
                Section("About") {
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0")
                    NavigationLink("License and notices") {
                        ScrollView {
                            Text(licenses).font(.footnote).frame(maxWidth: .infinity, alignment: .leading).padding()
                        }.navigationTitle("Licenses")
                    }
                }
            }
            .navigationTitle("Settings")
            .confirmationDialog("Reset all RoutePilot data, settings and pairing?", isPresented: $resetting) {
                Button("Reset application", role: .destructive, action: model.reset)
            }
            .confirmationDialog("Clear session and recent location history?", isPresented: $history) {
                Button("Clear history", role: .destructive) { model.modify { $0.history = []; $0.recent = [] } }
            }
            .confirmationDialog("Replace application data with this backup?", isPresented: Binding(
                get: { backup != nil }, set: { if !$0 { backup = nil } }
            )) {
                Button("Replace library", role: .destructive) {
                    if let backup { model.save(backup) }
                    backup = nil
                }
            }
        }
        .fileExporter(isPresented: $exporting, document: output, contentType: .json, defaultFilename: "RoutePilot-backup") {
            if case .failure(let error) = $0 { model.error = error.localizedDescription }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do { backup = try Library.decode(DataDocument.read(result.get(), limit: 32 * 1024 * 1024)) }
            catch { model.error = error.localizedDescription }
        }
    }

    private var licenses: String {
        ["THIRD_PARTY_NOTICES", "LICENSE"].compactMap { name -> String? in
            if let url = Bundle.main.url(forResource: name, withExtension: name == "LICENSE" ? nil : "md") {
                return try? String(contentsOf: url, encoding: .utf8)
            }
            return nil
        }.joined(separator: "\n\n")
    }

    private func picker(_ title: String, _ choices: [String], _ key: WritableKeyPath<Preferences, String>) -> some View {
        Picker(title, selection: Binding(get: { model.data.preferences[keyPath: key] },
                                        set: { value in model.modify { $0.preferences[keyPath: key] = value } })) {
            ForEach(choices, id: \.self) { Text($0).tag($0) }
        }
    }
}
