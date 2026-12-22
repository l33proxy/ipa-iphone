import tempfile
import unittest
from pathlib import Path

from core.route import Point, Track
from desktop.geography import GIBS, STREET, USGS, Place, coordinates, photon_places, project, satellite_layer, unproject, visible_tiles
from desktop.library import Library


class MapTests(unittest.TestCase):
    def test_coordinate_entry_and_map_projection(self):
        point = coordinates("40.74413, -73.98401")
        x, y = project(point, 14)
        restored = unproject(x, y, 14)
        self.assertAlmostEqual(point.lat, restored.lat, places=7)
        self.assertAlmostEqual(point.lon, restored.lon, places=7)
        with self.assertRaises(ValueError):
            coordinates("100, 60")

    def test_tiles_wrap_and_respect_resolution(self):
        tiles = list(visible_tiles(0, 256, 500, 300, 2, STREET))
        self.assertTrue(any(key[2] == 3 for key, _ in tiles))
        self.assertTrue(all(0 <= key[3] < 4 for key, _ in tiles))
        x, y = project(Point(38, 120), 14)
        self.assertTrue(all(key[1] == GIBS.max_zoom for key, _ in visible_tiles(x, y, 800, 600, 14, GIBS)))
        self.assertEqual(satellite_layer(Point(40, -74), 13), USGS)
        self.assertEqual(satellite_layer(Point(51, 0), 13), GIBS)

    def test_place_search_accepts_geojson_longitude_first(self):
        response = b'{"features":[{"geometry":{"type":"Point","coordinates":[-73,40]},"properties":{"name":"Park","city":"New York","country":"US"}}]}'
        results = photon_places(response)
        self.assertEqual(results, [Place("Park", Point(40, -73), "New York, US")])
        with self.assertRaises(ValueError):
            photon_places(b"[]")

    def test_library_atomic_round_trip(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "library.json"
            place = Place("Station", Point(40, -73), "New York")
            library = Library(saved=[place], recent=[place], routes=[("Route", Track([place.point]))])
            library.preferences["theme"] = "Dark"
            library.save(path)
            loaded = Library.load(path)
            self.assertEqual(loaded.saved, [place])
            self.assertEqual(loaded.recent, [place])
            self.assertEqual(loaded.routes[0][1].points, (place.point,))
            self.assertEqual(loaded.preferences["theme"], "Dark")
            self.assertEqual(list(Path(directory).iterdir()), [path])
