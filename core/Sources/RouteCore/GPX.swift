import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

public enum GPX {
    public static func read(_ data: Data, fallback: String = "Imported route") throws -> [Route] {
        guard data.count <= 8 * 1024 * 1024, let text = String(data: data, encoding: .utf8),
              !text.contains("\u{0}"), !text.uppercased().contains("<!DOCTYPE"),
              !text.uppercased().contains("<!ENTITY") else { throw RouteError.gpx }
        let delegate = Reader()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse(), delegate.root, !delegate.invalid else { throw RouteError.gpx }
        var routes = delegate.results.map { name, points in
            Route(name: name.isEmpty ? fallback : name, stops: endpoints(points), geometry: points)
        }
        if !delegate.waypoints.isEmpty {
            let points = delegate.waypoints
            routes.append(Route(name: fallback, stops: endpoints(points), geometry: points))
        }
        guard !routes.isEmpty else { throw RouteError.gpx }
        return routes
    }

    private static func endpoints(_ points: [Point]) -> [Place] {
        guard let first = points.first else { return [] }
        var result = [Place(name: "Start", point: first)]
        if points.count > 1, let last = points.last { result.append(Place(name: "Finish", point: last)) }
        return result
    }

    public static func write(_ route: Route) -> Data {
        let name = route.name.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        let points = route.points.map { "<trkpt lat=\"\($0.lat)\" lon=\"\($0.lon)\"/>" }.joined()
        return Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx xmlns="http://www.topografix.com/GPX/1/1" version="1.1" creator="RoutePilot">
        <trk><name>\(name)</name><trkseg>\(points)</trkseg></trk></gpx>
        """.utf8)
    }
}

private final class Reader: NSObject, XMLParserDelegate {
    var stack: [String] = []
    var root = false
    var invalid = false
    var results: [(String, [Point])] = []
    var waypoints: [Point] = []
    var segment: [Point] = []
    var group: [[Point]] = []
    var name = ""
    var nameText: String?
    var count = 0

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        stack.append(element)
        if stack.count > 64 { invalid = true; parser.abortParsing(); return }
        switch stack {
        case ["gpx"]: root = true
        case ["gpx", "trk"], ["gpx", "rte"]: name = ""; group = []
        case ["gpx", "trk", "trkseg"]: segment = []
        case ["gpx", "trk", "name"], ["gpx", "rte", "name"]: nameText = ""
        case ["gpx", "wpt"], ["gpx", "rte", "rtept"], ["gpx", "trk", "trkseg", "trkpt"]:
            count += 1
            guard count <= 50_000, let lat = attributes["lat"].flatMap(Double.init),
                  let lon = attributes["lon"].flatMap(Double.init),
                  let coordinate = try? Point(lat: lat, lon: lon) else {
                invalid = true; parser.abortParsing(); return
            }
            if element == "wpt" { waypoints.append(coordinate) } else { segment.append(coordinate) }
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { nameText?.append(string) }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        switch stack {
        case ["gpx", "trk", "name"], ["gpx", "rte", "name"]:
            name = nameText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            nameText = nil
        case ["gpx", "trk", "trkseg"], ["gpx", "rte"]:
            if !segment.isEmpty { group.append(segment) }
            segment = []
            if element == "rte" { appendGroup() }
        case ["gpx", "trk"]: appendGroup()
        default: break
        }
        _ = stack.popLast()
    }

    private func appendGroup() {
        for (offset, points) in group.enumerated() {
            let label = group.count > 1 && !name.isEmpty ? "\(name) (\(offset + 1))" : name
            results.append((label, points))
        }
        group = []
    }
}
