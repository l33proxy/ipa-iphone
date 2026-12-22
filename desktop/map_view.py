"""A native, viewport-driven slippy map with explicit provider attribution."""
from collections import OrderedDict
from math import hypot
from pathlib import Path
from time import monotonic

from PySide6.QtCore import QObject, QPointF, QRectF, Qt, QTimer, QUrl, QUrlQuery, Signal
from PySide6.QtGui import QColor, QPainter, QPainterPath, QPen, QPixmap
from PySide6.QtNetwork import QNetworkAccessManager, QNetworkDiskCache, QNetworkReply, QNetworkRequest
from PySide6.QtWidgets import QWidget

from desktop.geography import INITIAL_CENTER, INITIAL_ZOOM, STREET, photon_places, project, satellite_layer, unproject, visible_tiles, wrap_delta

USER_AGENT = b"RoutePilot/0.2.0 (personal iPhone GPS development companion)"


def request(url):
    value = QNetworkRequest(url if isinstance(url, QUrl) else QUrl(url))
    value.setRawHeader(b"User-Agent", USER_AGENT)
    value.setTransferTimeout(12_000)
    value.setAttribute(QNetworkRequest.Attribute.CacheLoadControlAttribute,
                       QNetworkRequest.CacheLoadControl.PreferCache)
    return value


class TileCache(QObject):
    changed = Signal()

    def __init__(self, cache_folder, parent):
        super().__init__(parent)
        self.network = QNetworkAccessManager(self)
        cache = QNetworkDiskCache(self.network)
        cache.setCacheDirectory(str(Path(cache_folder)))
        cache.setMaximumCacheSize(80 * 1024 * 1024)
        self.network.setCache(cache)
        self.enabled = True
        self.pixmaps = OrderedDict()
        self.active = set()
        self.failures = {}
        self.wanted = []
        self.scheduled = False

    def load(self, keys):
        if not self.enabled:
            return
        self.wanted = keys
        if not self.scheduled:
            self.scheduled = True
            QTimer.singleShot(0, self.pump)

    def pump(self):
        self.scheduled = False
        now = monotonic()
        self.failures = {key: until for key, until in self.failures.items() if until > now}
        for key in self.wanted:
            if len(self.active) >= 6:
                return
            if key in self.pixmaps or key in self.active or key in self.failures:
                continue
            layer, zoom, column, row = key
            self.active.add(key)
            reply = self.network.get(request(layer.url(zoom, column, row)))
            reply.finished.connect(lambda key=key, reply=reply: self.finished(key, reply))

    def finished(self, key, reply):
        self.active.discard(key)
        pixmap = QPixmap()
        if reply.error() == QNetworkReply.NetworkError.NoError:
            payload = reply.readAll()
            if len(payload) <= 2_000_000 and pixmap.loadFromData(payload):
                self.pixmaps[key] = pixmap
                while len(self.pixmaps) > 192:
                    self.pixmaps.popitem(last=False)
        if key not in self.pixmaps:
            self.failures[key] = monotonic() + 35
        reply.deleteLater()
        self.changed.emit()
        self.pump()

    def get(self, key):
        if key in self.pixmaps:
            self.pixmaps.move_to_end(key)
            return self.pixmaps[key]
        return None


class PlaceSearch(QObject):
    results = Signal(list)
    error = Signal(str)

    def __init__(self, parent):
        super().__init__(parent)
        self.network = QNetworkAccessManager(self)
        self.cached = OrderedDict()
        self.active = None
        self.last_query = 0

    def search(self, query):
        key = query.casefold()
        if key in self.cached:
            self.results.emit(self.cached[key])
            return
        if self.active is not None:
            return
        if monotonic() - self.last_query < 1:
            self.error.emit("Wait a moment before searching again.")
            return
        self.last_query = monotonic()
        url = QUrl("https://photon.komoot.io/api/")
        args = QUrlQuery()
        args.addQueryItem("q", query)
        args.addQueryItem("limit", "7")
        url.setQuery(args)
        reply = self.network.get(request(url))
        self.active = reply
        reply.finished.connect(lambda: self.done(key, reply))

    def done(self, key, reply):
        self.active = None
        try:
            if reply.error() != QNetworkReply.NetworkError.NoError:
                raise ValueError("Place search is unavailable. Enter coordinates or place a pin on the map.")
            rows = photon_places(bytes(reply.readAll()))
            self.cached[key] = rows
            if len(self.cached) > 40:
                self.cached.popitem(last=False)
            self.results.emit(rows)
        except (ValueError, UnicodeError) as error:
            self.error.emit(str(error))
        finally:
            reply.deleteLater()


