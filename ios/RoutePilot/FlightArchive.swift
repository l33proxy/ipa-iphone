import Foundation
import RouteCore

enum FlightArchive {
    private static let endpoint = URL(string: "https://adsb.aero/api/v1/")!

    struct Flight: Decodable, Identifiable {
        var id: String { flightId }
        let flightId: String
        let callsign: String?
        let `operator`: String?
        let startTs: String
        let endTs: String
        let startAirportIdent: String?
        let endAirportIdent: String?
        let pointCount: Int

        var displayName: String { callsign ?? `operator` ?? "Recorded flight" }
        var airports: String {
            "\(startAirportIdent ?? "Departure unavailable") → \(endAirportIdent ?? "Arrival unavailable")"
        }
        var recordedAt: Date? {
            let parser = ISO8601DateFormatter()
            if let date = parser.date(from: startTs) { return date }
            parser.formatOptions.insert(.withFractionalSeconds)
            return parser.date(from: startTs)
        }
    }

    private struct Matches: Decodable { let flights: [Flight] }
    private struct Airport: Decodable { let ident: String; let lat: Double; let lon: Double }
    private struct Track: Decodable {
        struct Geometry: Decodable { let coordinates: [[[Double]]] }
        let path: Geometry?
        let timestamps: [[Double]]?
    }

    private static let airlinePrefixes = [
        "AA": "AAL", "AC": "ACA", "AF": "AFR", "AS": "ASA", "BA": "BAW", "B6": "JBU",
        "DL": "DAL", "EK": "UAE", "EY": "ETD", "FR": "RYR", "IB": "IBE", "JL": "JAL",
        "KL": "KLM", "LH": "DLH", "NH": "ANA", "QF": "QFA", "QR": "QTR", "SQ": "SIA",
        "TK": "THY", "UA": "UAL", "U2": "EZY", "VS": "VIR", "WN": "SWA", "WS": "WJA"
    ]

    static func matching(_ flightNumber: String, from origin: String, to destination: String) async throws -> [Flight] {
        let entered = normalized(flightNumber)
        var callsign: String?
        if !entered.isEmpty {
            guard (3...8).contains(entered.count), allowedCode(entered) else {
                throw LinkError.failure("Enter a flight number such as AA100 or an ICAO callsign such as AAL100.")
            }
            let prefix = String(entered.prefix(2))
            callsign = airlinePrefixes[prefix].flatMap { icao in
                let number = entered.dropFirst(2)
                return number.first?.isNumber == true ? icao + String(number) : nil
            } ?? entered
        }
        let departure = normalized(origin)
        let arrival = normalized(destination)
        guard callsign != nil || (!departure.isEmpty && !arrival.isEmpty) else {
            throw LinkError.failure("Enter a flight number or both airport codes.")
        }
        var predicates: [[String: Any]] = []
        if let callsign { predicates.append(["callsign_prefix": callsign]) }
        let start = try await airport(departure)
        let end = try await airport(arrival)
        if let start { predicates.append(airportPredicate(start, mode: "start")) }
        if let end { predicates.append(airportPredicate(end, mode: "end")) }
        let match: [String: Any] = predicates.count == 1 ? predicates[0] : ["and": predicates]
        let response: Matches = try await request("query", body: [
            "match": match, "window_days": 7, "limit": 120, "include_path": false
        ])
        return Array(response.flights.filter { flight in
            flight.pointCount >= 8 && (callsign == nil || flight.callsign.map(normalized) == callsign) &&
                (start == nil || flight.startAirportIdent == start?.ident) && (end == nil || flight.endAirportIdent == end?.ident)
        }.prefix(12))
    }

    static func makeRoute(_ flight: Flight) async throws -> Route {
        guard let recordedAt = flight.recordedAt else { throw unusableTrack }
        let track: Track = try await request("flights", id: flight.id)
        guard let lines = track.path?.coordinates, let timestamps = track.timestamps, lines.count == timestamps.count else {
            throw unusableTrack
        }
        var points: [Point] = []
        var sections: [RouteSection] = []
        var lastTimestamp: Double?
        var hasGaps = lines.count > 1
        for (line, times) in zip(lines, timestamps) {
            guard line.count == times.count else { throw unusableTrack }
            for (coordinates, timestamp) in zip(line, times) {
                guard points.count < 50_000, coordinates.count >= 2, timestamp.isFinite else { throw unusableTrack }
                let point = try Point(lat: coordinates[1], lon: coordinates[0])
                if let lastTimestamp, let previous = points.last {
                    let seconds = timestamp - lastTimestamp
                    guard seconds > 0 else { continue }
                    let speed = previous.distance(to: point) / seconds * 3.6
                    if speed > 1500 { hasGaps = true; continue }
                    if seconds > 180 { hasGaps = true }
                    sections.append(RouteSection(endIndex: points.count, seconds: seconds, mode: .flight))
                }
                lastTimestamp = timestamp
                points.append(point)
            }
        }
        guard points.count >= 2, !sections.isEmpty else { throw unusableTrack }
        let stops = [Place(name: flight.startAirportIdent ?? "First recorded fix", point: points[0]),
                     Place(name: flight.endAirportIdent ?? "Last recorded fix", point: points[points.count - 1])]
        var route = Route(name: "\(flight.displayName) · \(flight.airports)", stops: stops, geometry: points, speed: 830)
        route.sections = sections
        route.estimatedPace = true
        route.flightPlan = FlightPlanSource(recordID: flight.id, callsign: flight.displayName,
                                           departure: flight.startAirportIdent, arrival: flight.endAirportIdent,
                                           recordedAt: recordedAt, hasGaps: hasGaps)
        return route
    }

    private static func airport(_ code: String) async throws -> Airport? {
        guard !code.isEmpty else { return nil }
        guard (3...4).contains(code.count), allowedCode(code) else { throw LinkError.failure("Enter a three- or four-letter airport code.") }
        return try await request("airports", id: code)
    }

    private static func airportPredicate(_ airport: Airport, mode: String) -> [String: Any] {
        return ["endpoint_within": ["mode": mode, "geometry": ["type": "Circle", "coordinates": [airport.lon, airport.lat], "radius": 25_000]]]
    }

    private static func request<T: Decodable>(_ path: String, id: String? = nil, body: [String: Any]? = nil) async throws -> T {
        let collection = endpoint.appendingPathComponent(path)
        let url = id.map { collection.appendingPathComponent($0) } ?? collection
        var request = URLRequest(url: url, timeoutInterval: 25)
        request.setValue("RoutePilot/0.6 (https://github.com/l33proxy/ipa-iphone)", forHTTPHeaderField: "User-Agent")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode, status == 200 else {
            throw LinkError.failure("The flight archive could not return this flight or airport. Try another entry or retry later.")
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(T.self, from: data)
    }

    private static func normalized(_ value: String) -> String { value.uppercased().filter { !$0.isWhitespace && $0 != "-" } }
    private static func allowedCode(_ value: String) -> Bool { value.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) } }
    private static let unusableTrack = LinkError.failure("This archive entry does not contain a usable recorded track.")
}
