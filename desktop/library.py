"""Local Windows workspace and preferences."""
from dataclasses import dataclass, field
import json
import os
from pathlib import Path
from tempfile import NamedTemporaryFile

from core.route import MAX_POINTS, Point, Track
from desktop.geography import Place

DEFAULTS = {"theme": "System", "layer": "Street", "distance": "Kilometers", "speed": 18.0}


@dataclass
class Library:
    preferences: dict = field(default_factory=lambda: DEFAULTS.copy())
    saved: list[Place] = field(default_factory=list)
    recent: list[Place] = field(default_factory=list)
    routes: list = field(default_factory=list)

    @classmethod
    def load(cls, path):
        if not path.exists():
            return cls()
        with path.open("rb") as stream:
            raw = stream.read(32_000_001)
        if len(raw) > 32_000_000:
            raise ValueError("The local library exceeded its size limit.")
        document = json.loads(raw)
        if document["version"] != 1:
            raise ValueError("Unsupported local library format.")
        library = cls()
        prefs = document["preferences"]
        for key, choices in (("theme", {"System", "Light", "Dark"}), ("layer", {"Street", "Satellite"}),
                             ("distance", {"Kilometers", "Miles"})):
            if prefs.get(key) in choices:
                library.preferences[key] = prefs[key]
        if 0.5 <= float(prefs.get("speed", 18)) <= 300:
            library.preferences["speed"] = float(prefs.get("speed", 18))
        library.saved = [Place(str(n)[:160], Point(x, y), str(d)[:240]) for n, x, y, d in document["saved"][:500]]
        library.recent = [Place(str(n)[:160], Point(x, y), str(d)[:240]) for n, x, y, d in document["recent"][:15]]
        library.routes = [(str(name)[:160], Track(Point(*point) for point in points))
                          for name, points in document["routes"][:500] if 0 < len(points) <= MAX_POINTS]
        return library

    def save(self, path):
        def places(values):
            return [[place.name, place.point.lat, place.point.lon, place.detail] for place in values]

        document = {"version": 1, "preferences": self.preferences, "saved": places(self.saved[:500]),
                    "recent": places(self.recent[:15]),
                    "routes": [[name, [[p.lat, p.lon] for p in track.points]] for name, track in self.routes[:500]]}
        data = json.dumps(document, ensure_ascii=False, separators=(",", ":"), allow_nan=False).encode("utf-8")
        if len(data) > 32_000_000:
            raise ValueError("The Windows route library has reached its storage limit.")
        path = Path(path)
        path.parent.mkdir(parents=True, exist_ok=True)
        with NamedTemporaryFile(dir=path.parent, prefix="library-", suffix=".tmp", delete=False) as stream:
            draft = Path(stream.name)
            stream.write(data)
        try:
            os.replace(draft, path)
        finally:
            draft.unlink(missing_ok=True)
