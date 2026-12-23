import Foundation
import MapKit
import RouteCore
import SwiftUI

enum TripSheet: String, Identifiable {
    case drive, flight
    var id: Self { self }
}

struct DrivePlannerView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var actual: ActualLocation
    @Environment(\.dismiss) private var dismiss
    @State private var origin: Place?
    @State private var destination: Place?
    @State private var choosing: Endpoint?
    @State private var route: Route?
    @State private var work: Task<Void, Never>?
    @State private var issue: String?
    @State private var waitingForFix = false

    private enum Endpoint: String, Identifiable {
        case origin, destination
        var id: Self { self }
        var title: String { self == .origin ? "Choose start" : "Choose destination" }
    }

    init(model: AppModel, origin: Place?, destination: Place?) {
        self.model = model
        actual = model.actual
        _origin = State(initialValue: origin)
        _destination = State(initialValue: destination)
    }

    var body: some View {
        Form {
            Section("Drive") {
                Button { choosing = .origin } label: { LabeledContent("From", value: origin?.name ?? "Choose start") }
                Button { choosing = .destination } label: { LabeledContent("To", value: destination?.name ?? "Choose destination") }
                Button("Use current location", systemImage: "location") { useCurrentPosition() }
                if waitingForFix { ProgressView("Getting current location…") }
                Button(work == nil ? "Calculate drive" : "Calculating…", action: calculate)
                    .disabled(work != nil || origin == nil || destination == nil || origin?.point == destination?.point)
            }
            if let issue { Section { Text(issue).foregroundStyle(.secondary) } }
            if let route {
                Section("Calculated route") {
                    TripRoutePreview(route: route)
                    let playback = RoutePlayback(route)
                    LabeledContent("Distance", value: distance(PathSampler(route.points).meters, model.data.preferences))
                    LabeledContent("Duration", value: tripDuration(playback.duration))
                    let sections = route.sections ?? []
                    LabeledContent("Speed-limit coverage", value: "\(sections.filter { $0.speedLimitKPH != nil }.count) of \(sections.count) sections")
                    LabeledContent("Mapped stops", value: "\(sections.filter { $0.trafficControl != nil }.count)")
                    TripActions(model: model, route: route, playTitle: "Drive Now", onFinish: { dismiss() })
                }
            }
            Section {
                Link("Road data © OpenStreetMap contributors", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                Text("The route uses mapped road limits and simulated waits at mapped stop signs and lights.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Drive Now")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: actual.point) { _, point in
            if waitingForFix, let point { set(.origin, to: Place(name: "Current iPhone location", point: point)) }
        }
        .onChange(of: actual.issue) { _, message in
            if waitingForFix, let message { waitingForFix = false; issue = message }
        }
        .sheet(item: $choosing) { endpoint in
            NavigationStack {
                PlacePicker(title: endpoint.title) { set(endpoint, to: $0); choosing = nil }
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { choosing = nil } } }
            }
        }
        .onDisappear { work?.cancel() }
    }

    private func set(_ endpoint: Endpoint, to place: Place) {
        work?.cancel()
        waitingForFix = false
        route = nil
        issue = nil
        if endpoint == .origin { origin = place } else { destination = place }
    }

    private func useCurrentPosition() {
        if let current = model.testPoint {
            set(.origin, to: Place(name: "Active GPS position", point: current))
        } else if let current = actual.point {
            set(.origin, to: Place(name: "Current iPhone location", point: current))
        } else {
            waitingForFix = true
            actual.request()
            if let message = actual.issue { waitingForFix = false; issue = message }
        }
    }

    private func calculate() {
        guard let origin, let destination else { return }
        work = Task {
            defer { work = nil }
            issue = nil
            do {
                let result = try await RoutePlanner.directions([origin, destination], mode: .driving, roadLimits: true)
                try Task.checkCancellation()
                var prepared = Route(name: "\(origin.name) → \(destination.name)", stops: [origin, destination], geometry: result.points, speed: 40)
                prepared.sections = result.sections
                prepared.estimatedPace = true
                prepared.smoothDriving = true
                route = prepared
            } catch is CancellationError {
            } catch { issue = error.localizedDescription }
        }
    }
}

