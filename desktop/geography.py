"""Map projection, tile sources and address-result decoding."""
from dataclasses import dataclass
import json
from math import asin, atan, degrees, exp, floor, log, pi, radians, sin

from core.route import Point

TILE = 256
MAX_LAT = 85.05112878
INITIAL_CENTER = Point(40.746, -73.982)
INITIAL_ZOOM = 12


@dataclass(frozen=True)
class Layer:
    name: str
    max_zoom: int
    template: str
    attribution: str

    def url(self, zoom, column, row):
        return self.template.format(z=zoom, x=column, y=row)


STREET = Layer("Street", 19, "https://tile.openstreetmap.org/{z}/{x}/{y}.png",
               '© <a href="https://www.openstreetmap.org/copyright">OpenStreetMap contributors</a>')
GIBS = Layer("Satellite", 8,
             "https://gibs.earthdata.nasa.gov/wmts/epsg3857/best/BlueMarble_ShadedRelief_Bathymetry/default/GoogleMapsCompatible_Level8/{z}/{y}/{x}.jpeg",
             '<a href="https://science.nasa.gov/earth/earth-observatory/blue-marble-next-generation/">NASA Blue Marble</a> · regional detail')
USGS = Layer("Aerial imagery", 16,
             "https://basemap.nationalmap.gov/arcgis/rest/services/USGSImageryOnly/MapServer/tile/{z}/{y}/{x}",
             '<a href="https://basemap.nationalmap.gov/arcgis/rest/services/USGSImageryOnly/MapServer">USGS The National Map</a> · USDA NAIP')


@dataclass(frozen=True)
class Place:
    name: str
    point: Point
    detail: str = ""


def satellite_layer(center, zoom):
    # USGS supplies close-up aerial imagery across the continental US.
    return USGS if zoom >= 9 and 25 <= center.lat <= 49 and -125 <= center.lon <= -66 else GIBS


def project(point, zoom):
    size = TILE * 2**zoom
    s = sin(radians(min(MAX_LAT, max(-MAX_LAT, point.lat))))
    return size * (point.lon + 180) / 360, size * (0.5 - log((1 + s) / (1 - s)) / (4 * pi))


def unproject(x, y, zoom):
    size = TILE * 2**zoom
    y = max(0, min(size, y))
    return Point(degrees(2 * atan(exp(pi * (1 - 2 * y / size))) - pi / 2), (x / size * 360) % 360 - 180)


def wrap_delta(delta, zoom):
    size = TILE * 2**zoom
    return (delta + size / 2) % size - size / 2


def visible_tiles(x, y, width, height, zoom, layer):
    source_zoom = min(zoom, layer.max_zoom)
    size = TILE * 2**(zoom - source_zoom)
    columns = 2**source_zoom
    left, top = x - width / 2, y - height / 2
    for row in range(max(0, floor(top / size)), min(columns, floor((top + height) / size) + 1)):
        for column in range(floor(left / size), floor((left + width) / size) + 1):
            yield (layer, source_zoom, column % columns, row), (column * size - left, row * size - top, size)


def coordinates(text):
    lat, lon = text.strip().split(",")
    return Point(float(lat), float(lon))


def photon_places(data):
    if len(data) > 512_000:
        raise ValueError("Search response exceeds its size limit.")
    body = json.loads(data)
    if not isinstance(body, dict) or not isinstance(body.get("features"), list):
        raise ValueError("Search response is unavailable.")
    results = []
    for item in body["features"][:7]:
        try:
            geo = item["geometry"]
            if geo["type"] != "Point":
                continue
            lon, lat = geo["coordinates"][:2]
            point = Point(float(lat), float(lon))
            props = item["properties"]
            street = " ".join(str(props.get(value, "")) for value in ("housenumber", "street")).strip()
            name = props.get("name") or street or props.get("city") or props.get("country")
            if not name:
                continue
            location = list(dict.fromkeys(str(props[key]) for key in ("city", "state", "country")
                                          if props.get(key) and props[key] != name))
            results.append(Place(str(name)[:160], point, ", ".join(location)[:240]))
        except (KeyError, TypeError, ValueError):
            continue
    return results
