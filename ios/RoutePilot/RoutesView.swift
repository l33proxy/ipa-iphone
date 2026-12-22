import MapKit
import RouteCore
import SwiftUI

struct RoutesView: View {
    @ObservedObject var model: AppModel
    @State private var edited: Route?
    @State private var importing = false

    var body: some View {
        NavigationStack {
            List {
                if model.data.routes.isEmpty {
                    ContentUnavailableView("No routes", systemImage: "point.topleft.down.to.point.bottomright.curvepath",
                                           description: Text("Create a route or import a GPX file."))
                }
                ForEach(model.data.routes) { route in
                    Button { edited = route } label: {
                        HStack {
                            Label(route.name, systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                            Spacer()
                            Text(distance(PathSampler(route.points).meters, model.data.preferences)).foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions(edge: .leading) {
                        Button("Duplicate") {
                            var duplicate = route
                            duplicate.id = UUID()
                            duplicate.name += " copy"
                            model.modify { $0.routes.append(duplicate) }
                        }
                        .tint(.indigo)
                    }
                }
                .onDelete { indices in
                    let ids = indices.map { model.data.routes[$0].id }
                    model.modify { library in
                        library.routes.removeAll { ids.contains($0.id) }
                        library.plans.removeAll { ids.contains($0.routeID) }
                    }
                }
            }
            .navigationTitle("Routes")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("New route", systemImage: "plus") { edited = Route(name: "New route") }
                        Button("Import GPX", systemImage: "square.and.arrow.down") { importing = true }
                    } label: { Label("Add route", systemImage: "plus.circle") }
                }
            }
        }
        .sheet(item: $edited) { route in RouteEditor(model: model, draft: route) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.routeGPX, .xml, .data]) { result in
            do {
                let url = try result.get()
                let bytes = try DataDocument.read(url, limit: 8 * 1024 * 1024)
                let routes = try GPX.read(bytes, fallback: url.deletingPathExtension().lastPathComponent)
                model.modify { $0.routes.append(contentsOf: routes) }
            } catch { model.error = error.localizedDescription }
        }
    }
}