class MapView(QWidget):
    chosen = Signal(object)
    credits = Signal(str)
    camera_changed = Signal()

    def __init__(self, folder, parent=None):
        super().__init__(parent)
        self.setAccessibleName("Interactive map")
        self.setAccessibleDescription("Drag to pan, scroll to zoom, and click to select a destination.")
        self.setFocusPolicy(Qt.FocusPolicy.StrongFocus)
        self.setMouseTracking(True)
        self.setCursor(Qt.CursorShape.OpenHandCursor)
        self.setMinimumSize(360, 260)
        self.zoom = INITIAL_ZOOM
        self.center = INITIAL_CENTER
        self.satellite = False
        self.destination = None
        self.test = None
        self.path = []
        self.dark = False
        self.start_drag = None
        self.last_drag = None
        self.did_drag = False
        self.drag_pin = False
        self.last_layer = None
        self.tiles = TileCache(folder, self)
        self.tiles.changed.connect(self.update)

    def set_layer(self, satellite):
        self.satellite = satellite
        self.update()

    def focus_on(self, point, zoom=None):
        self.center = point
        if zoom is not None:
            self.zoom = zoom
        self.camera_changed.emit()
        self.update()

    def zoom_by(self, delta, anchor=None):
        change = max(2, min(19, self.zoom + delta))
        if change == self.zoom:
            return
        if anchor is None:
            anchor = QPointF(self.width() / 2, self.height() / 2)
        located = self.point_at(anchor)
        x, y = project(located, change)
        self.zoom = change
        self.center = unproject(x - anchor.x() + self.width() / 2, y - anchor.y() + self.height() / 2, change)
        self.camera_changed.emit()
        self.update()

    def point_at(self, position):
        x, y = project(self.center, self.zoom)
        return unproject(x + position.x() - self.width() / 2, y + position.y() - self.height() / 2, self.zoom)

    def screen_point(self, point):
        x, y = project(point, self.zoom)
        origin_x, origin_y = project(self.center, self.zoom)
        return QPointF(wrap_delta(x - origin_x, self.zoom) + self.width() / 2,
                       y - origin_y + self.height() / 2)

    def pan(self, dx, dy):
        x, y = project(self.center, self.zoom)
        self.center = unproject(x - dx, y - dy, self.zoom)
        self.camera_changed.emit()
        self.update()

    def wheelEvent(self, event):
        if event.angleDelta().y():
            self.zoom_by(1 if event.angleDelta().y() > 0 else -1, event.position())
        event.accept()

    def mousePressEvent(self, event):
        if event.button() != Qt.MouseButton.LeftButton:
            return
        self.start_drag = self.last_drag = event.position()
        self.did_drag = False
        pin = self.screen_point(self.destination) if self.destination is not None else None
        self.drag_pin = pin is not None and hypot(pin.x() - event.position().x(), pin.y() - event.position().y()) <= 19
        self.setCursor(Qt.CursorShape.ClosedHandCursor)

    def mouseMoveEvent(self, event):
        if self.last_drag is None:
            return
        delta = event.position() - self.last_drag
        total = event.position() - self.start_drag
        if not self.did_drag and abs(total.x()) + abs(total.y()) < 6:
            return
        self.did_drag = True
        self.last_drag = event.position()
        if self.drag_pin:
            self.destination = self.point_at(event.position())
            self.update()
        else:
            self.pan(delta.x(), delta.y())

    def mouseReleaseEvent(self, event):
        if self.last_drag is None:
            return
        if self.drag_pin and self.did_drag or not self.did_drag and not self.drag_pin:
            self.chosen.emit(self.point_at(event.position()))
        self.start_drag = self.last_drag = None
        self.setCursor(Qt.CursorShape.OpenHandCursor)

    def keyPressEvent(self, event):
        direction = {Qt.Key.Key_Left: (80, 0), Qt.Key.Key_Right: (-80, 0),
                     Qt.Key.Key_Up: (0, 80), Qt.Key.Key_Down: (0, -80)}
        if event.key() in direction:
            self.pan(*direction[event.key()])
        elif event.key() in (Qt.Key.Key_Plus, Qt.Key.Key_Equal):
            self.zoom_by(1)
        elif event.key() == Qt.Key.Key_Minus:
            self.zoom_by(-1)
        elif event.key() == Qt.Key.Key_Return:
            self.chosen.emit(self.center)
        else:
            super().keyPressEvent(event)

    def paintEvent(self, _):
        painter = QPainter(self)
        painter.setRenderHint(QPainter.RenderHint.Antialiasing)
        painter.fillRect(self.rect(), QColor("#26333e" if self.dark else "#dbe6e6"))
        layer = satellite_layer(self.center, self.zoom) if self.satellite else STREET
        if layer != self.last_layer:
            self.last_layer = layer
            self.credits.emit(layer.attribution)
        x, y = project(self.center, self.zoom)
        keys = []
        loaded = 0
        for key, (left, top, size) in visible_tiles(x, y, self.width(), self.height(), self.zoom, layer):
            tile = self.tiles.get(key)
            area = QRectF(left, top, size + 0.4, size + 0.4)
            if tile:
                painter.drawPixmap(area, tile, QRectF(tile.rect()))
                loaded += 1
            else:
                painter.setPen(QPen(QColor("#14ffffff") if self.dark else QColor("#aec2c2"), 0.5))
                painter.drawRect(area)
                keys.append((hypot(left + size / 2 - self.width() / 2, top + size / 2 - self.height() / 2), key))
        keys.sort(key=lambda entry: entry[0])
        self.tiles.load([key for _, key in keys])
        if not loaded:
            painter.setPen(QColor("#e6eff2" if self.dark else "#354b57"))
            note = "Map tiles unavailable" if keys and all(k in self.tiles.failures for _, k in keys) else "Loading map…"
            if note == "Map tiles unavailable":
                QTimer.singleShot(35_000, self.update)
            painter.drawText(self.rect(), Qt.AlignmentFlag.AlignCenter, note)
        self.draw_route(painter)
        if self.destination is not None:
            self.draw_pin(painter, self.screen_point(self.destination), "#007e7b", False)
        if self.test is not None:
            self.draw_pin(painter, self.screen_point(self.test), "#c7461b", True)

    def draw_route(self, painter):
        path = QPainterPath()
        previous = None
        for coordinate in self.path:
            point = self.screen_point(coordinate)
            if previous is None or abs(point.x() - previous.x()) > self.width() * 1.5:
                path.moveTo(point)
            else:
                path.lineTo(point)
            previous = point
        painter.setPen(QPen(QColor("#f3ffff"), 6, Qt.PenStyle.SolidLine, Qt.PenCapStyle.RoundCap))
        painter.drawPath(path)
        painter.setPen(QPen(QColor("#007e7b"), 3, Qt.PenStyle.SolidLine, Qt.PenCapStyle.RoundCap))
        painter.drawPath(path)

    @staticmethod
    def draw_pin(painter, position, color, test):
        painter.setPen(QPen(QColor("white"), 2.5))
        painter.setBrush(QColor(color))
        if test:
            painter.drawEllipse(position, 8, 8)
            painter.setPen(QPen(QColor(color), 1.5))
            painter.setBrush(Qt.BrushStyle.NoBrush)
            painter.drawEllipse(position, 13, 13)
            return
        x, y = position.x(), position.y()
        marker = QPainterPath(QPointF(x, y + 7))
        marker.cubicTo(x - 4, y + 2, x - 11, y - 6, x - 11, y - 13)
        marker.cubicTo(x - 11, y - 28, x + 11, y - 28, x + 11, y - 13)
        marker.cubicTo(x + 11, y - 6, x + 4, y + 2, x, y + 7)
        painter.drawPath(marker)
        painter.setPen(Qt.PenStyle.NoPen)
        painter.setBrush(QColor("white"))
        painter.drawEllipse(QPointF(x, y - 14), 3.2, 3.2)
