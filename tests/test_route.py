import tempfile
import unittest
from pathlib import Path

from core.route import Point, Track, read_gpx, write_gpx


class RouteTests(unittest.TestCase):
    def test_coordinates(self):
        for lat, lon in [(91, 0), (0, -180.01), (float("nan"), 0), (0, float("inf"))]:
            with self.subTest(lat=lat, lon=lon), self.assertRaises(ValueError):
                Point(lat, lon)
        self.assertEqual(Point(-90, -180).lon, -180)

    def test_dateline_and_duplicates(self):
        first, last = Point(0, 179.9), Point(0, -179.9)
        track = Track([first, first, last])
        self.assertAlmostEqual(track.meters, 22_239, delta=2)
        self.assertAlmostEqual(abs(track.sample(track.meters / 2).lon), 180)
        self.assertEqual(track.sample(track.meters * 2), last)

    def test_gpx_roundtrip_and_names(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "test.gpx"
            original = Track([Point(47, 9), Point(48, 9)])
            write_gpx(path, "A & B", original)
            routes = read_gpx(path)
            self.assertEqual(routes[0][0], "A & B")
            self.assertEqual(routes[0][1].points, original.points)

    def test_gpx_corruption_is_rejected(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "test.gpx"
            for value in ["<gpx/>", '<gpx><wpt lat="0" lon="181"/></gpx>',
                          "<!DOCTYPE gpx><gpx/>", "<foo/>", "<gpx><rtept>"]:
                path.write_text(value, encoding="utf-8")
                with self.subTest(value=value), self.assertRaises(ValueError):
                    read_gpx(path)

    def test_segments_and_waypoints(self):
        text = """<gpx><trk><name>Walk</name>
        <trkseg><trkpt lat="1" lon="2"/></trkseg>
        <trkseg><trkpt lat="3" lon="4"/></trkseg></trk>
        <wpt lat="5" lon="6"/></gpx>"""
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "mixed.gpx"
            path.write_text(text, encoding="utf-8")
            self.assertEqual([(n, t.points[0]) for n, t in read_gpx(path)],
                             [("Walk (1)", Point(1, 2)), ("Walk (2)", Point(3, 4)), ("mixed", Point(5, 6))])