struct FlightSearchView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var origin = ""
    @State private var destination = ""
    @State private var matches: [FlightArchive.Flight] = []
    @State private var route: Route?
    @State private var work: Task<Void, Never>?
    @State private var issue: String?

    var body: some View {
        Form {
            Section("Flight lookup") {
                field("Flight number or callsign", text: $input)
                field("Departure airport code", text: $origin)
                field("Arrival airport code", text: $destination)
                Button("Find recorded flights", action: find)
                    .disabled(work != nil || (input.isEmpty && (origin.isEmpty || destination.isEmpty)))
                if work != nil { ProgressView() }
                if let issue { Text(issue).font(.footnote).foregroundStyle(.secondary) }
            }
            if let route, let flight = route.flightPlan {
                Section("Replay \(flight.callsign)") {
                    TripRoutePreview(route: route)
                    LabeledContent("Duration", value: tripDuration(RoutePlayback(route).duration))
                    LabeledContent("Recorded", value: flight.recordedAt.formatted(date: .abbreviated, time: .shortened))
                    if flight.hasGaps { Text("The archive has gaps. Playback interpolates between available fixes.").font(.footnote) }
                    TripActions(model: model, route: route, playTitle: "Fly Now", onFinish: { dismiss() })
                }
            }
            if !matches.isEmpty {
                Section("Recorded flights") {
                    ForEach(matches) { flight in
                        Button { load(flight) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(flight.displayName).font(.headline)
                                Text(flight.airports)
                                if let recorded = flight.recordedAt {
                                    Text(recorded.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .disabled(work != nil)
                    }
                }
            }
            Section {
                Link("Flight tracks from ADS-B Aero", destination: URL(string: "https://adsb.aero/")!)
                Text("Recorded GPS tracks for simulation. Coverage depends on the aircraft and reception.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Find a Flight")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { work?.cancel() }
    }

    private func field(_ label: String, text: Binding<String>) -> some View {
        TextField(label, text: text).textInputAutocapitalization(.characters).autocorrectionDisabled()
            .disabled(work != nil)
    }

    private func find() {
        let values = (input, origin, destination)
        route = nil
        matches = []
        issue = nil
        work = Task {
            defer { work = nil }
            do {
                let flights = try await FlightArchive.matching(values.0, from: values.1, to: values.2)
                try Task.checkCancellation()
                matches = flights
                if flights.isEmpty { issue = "No matching flight was recorded in the latest seven days. Try its ICAO callsign or the airports." }
            } catch is CancellationError {
            } catch { issue = error.localizedDescription }
        }
    }

    private func load(_ flight: FlightArchive.Flight) {
        issue = nil
        route = nil
        work = Task {
            defer { work = nil }
            do {
                let replay = try await FlightArchive.makeRoute(flight)
                try Task.checkCancellation()
                route = replay
            } catch is CancellationError {
            } catch { issue = error.localizedDescription }
        }
    }
}

private struct TripRoutePreview: View {
    let route: Route

    var body: some View {
        Map(initialPosition: .automatic, interactionModes: []) {
            MapPolyline(coordinates: route.points.map(\.coordinate)).stroke(.teal, lineWidth: 4)
            if let start = route.points.first { Marker("Start", coordinate: start.coordinate) }
            if let end = route.points.last { Marker("End", coordinate: end.coordinate) }
        }
        .frame(height: 170)
        .id(route.id)
        .accessibilityLabel("Planned route map")
    }
}

private struct TripActions: View {
    @ObservedObject var model: AppModel
    let route: Route
    let playTitle: String
    let onFinish: () -> Void

    var body: some View {
        Button(playTitle) { if model.startRoute(route) { onFinish() } }
            .disabled(model.busy || (model.restoreNeeded && !model.playing))
        Button("Save and Schedule", systemImage: "calendar.badge.plus") { model.scheduleRoute(route); onFinish() }
    }
}

private func tripDuration(_ time: Double) -> String {
    Duration.seconds(time).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
}
