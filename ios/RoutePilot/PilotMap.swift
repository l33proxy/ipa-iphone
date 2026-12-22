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

    private enum Sheet: String, Identifiable { case search, coordinates, library; var id: Self { self } }

    var body: some View {
        MapReader { proxy in
            Map(position: $camera) {
                if let place = model.point {
                    Annotation("Destination", coordinate: place.point.coordinate, anchor: .bottom) {
                        Image(systemName: "mappin.circle.fill")
                            .font(.system(size: 37)).symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .indigo)
                            .accessibilityLabel("Destination pin")
                            .accessibilityHint("Drag to move, or choose Coordinates to enter a location.")
                            .highPriorityGesture(DragGesture(minimumDistance: 5, coordinateSpace: .named("routeMap"))
                                .onEnded { drag in
                                    if let location = proxy.convert(drag.location, from: .named("routeMap")),
                                       let point = try? Point(location) {
                                        model.point = Place(name: "Dropped pin", point: point)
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
                    Annotation(model.deviceMode ? "Developer test" : "Isolated test", coordinate: location.coordinate) {
                        Image(systemName: "scope").font(.title2).foregroundStyle(.white)
                            .padding(7).background(.orange, in: Circle())
                    }
                }
            }
            .coordinateSpace(name: "routeMap")
            .mapStyle(style)
            .onTapGesture { location in
                if let coordinate = proxy.convert(location, from: .local), let point = try? Point(coordinate) {
                    model.point = Place(name: "Dropped pin", point: point)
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
    }

    private var style: MapStyle {
        switch model.data.preferences.map {
        case "Satellite": .imagery(elevation: .flat)
        case "Hybrid": .hybrid(elevation: .flat)
        default: .standard(elevation: .flat)
        }
    }

    private var topControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(model.deviceMode ? "Developer test" : "Isolated test",
                      systemImage: model.deviceMode ? "iphone" : "scope")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Menu {
                    ForEach(["Standard", "Satellite", "Hybrid"], id: \.self) { name in
                        Button(name) { model.modify { $0.preferences.map = name } }
                    }
                } label: { Label("Map type", systemImage: "square.3.layers.3d").labelStyle(.iconOnly) }
                Button { actual.request() } label: { Label("Find device fix", systemImage: "location").labelStyle(.iconOnly) }
            }
            HStack {
                Button { sheet = .search } label: { Label("Search", systemImage: "magnifyingglass") }
                Spacer()
                Button { sheet = .coordinates } label: { Label("Coordinates", systemImage: "number") }
                Spacer()
                Button { sheet = .library } label: { Label("Saved", systemImage: "bookmark") }
            }
            .font(.footnote.weight(.semibold))
            if let issue = actual.issue { Text(issue).font(.caption) }
        }
        .padding(13)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    private var bottomControls: some View {
        VStack(alignment: .leading, spacing: 10) {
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
            if model.deviceMode || model.restoreNeeded {
                Text(model.status).font(.caption).foregroundStyle(model.restoreNeeded ? .orange : .secondary)
            }
            HStack {
                if model.playing || model.busy || model.restoreNeeded {
                    Button { Task { await model.stop() } } label: {
                        Label(model.restoreNeeded ? "Restore GPS" : "Stop", systemImage: "stop.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button { model.startPoint() } label: {
                        Label("Start test", systemImage: "play.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.point == nil)
                }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .padding(.horizontal, 12).padding(.bottom, 8)
    }

    private var searchPage: some View {
        List {
            TextField("Address or place", text: $query).submitLabel(.search).onSubmit(search)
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
        model.point = place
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
