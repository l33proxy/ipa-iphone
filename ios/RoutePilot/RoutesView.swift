import MapKit
import RouteCore
import SwiftUI

struct RoutesView: View {
    @ObservedObject var model: AppModel
    @State private var sheet: RouteSheet?
    @State private var importing = false

    private enum RouteSheet: Identifiable {
        case editor(Route), trip(TripSheet)
        var id: String {
            switch self {
            case .editor(let route): return route.id.uuidString
            case .trip(let trip): return trip.rawValue
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if model.data.routes.isEmpty {
                    ContentUnavailableView("No routes", systemImage: "point.topleft.down.to.point.bottomright.curvepath",
                                           description: Text("Create a route or import a GPX file."))
                }
                ForEach(model.data.routes) { route in
                    Button { sheet = .editor(route) } label: {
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
                        Button("New route", systemImage: "plus") { sheet = .editor(Route(name: "New route")) }
                        Button("Drive Now", systemImage: "car.side") { sheet = .trip(.drive) }
                        Button("Find a Flight", systemImage: "airplane") { sheet = .trip(.flight) }
                        Button("Import GPX", systemImage: "square.and.arrow.down") { importing = true }
                    } label: { Label("Add route", systemImage: "plus.circle") }
                }
            }
        }
        .sheet(item: $sheet) { opened in
            switch opened {
            case .editor(let route): RouteEditor(model: model, draft: route)
            case .trip(let trip):
                NavigationStack {
                    Group {
                        switch trip {
                        case .drive:
                            DrivePlannerView(model: model, origin: model.testPoint.map { Place(name: "Active GPS position", point: $0) },
                                             destination: model.point)
                        case .flight: FlightSearchView(model: model)
                        }
                    }
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { sheet = nil } } }
                }
            }
        }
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
    @State private var directionsMode = DirectionsMode.driving
    @State private var roadLimits = false
    @State private var requestedDirections: Task<Void, Never>?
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
                    if let sections = draft.sections {
                        Picker("Playback pace", selection: Binding(get: { draft.estimatedPace == true },
                                                                  set: { draft.estimatedPace = $0 })) {
                            Text("Route estimate").tag(true)
                            Text("Fixed speed").tag(false)
                        }
                        let known = sections.filter { $0.speedLimitKPH != nil }.count
                        if known > 0 {
                            let driving = sections.filter { $0.mode == .driving }.count
                            LabeledContent("Mapped speed limits", value: "\(known) of \(driving) driving sections")
                        }
                        if draft.smoothDriving == true {
                            LabeledContent("Mapped stops", value: "\(sections.filter { $0.trafficControl != nil }.count)")
                        }
                    }
                    if let flight = draft.flightPlan {
                        LabeledContent("Recorded", value: flight.recordedAt.formatted(date: .abbreviated, time: .shortened))
                        if flight.hasGaps { Text("Playback interpolates gaps in the recorded flight track.").font(.caption) }
                        Link("Flight tracks from ADS-B Aero", destination: URL(string: "https://adsb.aero/")!)
                    }
                    if draft.estimatedPace != true || draft.sections == nil {
                        HStack {
                            Text("Speed (\(model.data.preferences.speed))")
                            Spacer()
                            TextField("Speed", value: speedBinding, format: .number)
                                .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90)
                        }
                    }
                    if !draft.geometry.isEmpty {
                        Text("Track geometry is preserved until you edit the waypoints or request new directions.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if draft.flightPlan == nil {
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
                    Picker("Directions mode", selection: $directionsMode) {
                        ForEach(DirectionsMode.allCases) { Text($0.title).tag($0) }
                    }
                    if directionsMode == .driveThenWalk {
                        Text("Drive to the second-to-last waypoint, then walk to the final waypoint.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if directionsMode != .walking {
                        Toggle("Use mapped road speed limits", isOn: $roadLimits)
                        if roadLimits {
                            Text("Driving waypoints go to the public Valhalla service when you calculate. Coverage varies by road.")
                                .font(.caption).foregroundStyle(.secondary)
                            Link("Road data © OpenStreetMap contributors", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                        }
                    }
                    Button(requestedDirections != nil ? "Calculating…" : "Calculate directions", action: directions)
                        .disabled(requestedDirections != nil || draft.stops.count < directionsMode.minimumStops)
                  }
                }
                Section("Test playback") {
                    if model.playing || model.busy || model.restoreNeeded {
                        ProgressView(value: model.progress) { Text("Playback timeline") } currentValueLabel: {
                            Text(model.progress.formatted(.percent.precision(.fractionLength(0))))
                        }
                        if let total = model.playbackDuration {
                            LabeledContent("Elapsed", value: playbackTime(model.playbackElapsed) + " / " + playbackTime(total))
                        }
                        if let sample = model.routeSample {
                            LabeledContent(sample.mode?.activityName ?? "Playback speed",
                                           value: speedText(sample.speedKPH, model.data.preferences))
                            if let stop = sample.waitingAt {
                                Label(stop == .stopSign ? "Stopped at stop sign" : "Waiting at traffic light", systemImage: "stop.circle")
                            }
                            if let limit = sample.speedLimitKPH {
                                LabeledContent("Mapped speed limit", value: speedText(limit, model.data.preferences))
                            }
                        }
                        Button(model.paused ? "Resume" : "Pause") { model.togglePause() }
                            .disabled(!model.playing || model.busy || model.playbackDuration == nil)
                        Button("Restart this route") { Task { await model.restart(draft) } }.disabled(!valid || model.busy)
                        Button(model.restoreNeeded ? "Stop and restore GPS" : "Stop", role: .destructive) {
                            Task { await model.stop() }
                        }
                    } else {
                        Button(model.deviceMode ? "Play on iPhone" : "Preview route") { model.startRoute(draft) }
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
                    Button("Save", action: save).disabled(!valid || requestedDirections != nil || draft.points.isEmpty)
                }
            }
        }
        .onAppear {
            if let sections = draft.sections {
                if sections.first?.mode == .walking { directionsMode = .walking }
                else if sections.last?.mode == .walking { directionsMode = .driveThenWalk }
                roadLimits = sections.contains { $0.speedLimitKPH != nil }
            }
        }
        .onDisappear { requestedDirections?.cancel() }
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

    private var valid: Bool { !draft.name.trimmingCharacters(in: .whitespaces).isEmpty && draft.speedRange.contains(draft.speed) }

    private var duration: String {
        guard valid else { return "—" }
        let seconds = RoutePlayback(draft).duration
        return Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
    }

    private func playbackTime(_ seconds: Double) -> String {
        Duration.seconds(seconds).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }

    private func changedStops() {
        requestedDirections?.cancel()
        draft.geometry = []
        draft.sections = nil
        draft.estimatedPace = nil
        draft.smoothDriving = nil
        camera = .automatic
        mapIdentity = UUID()
    }

    private func add(_ name: String, _ point: Point) {
        draft.stops.append(Place(name: name, point: point))
        changedStops()
    }

    private func directions() {
        let stops = draft.stops
        let mode = directionsMode
        let limitRoads = roadLimits
        requestedDirections = Task {
            defer { requestedDirections = nil }
            do {
                let route = try await RoutePlanner.directions(stops, mode: mode, roadLimits: limitRoads)
                try Task.checkCancellation()
                if stops == draft.stops, mode == directionsMode, limitRoads == roadLimits {
                    draft.geometry = route.points
                    draft.sections = route.sections
                    draft.estimatedPace = true
                    draft.smoothDriving = mode != .walking
                    camera = .automatic
                    mapIdentity = UUID()
                    if limitRoads, mode != .walking, !route.sections.contains(where: { $0.speedLimitKPH != nil }) {
                        model.error = "No posted speed limits were available on this route. Playback uses the routing estimate."
                    }
                }
            } catch is CancellationError {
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

func speedText(_ kph: Double, _ preferences: Preferences) -> String {
    let value = preferences.speed == "mph" ? kph / 1.609344 : preferences.speed == "m/s" ? kph / 3.6 : kph
    return value.formatted(.number.precision(.fractionLength(0...1))) + " " + preferences.speed
}