private struct RouteEditor: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var draft: Route
    @State private var name = ""
    @State private var latitude = ""
    @State private var longitude = ""
    @State private var walking = false
    @State private var planning = false
    @State private var exporting = false
    @State private var camera = MapCameraPosition.automatic
    @State private var mapIdentity = UUID()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Map(position: $camera) {
                        if draft.points.count > 1 {
                            MapPolyline(coordinates: draft.points.map(\.coordinate)).stroke(.blue, lineWidth: 4)
                        }
                        ForEach(draft.stops) { place in Marker(place.name, coordinate: place.point.coordinate) }
                        if let point = model.testPoint { Marker("Current test position", systemImage: "scope", coordinate: point.coordinate).tint(.orange) }
                    }
                    .id(mapIdentity)
                    .frame(height: 205)
                    .accessibilityLabel("Route preview")
                }
                Section("Route") {
                    TextField("Route name", text: $draft.name)
                    LabeledContent("Distance", value: distance(PathSampler(draft.points).meters, model.data.preferences))
                    LabeledContent("Playback estimate", value: duration)
                    HStack {
                        Text("Speed (\(model.data.preferences.speed))")
                        Spacer()
                        TextField("Speed", value: speedBinding, format: .number)
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90)
                    }
                    if !draft.geometry.isEmpty {
                        Text("Track geometry is preserved until you edit the waypoints or request new directions.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("Waypoints") {
                    ForEach(draft.stops) { place in
                        VStack(alignment: .leading) {
                            Text(place.name)
                            Text(place.point.label).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .onMove { source, target in
                        draft.stops.move(fromOffsets: source, toOffset: target)
                        changedStops()
                    }
                    .onDelete { offsets in draft.stops.remove(atOffsets: offsets); changedStops() }
                    if let selection = model.point {
                        Button("Add map destination") { add(selection.name, selection.point) }
                    }
                    Menu("Add saved location") {
                        ForEach(model.data.places) { place in
                            Button(place.name) { add(place.name, place.point) }
                        }
                    }
                    .disabled(model.data.places.isEmpty)
                    TextField("Waypoint name", text: $name)
                    TextField("Latitude", text: $latitude).keyboardType(.numbersAndPunctuation)
                    TextField("Longitude", text: $longitude).keyboardType(.numbersAndPunctuation)
                    Button("Add coordinates") {
                        guard let lat = Double(latitude), let lon = Double(longitude), let point = try? Point(lat: lat, lon: lon) else {
                            model.error = RouteError.coordinate.localizedDescription
                            return
                        }
                        add(name.isEmpty ? "Waypoint \(draft.stops.count + 1)" : name, point)
                        name = ""; latitude = ""; longitude = ""
                    }
                    Picker("Directions mode", selection: $walking) {
                        Text("Driving").tag(false)
                        Text("Walking").tag(true)
                    }
                    Button(planning ? "Calculating…" : "Get MapKit directions", action: directions)
                        .disabled(planning || draft.stops.count < 2)
                }
                Section("Test playback") {
                    if model.playing || model.busy || model.restoreNeeded {
                        ProgressView(value: model.progress) { Text("Playback timeline") } currentValueLabel: {
                            Text(model.progress.formatted(.percent.precision(.fractionLength(0))))
                        }
                        if let total = model.playbackDuration {
                            LabeledContent("Elapsed", value: playbackTime(model.playbackElapsed) + " / " + playbackTime(total))
                        }
                        Button(model.paused ? "Resume" : "Pause") { model.togglePause() }.disabled(!model.playing || model.busy)
                        Button("Restart this route") { Task { await model.restart(draft) } }.disabled(!valid || model.busy)
                        Button(model.restoreNeeded ? "Stop and restore GPS" : "Stop", role: .destructive) {
                            Task { await model.stop() }
                        }
                    } else {
                        Button("Play in \(model.deviceMode ? "developer" : "isolated") mode") { model.startRoute(draft) }
                            .disabled(!valid || draft.points.isEmpty)
                    }
                    Button("Export GPX") { exporting = true }.disabled(draft.points.isEmpty)
                }
            }
            .navigationTitle("Route editor")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) {
                    EditButton()
                    Button("Save", action: save).disabled(!valid || planning || draft.points.isEmpty)
                }
            }
        }
        .fileExporter(isPresented: $exporting, document: DataDocument(GPX.write(draft)),
                      contentType: .routeGPX, defaultFilename: draft.name) { result in
            if case .failure(let error) = result { model.error = error.localizedDescription }
        }
    }

    private var speedBinding: Binding<Double> {
        let factor = model.data.preferences.speed == "mph" ? 1 / 1.609344 :
                     model.data.preferences.speed == "m/s" ? 1 / 3.6 : 1
        return Binding(get: { draft.speed * factor }, set: { draft.speed = $0 / factor })
    }

    private var valid: Bool { !draft.name.trimmingCharacters(in: .whitespaces).isEmpty && (0.5...300).contains(draft.speed) }

    private var duration: String {
        guard valid else { return "—" }
        let seconds = PathSampler(draft.points).meters / (draft.speed / 3.6)
        return Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
    }

    private func playbackTime(_ seconds: Double) -> String {
        Duration.seconds(seconds).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }

    private func changedStops() {
        draft.geometry = []
        camera = .automatic
        mapIdentity = UUID()
    }

    private func add(_ name: String, _ point: Point) {
        draft.stops.append(Place(name: name, point: point))
        changedStops()
    }

    private func directions() {
        planning = true
        let stops = draft.stops
        Task {
            defer { planning = false }
            do {
                let geometry = try await RoutePlanner.directions(stops, walking: walking)
                if stops == draft.stops {
                    draft.geometry = geometry
                    camera = .automatic
                    mapIdentity = UUID()
                }
            } catch { model.error = "Directions could not be calculated. \(error.localizedDescription)" }
        }
    }

    private func save() {
        model.modify { library in
            if let index = library.routes.firstIndex(where: { $0.id == draft.id }) {
                library.routes[index] = draft
            } else { library.routes.append(draft) }
        }
        dismiss()
    }
}

func distance(_ meters: Double, _ preferences: Preferences) -> String {
    if preferences.distance == "Miles" { return String(format: "%.2f mi", meters / 1609.344) }
    return String(format: "%.2f km", meters / 1000)
}
