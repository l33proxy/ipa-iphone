import MapKit
import RouteCore
import SwiftUI

@MainActor
final class MapSuggestions: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published private(set) var results: [MKLocalSearchCompletion] = []
    @Published private(set) var unavailable = false
    private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest, .query]
    }

    func update(_ fragment: String) {
        unavailable = false
        if fragment.count < 2 {
            completer.queryFragment = ""
            completer.cancel()
            results = []
        } else {
            completer.queryFragment = fragment
        }
    }

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        guard !completer.queryFragment.isEmpty else { return }
        unavailable = false
        results = Array(completer.results.prefix(12))
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        guard !completer.queryFragment.isEmpty else { return }
        results = []
        unavailable = true
    }
}

struct PlacePicker: View {
    let title: String
    let onSelect: (Place) -> Void
    @StateObject private var suggestions = MapSuggestions()
    @State private var query = ""
    @State private var results: [Place] = []
    @State private var lookup: MKLocalSearch?
    @State private var error: String?
    @FocusState private var focused: Bool

    private var fragment: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        List {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Address, place, or coordinates", text: $query)
                    .focused($focused)
                    .submitLabel(.search)
                    .onSubmit(submit)
                    .accessibilityIdentifier("placeSearchQuery")
                if !query.isEmpty {
                    Button("Clear search", systemImage: "xmark.circle.fill") { query = "" }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                }
            }
            if lookup != nil { ProgressView() }
            if let error { Text(error).font(.footnote).foregroundStyle(.secondary) }
            if let point = coordinate {
                Button { onSelect(Place(name: "Entered coordinates", point: point)) } label: {
                    searchRow("Use coordinates", point.label, icon: "location")
                }
            } else if !results.isEmpty {
                ForEach(results) { place in
                    Button { onSelect(place) } label: { searchRow(place.name, place.point.label, icon: "mappin") }
                }
            } else if !fragment.isEmpty {
                ForEach(Array(suggestions.results.enumerated()), id: \.offset) { _, result in
                    Button { resolve(MKLocalSearch.Request(completion: result), selectSingle: true) } label: {
                        searchRow(result.title, result.subtitle, icon: "mappin.and.ellipse")
                    }
                }
                if suggestions.unavailable {
                    Text("Suggestions are unavailable. Search Maps or enter coordinates.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Button("Search Maps", action: submit).disabled(lookup != nil)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { focused = true }
        .onDisappear { lookup?.cancel(); lookup = nil; suggestions.update("") }
        .onChange(of: query) { _, _ in
            lookup?.cancel()
            lookup = nil
            results = []
            error = nil
            suggestions.update(coordinate == nil ? fragment : "")
        }
    }

    private var coordinate: Point? {
        let parts = fragment.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let lat = Double(parts[0].trimmingCharacters(in: .whitespaces)),
              let lon = Double(parts[1].trimmingCharacters(in: .whitespaces)) else { return nil }
        return try? Point(lat: lat, lon: lon)
    }

    private func submit() {
        if let coordinate { onSelect(Place(name: "Entered coordinates", point: coordinate)); return }
        guard !fragment.isEmpty else { return }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = fragment
        resolve(request, selectSingle: false)
    }

    private func resolve(_ request: MKLocalSearch.Request, selectSingle: Bool) {
        lookup?.cancel()
        let search = MKLocalSearch(request: request)
        lookup = search
        error = nil
        Task {
            do {
                let response = try await search.start()
                guard lookup === search else { return }
                lookup = nil
                results = response.mapItems.compactMap { item in
                    (try? Point(item.placemark.coordinate)).map { Place(name: item.name ?? $0.label, point: $0) }
                }
                if selectSingle, results.count == 1, let place = results.first { onSelect(place) }
                if results.isEmpty { error = "Maps found no matching places." }
            } catch {
                guard lookup === search else { return }
                lookup = nil
                self.error = "Maps search is unavailable. Check internet access or enter coordinates."
            }
        }
    }

    private func searchRow(_ title: String, _ subtitle: String, icon: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if !subtitle.isEmpty { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
            }
        } icon: {
            Image(systemName: icon).foregroundStyle(.teal)
        }
    }
}
