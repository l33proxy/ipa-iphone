import MapKit
import RouteCore
import SwiftUI
import UIKit

struct PilotMap: View {
    @ObservedObject var model: AppModel
    @ObservedObject var actual: ActualLocation
    @State private var camera = MapCameraPosition.automatic
    @State private var sheet: Sheet?
    @State private var query = ""
    @State private var results: [Place] = []
    @State private var searching = false
    @State private var lat = ""
    @State private var lon = ""
    @State private var title = ""
    @FocusState private var searchFocused: Bool

    private enum Sheet: String, Identifiable { case search, coordinates, library; var id: Self { self } }

    var body: some View {
        MapReader { proxy in
            Map(position: $camera) {
                if let place = model.point {
                    Annotation("Destination", coordinate: place.point.coordinate, anchor: .bottom) {
                        Image(systemName: "mappin.circle.fill")
                            .font(.system(size: 37)).symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .teal)
                            .accessibilityLabel("Destination pin")
                            .accessibilityHint("Drag to move, or choose Coordinates to enter a location.")
                            .highPriorityGesture(DragGesture(minimumDistance: 5, coordinateSpace: .named("routeMap"))
                                .onEnded { drag in
                                    if let location = proxy.convert(drag.location, from: .named("routeMap")),
                                       let point = try? Point(location) {
                                        model.selectDestination(Place(name: "Dropped pin", point: point))
                                    }
                                })
                    }
                }
                if let location = actual.point {
                    Annotation("Device fix", coordinate: location.coordinate) {
                        Image(systemName: "location.circle.fill")
                            .font(.title).foregroundStyle(.blue).padding(3).background(.white, in: Circle())
                    }
                }
                if let location = model.testPoint {
                    Annotation(model.displayDeviceMode ? "iPhone GPS position" : "Preview position", coordinate: location.coordinate) {
                        Image(systemName: "scope").font(.title2).foregroundStyle(.white)
                            .padding(7).background(.orange, in: Circle())
                    }
                }
                if model.playing, let route = model.previewPath, route.count > 1 {
                    MapPolyline(coordinates: route.map(\.coordinate)).stroke(.teal, lineWidth: 4)
                }
            }
            .coordinateSpace(name: "routeMap")
            .mapStyle(style)
            .onTapGesture { location in
                if let coordinate = proxy.convert(location, from: .local), let point = try? Point(coordinate) {
                    model.selectDestination(Place(name: "Dropped pin", point: point))
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) { topControls }
            .safeAreaInset(edge: .bottom, spacing: 0) { bottomControls }
        }
        .sheet(item: $sheet) { selection in
            NavigationStack {
                Group {
                    switch selection {
                    case .search: searchPage
                    case .coordinates: coordinatePage
                    case .library: libraryPage
                    }
                }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { sheet = nil } } }
            }
        }
        .onChange(of: actual.point) { _, point in
            if let point { center(point) }
        }
        .onChange(of: model.previewPath?.first) { _, point in
            if let point { center(point) }
        }
    }

    private var style: MapStyle {
        switch model.data.preferences.map {
        case "Satellite": .imagery(elevation: .flat)
        case "Hybrid": .hybrid(elevation: .flat)
        default: .standard(elevation: .flat)
        }
    }

    private var topControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button { sheet = .search } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.teal)
                        Text("Search an address or place").foregroundStyle(.primary)
                            .lineLimit(1).minimumScaleFactor(0.85)
                        Spacer(minLength: 0)
                    }
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 13)
                    .frame(minHeight: 48)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 15))
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens place and address search")
                Spacer()
                Menu {
                    ForEach(["Standard", "Satellite", "Hybrid"], id: \.self) { name in
                        Button {
                            model.modify { $0.preferences.map = name }
                            UISelectionFeedbackGenerator().selectionChanged()
                        } label: {
                            if name == model.data.preferences.map { Label(name, systemImage: "checkmark") }
                            else { Text(name) }
                        }
                    }
                } label: {
                    Image(systemName: "square.3.layers.3d")
                        .font(.body.weight(.semibold))
                        .frame(width: 48, height: 48)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 15))
                        .accessibilityLabel("Map view, \(model.data.preferences.map)")
                }
            }
            HStack {
                Button { sheet = .coordinates } label: { Label("Coordinates", systemImage: "number") }
                Button { sheet = .library } label: { Label("Saved", systemImage: "bookmark") }
                Spacer(minLength: 3)
                Button { actual.request() } label: {
                    Label("Center on real location", systemImage: "location.fill").labelStyle(.iconOnly)
                }
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.regular)
            .font(.footnote.weight(.semibold))
            if let issue = actual.issue {
                Text(issue).font(.caption)
                    .padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 9)
    }

    private var bottomControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let started = model.sessionStartedAt, model.displayDeviceMode {
                sessionStatus(since: started)
            } else {
                Label(model.displayDeviceMode ? "iPhone GPS" : "Isolated preview",
                      systemImage: model.displayDeviceMode ? "iphone" : "scope")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.teal)
            }
            if let point = model.point {
                HStack {
                    VStack(alignment: .leading) {
                        Text(point.name).font(.headline).lineLimit(1)
                        Text(point.point.label).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        model.modify { library in
                            if !library.places.contains(where: { $0.point == point.point }) {
                                library.places.insert(Place(name: point.name, point: point.point), at: 0)
                            }
                        }
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    } label: { Label("Save location", systemImage: "bookmark").labelStyle(.iconOnly) }
                }
            } else {
                Text("Tap the map or search for a destination.").font(.subheadline)
            }
            if (model.displayDeviceMode && model.sessionStartedAt == nil) || (model.restoreNeeded && !model.playing) {
                Text(model.status).font(.caption).foregroundStyle(model.restoreNeeded ? .orange : .secondary)
            }
            if model.playing, let duration = model.playbackDuration {
                ProgressView(value: model.progress) {
                    if let sample = model.routeSample, let mode = sample.mode {
                        Text("\(mode == .walking ? "Walking" : "Driving") · \(speedText(sample.speedKPH, model.data.preferences))")
                    } else {
                        Text("Route playback")
                    }
                } currentValueLabel: {
                    Text(Duration.seconds(max(0, duration - model.playbackElapsed)).formatted(.time(pattern: .minuteSecond)))
                }
            }
            if model.playing, model.playbackDuration == nil {
                Text("Tap the map or choose a search result to move the test pin.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                if model.playing || model.busy || model.restoreNeeded {
                    if model.playing, model.playbackDuration != nil, model.point != nil {
                        Button("Switch to pin", action: model.startPoint).disabled(model.busy)
                            .buttonStyle(.bordered)
                    }
                    Button { Task { await model.stop() } } label: {
                        Label(model.restoreNeeded ? "Restore GPS" : "Stop", systemImage: "stop.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(model.restoreNeeded ? .red : .teal)
                } else {
                    Button { model.startPoint() } label: {
                        Label(model.deviceMode ? "Apply to iPhone" : "Start preview", systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.point == nil)
                }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 23))
        .padding(.horizontal, 12).padding(.bottom, 8)
    }

    private func sessionStatus(since start: Date) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: model.playbackDuration == nil ? "mappin.circle.fill" : "arrow.triangle.turn.up.right.circle.fill")
                .font(.title2)
                .foregroundStyle(.teal)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.playbackDuration == nil ? "GPS pin active" : (model.paused ? "Route paused" : "Route in progress"))
                    .font(.subheadline.weight(.semibold))
                Text(model.locationHoldState.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                Text(start, style: .timer)
                    .font(.callout.weight(.semibold).monospacedDigit())
                    .accessibilityIdentifier("gpsSessionElapsed")
                Text("Session time").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(9)
        .background(.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 13))
    }

    private var searchPage: some View {
        List {
            TextField("Address, place, or coordinates", text: $query)
                .focused($searchFocused).submitLabel(.search).onSubmit(search)
            Button("Search Maps", action: search).disabled(searching || query.trimmingCharacters(in: .whitespaces).isEmpty)
            if searching { ProgressView() }
            ForEach(results) { result in
                Button { select(result) } label: {
                    VStack(alignment: .leading) {
                        Text(result.name)
                        Text(result.point.label).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Find a location")
        .onAppear { searchFocused = true }
    }

    private var coordinatePage: some View {
        Form {
            TextField("Name", text: $title)
            TextField("Latitude", text: $lat).keyboardType(.numbersAndPunctuation)
            TextField("Longitude", text: $lon).keyboardType(.numbersAndPunctuation)
            Button("Use coordinates") {
                guard let latitude = Double(lat.trimmingCharacters(in: .whitespaces)),
                      let longitude = Double(lon.trimmingCharacters(in: .whitespaces)),
                      let point = try? Point(lat: latitude, lon: longitude) else {
                    model.error = RouteError.coordinate.localizedDescription
                    return
                }
                select(Place(name: title.isEmpty ? "Entered coordinates" : title, point: point))
            }
        }
        .navigationTitle("Coordinates")
    }

    private var libraryPage: some View {
        List {
            Section("Saved locations") {
                ForEach(model.data.places) { place in Button(place.name) { select(place) } }
                    .onDelete { indices in model.modify { $0.places.remove(atOffsets: indices) } }
                if model.data.places.isEmpty { Text("No saved locations").foregroundStyle(.secondary) }
            }
            Section("Recent test locations") {
                ForEach(model.data.recent) { place in Button(place.name) { select(place) } }
                if model.data.recent.isEmpty { Text("No recent locations").foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Location library")
    }

    private func search() {
        guard !searching, !query.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let tokens = query.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        if tokens.count == 2, let lat = Double(tokens[0]), let lon = Double(tokens[1]),
           let location = try? Point(lat: lat, lon: lon) {
            select(Place(name: "Entered coordinates", point: location))
            return
        }
        searching = true
        Task {
            defer { searching = false }
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = query
            do {
                let response = try await MKLocalSearch(request: request).start()
                results = response.mapItems.compactMap { item in
                    (try? Point(item.placemark.coordinate)).map { Place(name: item.name ?? $0.label, point: $0) }
                }
                if results.isEmpty { model.error = "Maps found no matching locations." }
            } catch { model.error = "Maps search is unavailable. Check internet access or enter coordinates." }
        }
    }

    private func select(_ place: Place) {
        model.selectDestination(place)
        center(place.point)
        sheet = nil
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func center(_ point: Point) {
        withAnimation(.easeInOut(duration: 0.3)) {
            camera = .region(MKCoordinateRegion(center: point.coordinate, latitudinalMeters: 1400, longitudinalMeters: 1400))
        }
    }
}
