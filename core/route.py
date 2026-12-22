"""GPX interchange and deterministic distance-based playback for Windows."""
from bisect import bisect_right
from dataclasses import dataclass
from math import asin, cos, isfinite, radians, sin, sqrt
from pathlib import Path
from xml.etree import ElementTree as ET

MAX_FILE = 8 * 1024 * 1024
MAX_POINTS = 50_000
NS = "http://www.topografix.com/GPX/1/1"
ET.register_namespace("", NS)


@dataclass(frozen=True)
class Point:
    lat: float
    lon: float

    def __post_init__(self):
        if not isfinite(self.lat) or not isfinite(self.lon):
            raise ValueError("Coordinates must be finite.")
        if not (-90 <= self.lat <= 90 and -180 <= self.lon <= 180):
            raise ValueError("Latitude must be within ±90 and longitude within ±180.")

    def distance(self, other):
        dy = radians(other.lat - self.lat)
        dx = radians(other.lon - self.lon)
        h = sin(dy / 2)**2 + cos(radians(self.lat)) * cos(radians(other.lat)) * sin(dx / 2)**2
        return 12_742_000 * asin(sqrt(min(1, h)))

    def toward(self, other, fraction):
        delta = (other.lon - self.lon + 540) % 360 - 180
        longitude = (self.lon + delta * fraction + 540) % 360 - 180
        return Point(self.lat + fraction * (other.lat - self.lat), longitude)


class Track:
    def __init__(self, points):
        self.points = tuple(points)
        if not 1 <= len(self.points) <= MAX_POINTS:
            raise ValueError("A route needs between 1 and 50,000 points.")
        self.distances = [0.0]
        for first, second in zip(self.points, self.points[1:]):
            self.distances.append(self.distances[-1] + first.distance(second))

    def sample(self, distance):
        index = bisect_right(self.distances, distance)
        if index == 0:
            return self.points[0]
        if index == len(self.points):
            return self.points[-1]
        start = self.distances[index - 1]
        return self.points[index - 1].toward(
            self.points[index], (distance - start) / (self.distances[index] - start)
        )

    @property
    def meters(self):
        return self.distances[-1]


def _tag(element):
    return element.tag.rsplit("}", 1)[-1]


def read_gpx(path):
    source = Path(path)
    with source.open("rb") as stream:
        data = stream.read(MAX_FILE + 1)
    if len(data) > MAX_FILE:
        raise ValueError("GPX files are limited to 8 MiB.")
    if b"\0" in data or b"<!DOCTYPE" in data.upper() or b"<!ENTITY" in data.upper():
        raise ValueError("Import UTF-8 GPX without XML declarations for document types or entities.")
    try:
        root = ET.fromstring(data)
        if _tag(root) != "gpx":
            raise ValueError("The XML file is missing a GPX root.")
        metadata_name = next((c.text for m in root if _tag(m) == "metadata"
                              for c in m if _tag(c) == "name" and c.text), None)
        routes = []
        for group in root:
            kind = _tag(group)
            if kind not in {"trk", "rte"}:
                continue
            name = next((c.text for c in group if _tag(c) == "name" and c.text),
                        metadata_name or source.stem)
            sections = [c for c in group if _tag(c) == "trkseg"] if kind == "trk" else [group]
            for index, section in enumerate(sections, 1):
                point_tag = "trkpt" if kind == "trk" else "rtept"
                points = [Point(float(c.attrib["lat"]), float(c.attrib["lon"]))
                          for c in section if _tag(c) == point_tag]
                if points:
                    suffix = f" ({index})" if len(sections) > 1 else ""
                    routes.append((name + suffix, Track(points)))
        waypoints = [Point(float(c.attrib["lat"]), float(c.attrib["lon"]))
                     for c in root if _tag(c) == "wpt"]
        if waypoints:
            routes.append((metadata_name or source.stem, Track(waypoints)))
        if not routes:
            raise ValueError("The GPX file contains no usable points.")
        return routes
    except (ET.ParseError, KeyError, OverflowError) as exc:
        raise ValueError("Invalid GPX file.") from exc


def write_gpx(path, name, track):
    def tag(local):
        return f"{{{NS}}}{local}"

    root = ET.Element(tag("gpx"), {"version": "1.1", "creator": "RoutePilot"})
    route = ET.SubElement(root, tag("trk"))
    ET.SubElement(route, tag("name")).text = name
    segment = ET.SubElement(route, tag("trkseg"))
    for point in track.points:
        ET.SubElement(segment, tag("trkpt"), lat=str(point.lat), lon=str(point.lon))
    ET.ElementTree(root).write(path, encoding="utf-8", xml_declaration=True)
