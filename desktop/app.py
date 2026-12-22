"""RoutePilot's map-first Windows companion."""
from datetime import datetime
from pathlib import Path
from queue import Empty
import json
import os
import sys
from time import monotonic

ROOT = Path(getattr(sys, "_MEIPASS", Path(__file__).resolve().parents[1]))
if not getattr(sys, "frozen", False):
    sys.path.insert(0, str(ROOT))

from PySide6.QtCore import QSettings, Qt, QTimer, QUrl
from PySide6.QtGui import QDesktopServices, QIcon, QKeySequence, QShortcut
from PySide6.QtWidgets import (QApplication, QButtonGroup, QComboBox,
                               QDoubleSpinBox, QFileDialog, QGridLayout, QHBoxLayout, QLabel, QLineEdit,
                               QListWidget, QListWidgetItem, QMainWindow, QMessageBox, QProgressBar,
                               QScrollArea, QStackedWidget, QVBoxLayout, QWidget)

from core.route import Point, Track, read_gpx, write_gpx
from desktop.companion_link import LOCAL, RECOVERY, Worker
from desktop.geography import INITIAL_CENTER, INITIAL_ZOOM, Place, coordinates
from desktop.interface import button, divider, label, nav_icon, panel, theme
from desktop.library import Library
from desktop.map_view import MapView, PlaceSearch

VERSION = "0.3.0"


class RoutePilot(QMainWindow):
    def __init__(self, network=True):
        super().__init__()
        self.setWindowTitle("RoutePilot")
        self.setWindowIcon(QIcon(str(ROOT / "assets/RoutePilot.ico")))
        self.resize(1370, 850)
        self.setMinimumSize(975, 640)
        self.library_path = LOCAL / "windows-library.json"
        self.persistence_error = ""
        try:
            self.library = Library.load(self.library_path)
        except (OSError, TypeError, ValueError, KeyError) as error:
            self.library = Library()
            self.persistence_error = f"Local library could not be read ({type(error).__name__}). Import a backup in Settings."
        self.settings = QSettings("RoutePilot", "Windows")
        self.restore_needed = self.settings.value("restoreNeeded", False, type=bool)
        self.worker = Worker()
        self.devices = []
        self.diagnostics = []
        self.in_flight = None
        self.target = None
        self.session = None
        self.pending_point = None
        self.restore_queued = False
        self.closing = False
        self.allow_close = False
        self.route_draft = []
        self.search_rows = []
        self.network_on = network
        self.search_service = PlaceSearch(self)
        self.search_service.results.connect(self.show_results)
        self.search_service.error.connect(self.search_failed)
        self.build_ui()
        self.apply_theme()
        self.set_layer(self.library.preferences["layer"] == "Satellite", persist=False)
        self.refresh_library()
        self.update_controls()
        self.status(self.persistence_error or ("Restore the iPhone location before starting another USB test."
                                               if self.restore_needed else "Click a place on the map or enter an address."))
        self.timer = QTimer(self)
        self.timer.setInterval(90)
        self.timer.timeout.connect(self.tick)
        self.timer.start()
        if network:
            QTimer.singleShot(350, lambda: self.send("list"))

    def build_ui(self):
        shell = QWidget()
        shell.setObjectName("workspace")
        shell_row = QHBoxLayout(shell)
        shell_row.setContentsMargins(0, 0, 0, 0)
        shell_row.setSpacing(0)
        self.setCentralWidget(shell)

        rail, side = panel("rail", (17, 23, 17, 21), 10)
        rail.setFixedWidth(173)
        side.addWidget(label("RoutePilot", "brand"))
        side.addWidget(label("Location testing", "railTag"))
        side.addSpacing(19)
        self.nav = QButtonGroup(self)
        for index, name in enumerate(("Map", "Routes", "Connection", "Settings")):
            control = button(name, lambda _=False, index=index: self.navigate(index), "nav")
            control.setCheckable(True)
            control.setIcon(nav_icon(name))
            self.nav.addButton(control, index)
            side.addWidget(control)
        self.nav.button(0).setChecked(True)
        side.addStretch()
        side.addWidget(label("iPhone connection", "railTitle"))
        self.rail_connection = label("Checking USB…", "railDetail", True)
        side.addWidget(self.rail_connection)
        side.addWidget(button("Connection details", lambda: self.navigate(2), "nav"))
        shell_row.addWidget(rail)

        content = QWidget()
        content_column = QVBoxLayout(content)
        content_column.setContentsMargins(19, 15, 19, 15)
        content_column.setSpacing(11)
        shell_row.addWidget(content, 1)
        header = QHBoxLayout()
        header.addWidget(label("Map workspace", "heading"))
        header.addStretch()
        self.connection_badge = label("USB CHECK", "badge")
        header.addWidget(self.connection_badge)
        content_column.addLayout(header)

        toolbar, toolbar_column = panel("toolbar", (9, 8, 9, 8), 6)
        self.search_toolbar = toolbar
        self.search_toolbar.setFixedHeight(56)
        toolbar_row = QHBoxLayout()
        toolbar_row.setSpacing(7)
        self.search_box = QLineEdit()
        self.search_box.setPlaceholderText("Search an address, a place, or latitude, longitude")
        self.search_box.setAccessibleName("Search addresses or coordinates")
        self.search_box.setClearButtonEnabled(True)
        self.search_box.setMaxLength(240)
        self.search_box.returnPressed.connect(self.lookup)
        toolbar_row.addWidget(self.search_box, 1)
        self.search_button = button("Search", self.lookup, "primary")
        toolbar_row.addWidget(self.search_button)
        self.street = button("Street", lambda: self.set_layer(False), "segment")
        self.satellite = button("Satellite", lambda: self.set_layer(True), "segment")
        layers = QButtonGroup(self)
        for control in (self.street, self.satellite):
            control.setCheckable(True)
            layers.addButton(control)
            toolbar_row.addWidget(control)
        self.layers = layers
        toolbar_column.addLayout(toolbar_row)
        self.results = QListWidget()
        self.results.setAccessibleName("Place search results")
        self.results.setMaximumHeight(154)
        self.results.itemActivated.connect(self.use_result)
        self.results.itemClicked.connect(self.use_result)
        self.results.hide()
        toolbar_column.addWidget(self.results)
        content_column.addWidget(toolbar)
        QShortcut(QKeySequence("Ctrl+L"), self, activated=lambda: self.search_box.setFocus())

        center = QHBoxLayout()
        center.setSpacing(11)
        map_frame = QWidget()
        map_frame.setObjectName("mapFrame")
        overlay = QGridLayout(map_frame)
        overlay.setContentsMargins(0, 0, 0, 0)
        self.map = MapView(LOCAL / "map-tile-cache")
        self.map.tiles.enabled = self.network_on
        overlay.addWidget(self.map, 0, 0)
        self.map.chosen.connect(lambda point: self.choose(Place("Dropped pin", point)))
        self.map.credits.connect(self.display_credits)
        zoom_tools = QWidget()
        zoom_layout = QVBoxLayout(zoom_tools)
        zoom_layout.setContentsMargins(11, 11, 11, 11)
        zoom_layout.setSpacing(5)
        for text, description, action in (
            ("+", "Zoom in", lambda: self.map.zoom_by(1)),
            ("−", "Zoom out", lambda: self.map.zoom_by(-1)),
            ("⌖", "Center on destination", self.center_on_selection),
        ):
            control = button(text, action, "mapButton")
            control.setAccessibleName(description)
            control.setToolTip(description)
            zoom_layout.addWidget(control)
        overlay.addWidget(zoom_tools, 0, 0, Qt.AlignmentFlag.AlignTop | Qt.AlignmentFlag.AlignLeft)
        self.attribution = QLabel()
        self.attribution.setObjectName("credit")
        self.attribution.setOpenExternalLinks(True)
        overlay.addWidget(self.attribution, 0, 0, Qt.AlignmentFlag.AlignBottom | Qt.AlignmentFlag.AlignLeft)
        center.addWidget(map_frame, 1)

        self.inspector = QStackedWidget()
        self.inspector.setFixedWidth(313)
        for page in (self.map_page(), self.routes_page(), self.connection_page(), self.settings_page()):
            scroll = QScrollArea()
            scroll.setWidgetResizable(True)
            scroll.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
            scroll.setWidget(page)
            self.inspector.addWidget(scroll)
        center.addWidget(self.inspector)
        content_column.addLayout(center, 1)

        footer, footer_column = panel("footer", (12, 8, 12, 8))
        footer_row = QHBoxLayout()
        self.status_label = label("", "muted")
        self.status_label.setAccessibleName("Current status")
        footer_row.addWidget(self.status_label, 1)
        self.progress = QProgressBar()
        self.progress.setTextVisible(False)
        self.progress.setRange(0, 1000)
        self.progress.setFixedWidth(95)
        self.progress.hide()
        footer_row.addWidget(self.progress)
        self.pause_button = button("Pause", self.toggle_pause)
        self.pause_button.hide()
        footer_row.addWidget(self.pause_button)
        self.stop_button = button("Restore GPS", self.stop_session, "danger")
        footer_row.addWidget(self.stop_button)
        footer_column.addLayout(footer_row)
        content_column.addWidget(footer)

    def map_page(self):
        frame, body = panel()
        body.addWidget(label("Destination", "section"))
        self.place_name = label("Choose a location", "heading", True)
        body.addWidget(self.place_name)
        self.place_detail = label("Search by address or click the map to place a pin.", "muted", True)
        body.addWidget(self.place_detail)
        points = QHBoxLayout()
        self.lat, self.lon = QLineEdit(), QLineEdit()
        self.lat.setPlaceholderText("Latitude")
        self.lon.setPlaceholderText("Longitude")
        self.lat.setAccessibleName("Latitude")
        self.lon.setAccessibleName("Longitude")
        points.addWidget(self.lat)
        points.addWidget(self.lon)
        body.addLayout(points)
        self.lon.returnPressed.connect(self.use_coordinates)
        actions = QHBoxLayout()
        actions.addWidget(button("Set coordinates", self.use_coordinates))
        self.save_button = button("Save", self.save_place)
        actions.addWidget(self.save_button)
        body.addLayout(actions)
        body.addWidget(divider())
        body.addWidget(label("Run a test", "section"))
        self.mode = QComboBox()
        self.mode.setAccessibleName("Test target")
        self.mode.addItems(["Isolated preview", "iPhone · USB"])
        self.mode.currentIndexChanged.connect(self.update_controls)
        body.addWidget(self.mode)
        self.mode_detail = label("", "muted", True)
        body.addWidget(self.mode_detail)
        self.start_button = button("Start preview", self.start_point, "primary")
        body.addWidget(self.start_button)
        body.addWidget(divider())
        self.places_switch = QComboBox()
        self.places_switch.addItems(["Saved locations", "Recent locations"])
        self.places_switch.currentIndexChanged.connect(self.refresh_places)
        body.addWidget(self.places_switch)
        self.locations = QListWidget()
        self.locations.setMinimumHeight(100)
        self.locations.itemClicked.connect(self.activate_place)
        self.locations.itemActivated.connect(self.activate_place)
        body.addWidget(self.locations, 1)
        body.addWidget(button("Remove saved location", self.remove_place))
        return frame

    def routes_page(self):
        frame, body = panel()
        body.addWidget(label("Routes", "heading"))
        body.addWidget(label("Preview a GPX track or build a route from map pins.", "muted", True))
        controls = QHBoxLayout()
        controls.addWidget(button("Import GPX", self.import_gpx, "primary"))
        controls.addWidget(button("Export", self.export_route))
        body.addLayout(controls)
        self.routes = QListWidget()
        self.routes.setMinimumHeight(100)
        self.routes.currentRowChanged.connect(self.preview_route)
        body.addWidget(self.routes, 1)
        self.route_summary = label("Select a route to preview it.", "muted", True)
        body.addWidget(self.route_summary)
        play = QHBoxLayout()
        self.play_button = button("Play route", self.start_route, "primary")
        play.addWidget(self.play_button)
        play.addWidget(button("Restart", self.restart_route))
        body.addLayout(play)
        edit = QHBoxLayout()
        edit.addWidget(button("Rename", self.rename_route))
        edit.addWidget(button("Duplicate", self.duplicate_route))
        edit.addWidget(button("Delete", self.remove_route, "danger"))
        body.addLayout(edit)
        body.addWidget(divider())
        body.addWidget(label("Build from pins", "section"))
        self.draft_name = QLineEdit()
        self.draft_name.setPlaceholderText("Route name")
        body.addWidget(self.draft_name)
        self.draft = QListWidget()
        self.draft.setMinimumHeight(90)
        body.addWidget(self.draft)
        draft_actions = QHBoxLayout()
        draft_actions.addWidget(button("Add map pin", self.add_waypoint))
        draft_actions.addWidget(button("↑", lambda: self.move_waypoint(-1)))
        draft_actions.addWidget(button("↓", lambda: self.move_waypoint(1)))
        draft_actions.addWidget(button("Remove", self.remove_waypoint))
        body.addLayout(draft_actions)
        body.addWidget(button("Save new route", self.save_draft))
        return frame

    def connection_page(self):
        frame, body = panel()
        body.addWidget(label("iPhone connection", "heading", True))
        self.phone_details = label("Connect an unlocked iPhone by USB.", "muted", True)
        body.addWidget(self.phone_details)
        self.phone_list = QComboBox()
        self.phone_list.setAccessibleName("Connected iPhone")
        self.phone_list.currentIndexChanged.connect(self.select_phone)
        body.addWidget(self.phone_list)
        row = QHBoxLayout()
        row.addWidget(button("Detect USB", lambda: self.send("list"), "primary"))
        row.addWidget(button("Pair / Trust", lambda: self.send("pair")))
        body.addLayout(row)
        body.addWidget(button("Mount developer image", lambda: self.send("mount")))
        body.addWidget(button("Probe developer service", lambda: self.send("probe")))
        body.addWidget(button("Restore normal GPS", self.restore_gps, "danger"))
        body.addWidget(divider())
        body.addWidget(label("Phone setup", "section"))
        body.addWidget(button("Open pairing utility", self.open_pairing))
        body.addWidget(button("SideStore installation guide", lambda: QDesktopServices.openUrl(
            QUrl("https://docs.sidestore.io/docs/installation/install.html"))))
        body.addWidget(button("Export diagnostic log", self.export_log))
        body.addStretch()
        return frame

    def settings_page(self):
        frame, body = panel()
        body.addWidget(label("Settings", "heading"))
        self.appearance = self.preferences_combo(body, "Appearance", "theme", ["System", "Light", "Dark"])
        self.distance_units = self.preferences_combo(body, "Distance units", "distance", ["Kilometers", "Miles"])
        body.addWidget(label("Route speed", "section"))
        speed = QDoubleSpinBox()
        speed.setRange(0.5, 300)
        speed.setDecimals(1)
        speed.setSuffix(" km/h")
        speed.setValue(self.library.preferences["speed"])
        speed.editingFinished.connect(lambda: self.set_preference("speed", speed.value()))
        self.speed = speed
        body.addWidget(speed)
        body.addWidget(divider())
        body.addWidget(label("Local data", "section"))
        body.addWidget(button("Export library backup", self.export_library))
        body.addWidget(button("Import library backup", self.import_library))
        body.addWidget(button("Clear recent locations", self.clear_recent))
        body.addWidget(button("Reset map view", lambda: self.map.focus_on(INITIAL_CENTER, INITIAL_ZOOM)))
        body.addStretch()
        body.addWidget(label(f"RoutePilot {VERSION} · GPL-3.0", "muted"))
        body.addWidget(label("Street tiles and online search use OpenStreetMap data. Satellite imagery uses USGS and NASA sources.", "muted", True))
        return frame

    def preferences_combo(self, layout, title, key, values):
        layout.addWidget(label(title, "section"))
        item = QComboBox()
        item.addItems(values)
        item.setCurrentText(self.library.preferences[key])
        item.currentTextChanged.connect(lambda value: self.set_preference(key, value))
        layout.addWidget(item)
        return item

    def navigate(self, page):
        self.inspector.setCurrentIndex(page)
        self.nav.button(page).setChecked(True)

    def apply_theme(self):
        requested = self.library.preferences["theme"]
        scheme = QApplication.styleHints().colorScheme()
        dark = requested == "Dark" or requested == "System" and scheme == Qt.ColorScheme.Dark
        self.setStyleSheet(theme(dark))
        self.map.dark = dark
        self.map.update()

    def set_layer(self, satellite, persist=True):
        self.street.setChecked(not satellite)
        self.satellite.setChecked(satellite)
        self.map.set_layer(satellite)
        if persist:
            self.set_preference("layer", "Satellite" if satellite else "Street")

    def set_preference(self, key, value):
        self.library.preferences[key] = value
        self.persist()
        if key == "theme":
            self.apply_theme()
        if key in {"distance", "speed"}:
            self.route_info()

    def display_credits(self, text):
        self.attribution.setText(text.replace("<a href=", '<a style="color:#08756d" href='))

    def status(self, text):
        self.status_label.setText(text)
        self.status_label.setToolTip(text)

    def persist(self):
        if self.persistence_error:
            self.status(self.persistence_error)
            return False
        try:
            self.library.save(self.library_path)
        except (OSError, ValueError) as error:
            self.status(f"Could not save local data. {error}")
            return False
        return True

    def lookup(self):
        text = self.search_box.text().strip()
        if not text:
            return
        if "," in text:
            try:
                point = coordinates(text)
                self.hide_results()
                self.choose(Place("Entered coordinates", point), focus=True)
                return
            except ValueError:
                pass
        self.search_button.setEnabled(False)
        self.status("Searching OpenStreetMap places…")
        self.search_service.search(text)

    def show_results(self, places):
        self.search_button.setEnabled(True)
        self.results.clear()
        self.search_rows = places
        for place in places:
            self.results.addItem(place.name + ("  ·  " + place.detail if place.detail else ""))
        self.results.setVisible(bool(places))
        self.search_toolbar.setFixedHeight(56 + min(150, len(places) * 36 + 10) if places else 56)
        if places:
            self.results.setCurrentRow(0)
            self.results.setFocus()
        self.status("Choose a result · © OpenStreetMap contributors" if places else "No matching places. Try another address or enter coordinates.")

    def search_failed(self, message):
        self.search_button.setEnabled(True)
        self.hide_results()
        self.status(message)

    def hide_results(self):
        self.results.hide()
        self.search_toolbar.setFixedHeight(56)

    def use_result(self, item):
        index = self.results.row(item)
        if 0 <= index < len(self.search_rows):
            self.choose(self.search_rows[index], focus=True)
            self.hide_results()

    def use_coordinates(self):
        try:
            point = Point(float(self.lat.text()), float(self.lon.text()))
            self.choose(Place("Entered coordinates", point), focus=True)
        except ValueError as error:
            self.status(str(error))

    def choose(self, place, focus=False):
        self.target = place
        self.map.destination = place.point
        self.place_name.setText(place.name)
        self.place_detail.setText(place.detail or "Destination pin")
        self.lat.setText(f"{place.point.lat:.6f}")
        self.lon.setText(f"{place.point.lon:.6f}")
        if focus:
            self.navigate(0)
            self.map.focus_on(place.point, max(14, self.map.zoom))
        if self.session and self.session["track"] is None:
            self.pending_point = place
            self.move_active_point()
        self.update_controls()
        self.map.update()

    def center_on_selection(self):
        self.map.focus_on(self.target.point if self.target else INITIAL_CENTER, None if self.target else INITIAL_ZOOM)

    def refresh_library(self):
        self.refresh_places()
        self.refresh_routes()

    def refresh_places(self):
        rows = self.library.saved if self.places_switch.currentIndex() == 0 else self.library.recent
        self.locations.clear()
        for place in rows:
            item = QListWidgetItem(place.name)
            item.setToolTip(f"{place.point.lat:.6f}, {place.point.lon:.6f}")
            self.locations.addItem(item)
        if not rows:
            empty = QListWidgetItem("No locations yet")
            empty.setFlags(Qt.ItemFlag.NoItemFlags)
            self.locations.addItem(empty)

    def activate_place(self, item):
        rows = self.library.saved if self.places_switch.currentIndex() == 0 else self.library.recent
        if 0 <= self.locations.row(item) < len(rows):
            self.choose(rows[self.locations.row(item)], focus=True)

    def save_place(self):
        if self.target is None:
            return
        if not any(place.point == self.target.point for place in self.library.saved):
            self.library.saved.insert(0, self.target)
        if self.persist():
            self.places_switch.setCurrentIndex(0)
            self.refresh_places()
            self.status("Location saved.")

    def remove_place(self):
        row = self.locations.currentRow()
        if self.places_switch.currentIndex() == 0 and 0 <= row < len(self.library.saved):
            self.library.saved.pop(row)
            self.persist()
            self.refresh_places()

    def refresh_routes(self, index=-1):
        self.routes.blockSignals(True)
        self.routes.clear()
        for name, _ in self.library.routes:
            self.routes.addItem(name)
        self.routes.setCurrentRow(index)
        self.routes.blockSignals(False)
        self.preview_route(index)

    def selected_route(self):
        index = self.routes.currentRow()
        return self.library.routes[index] if 0 <= index < len(self.library.routes) else None

    def preview_route(self, _):
        route = self.selected_route()
        if not self.session:
            self.map.path = route[1].points if route else []
            if route:
                first = route[1].points[0]
                length = route[1].meters
                zoom = 16 if length < 1600 else 13 if length < 9000 else 9
                self.map.focus_on(first, zoom)
            else:
                self.map.update()
        self.route_info()
        self.update_controls()

    def route_info(self):
        route = self.selected_route()
        if not route:
            self.route_summary.setText("Select a route to preview it.")
            return
        track = route[1]
        miles = self.library.preferences["distance"] == "Miles"
        distance = f"{track.meters / (1609.344 if miles else 1000):.2f} {'mi' if miles else 'km'}"
        seconds = int(track.meters / (self.library.preferences["speed"] / 3.6))
        self.route_summary.setText(f"{distance}   ·   {len(track.points):,} points   ·   {seconds // 60}m {seconds % 60:02d}s")

    def import_gpx(self):
        path, _ = QFileDialog.getOpenFileName(self, "Import GPX", "", "GPX routes (*.gpx)")
        if path:
            try:
                index = len(self.library.routes)
                self.library.routes.extend(read_gpx(path))
                self.persist()
                self.refresh_routes(index)
            except (ValueError, OSError) as error:
                self.status(str(error))

    def export_route(self):
        route = self.selected_route()
        if route is None and self.target:
            route = (self.target.name, Track([self.target.point]))
        if route is None:
            self.status("Select a route or choose a destination first.")
            return
        path, _ = QFileDialog.getSaveFileName(self, "Export GPX", "RoutePilot.gpx", "GPX routes (*.gpx)")
        if path:
            try:
                write_gpx(path, *route)
                self.status("GPX exported.")
            except OSError as error:
                self.status(str(error))

    def rename_route(self):
        route = self.selected_route()
        if route is None:
            return
        from PySide6.QtWidgets import QInputDialog
        name, ok = QInputDialog.getText(self, "Rename route", "Route name", text=route[0])
        if ok and name.strip():
            index = self.routes.currentRow()
            self.library.routes[index] = (name.strip()[:160], route[1])
            self.persist()
            self.refresh_routes(index)

    def duplicate_route(self):
        route = self.selected_route()
        if route:
            self.library.routes.append(((route[0] + " copy")[:160], route[1]))
            self.persist()
            self.refresh_routes(len(self.library.routes) - 1)

    def remove_route(self):
        route = self.selected_route()
        if route and QMessageBox.question(self, "Delete route", f"Delete “{route[0]}” from this PC?") == QMessageBox.StandardButton.Yes:
            self.library.routes.pop(self.routes.currentRow())
            self.persist()
            self.refresh_routes()

    def refresh_draft(self, row=-1):
        self.draft.clear()
        for place in self.route_draft:
            self.draft.addItem(place.name + f" · {place.point.lat:.4f}, {place.point.lon:.4f}")
        self.draft.setCurrentRow(row)
        if not self.session:
            self.map.path = [place.point for place in self.route_draft]
            self.map.update()

    def add_waypoint(self):
        if self.target:
            self.route_draft.append(self.target)
            self.refresh_draft(len(self.route_draft) - 1)
        else:
            self.status("Choose a map destination before adding a waypoint.")

    def move_waypoint(self, delta):
        index = self.draft.currentRow()
        if 0 <= index < len(self.route_draft) and 0 <= index + delta < len(self.route_draft):
            self.route_draft.insert(index + delta, self.route_draft.pop(index))
            self.refresh_draft(index + delta)

    def remove_waypoint(self):
        index = self.draft.currentRow()
        if 0 <= index < len(self.route_draft):
            self.route_draft.pop(index)
            self.refresh_draft(min(index, self.draft.count() - 2))

    def save_draft(self):
        if len(self.route_draft) < 2:
            self.status("Add at least two waypoints.")
            return
        name = self.draft_name.text().strip()[:160] or "Untitled route"
        self.library.routes.append((name, Track(place.point for place in self.route_draft)))
        if self.persist():
            self.route_draft.clear()
            self.refresh_draft()
            self.draft_name.clear()
            self.refresh_routes(len(self.library.routes) - 1)

    def export_library(self):
        path, _ = QFileDialog.getSaveFileName(self, "Export library", "RoutePilot-Windows-backup.json", "JSON (*.json)")
        if path:
            try:
                self.library.save(Path(path))
                self.status("Local library exported.")
            except (ValueError, OSError) as error:
                self.status(str(error))

    def import_library(self):
        path, _ = QFileDialog.getOpenFileName(self, "Import library", "", "JSON (*.json)")
        if not path:
            return
        try:
            replacement = Library.load(Path(path))
        except (OSError, KeyError, TypeError, ValueError):
            self.status("This file is not a RoutePilot Windows library.")
            return
        if QMessageBox.question(self, "Replace library", "Replace this PC’s saved locations, routes, and settings?") != QMessageBox.StandardButton.Yes:
            return
        self.library = replacement
        self.persistence_error = ""
        self.persist()
        self.appearance.setCurrentText(replacement.preferences["theme"])
        self.distance_units.setCurrentText(replacement.preferences["distance"])
        self.speed.setValue(replacement.preferences["speed"])
        self.set_layer(replacement.preferences["layer"] == "Satellite", persist=False)
        self.apply_theme()
        self.refresh_library()

    def clear_recent(self):
        if QMessageBox.question(self, "Clear history", "Clear recent locations on this PC?") == QMessageBox.StandardButton.Yes:
            self.library.recent.clear()
            self.persist()
            self.refresh_places()


    def selected_serial(self):
        index = self.phone_list.currentIndex()
        return self.devices[index] if 0 <= index < len(self.devices) else None

    def select_phone(self, *_):
        if not self.session and self.selected_serial() and not self.in_flight:
            self.send("info")
        self.update_controls()

    def mark_restore(self, required):
        self.restore_needed = required
        self.settings.setValue("restoreNeeded", required)
        self.settings.sync()

    def send(self, operation, **fields):
        if self.in_flight or self.allow_close:
            return False
        if self.session and self.session["phone"] and operation in {"pair", "probe", "mount", "list"}:
            self.status("Restore the iPhone’s location before starting a new connection operation.")
            return False
        serial = self.selected_serial()
        if operation not in {"list", "quit"} and not serial:
            self.status("Select a connected iPhone in Connection.")
            self.navigate(2)
            return False
        if serial:
            fields["serial"] = serial
        self.in_flight = operation
        self.worker.requests.put({"op": operation, **fields})
        response = {"list": "Detecting iPhone over USB…", "pair": "Unlock your iPhone and tap Trust if prompted.",
                    "mount": "Preparing the Apple developer image…", "probe": "Connecting to Apple’s developer service…",
                    "restore": "Sending the GPS restore command…", "info": "Reading iPhone information…"}
        if operation in response:
            self.status(response[operation])
        self.update_controls()
        return True

    def tick(self):
        try:
            while True:
                operation, response = self.worker.responses.get_nowait()
                self.in_flight = None
                if operation == "quit":
                    self.allow_close = True
                    self.close()
                    return
                self.handle_reply(operation, response)
        except Empty:
            pass
        if self.restore_queued and not self.in_flight:
            self.restore_queued = False
            if not self.send("restore") and self.closing:
                self.finish_close()
        if self.closing and not self.in_flight and not self.restore_queued:
            self.finish_close()
            return
        self.move_active_point()
        self.update_playback()

    def handle_reply(self, operation, response):
        if not response.get("ok"):
            code = response.get("error", "UnknownError")
            self.record(f"{operation} failed ({code})")
            if operation == "list":
                self.rail_connection.setText("USB service unavailable")
                self.connection_badge.setText("USB unavailable")
            if operation in {"restore", "set"}:
                self.session = None
                self.pending_point = None
                self.map.test = None
                self.map.update()
                self.mark_restore(True)
            self.status(RECOVERY.get(code, f"{operation.capitalize()} failed ({code}). Check iPhone Trust and Developer Mode."))
            self.update_controls()
            return
        data = response.get("result")
        if operation != "set":
            self.record(f"{operation} completed")
        if operation == "list":
            old = self.selected_serial()
            self.devices = data
            self.phone_list.blockSignals(True)
            self.phone_list.clear()
            for index in range(len(data)):
                self.phone_list.addItem(f"USB iPhone {index + 1}")
            if old in data:
                self.phone_list.setCurrentIndex(data.index(old))
            self.phone_list.blockSignals(False)
            if data:
                self.connection_badge.setText(f"{len(data)} iPhone connected" if len(data) == 1 else f"{len(data)} iPhones connected")
                self.rail_connection.setText("iPhone detected by USB")
                if not self.closing and not self.restore_queued:
                    self.send("info")
            else:
                self.connection_badge.setText("iPhone disconnected")
                self.rail_connection.setText("Connect an unlocked iPhone")
                self.phone_details.setText("Apple USB service is reachable. Reconnect and unlock your iPhone.")
                self.status("No iPhone detected. Check Apple Devices and tap Trust on the phone if prompted.")
        elif operation in {"info", "pair", "mount"}:
            modes = {True: "Enabled", False: "Off", None: "Unknown"}
            ddi = {True: "Mounted", False: "Missing", None: "Unknown"}
            trust = "Trusted" if data["paired"] else "Trust needed"
            self.phone_details.setText(f"{data['model'] or 'iPhone'} · iOS {data['version']}\n{trust} · Developer Mode {modes[data['mode']]}\nDeveloper image {ddi[data['ddi']]}")
            self.rail_connection.setText(f"iOS {data['version']} · {trust}")
            self.status("Developer image preparation completed." if operation == "mount" else f"iPhone inspected · {trust.lower()}.")
        elif operation == "probe":
            self.status("Apple’s developer location channel is reachable.")
            self.rail_connection.setText("Developer service reached")
        elif operation == "set":
            if self.session and self.session["phone"]:
                session = self.session
                if session["started"] is None:
                    session["started"] = monotonic()
                self.display_test(session["sent"])
                if session["ending"]:
                    self.finish_route_after_delay(session)
        elif operation == "restore":
            self.mark_restore(False)
            self.map.test = None
            self.map.update()
            self.status("GPS restore command sent. Confirm a fresh fix on the iPhone.")
            if not self.closing and hasattr(self, "restart_pending") and self.restart_pending:
                route = self.restart_pending
                self.restart_pending = None
                self.launch(route[0], route[1])
        self.update_controls()

    def update_controls(self, *_):
        if not hasattr(self, "stop_button"):
            return
        phone = self.mode.currentIndex() == 1
        usb_ready = self.selected_serial() is not None and not self.in_flight and not self.restore_needed
        idle = not self.session and not self.closing and not self.restore_queued
        enabled = idle and (not phone or usb_ready)
        self.mode.setEnabled(idle)
        self.phone_list.setEnabled(not self.session and not self.in_flight)
        self.save_button.setEnabled(self.target is not None)
        self.start_button.setEnabled((enabled or bool(self.session)) and self.target is not None)
        if self.session:
            self.start_button.setText("Switch to pin" if self.session["track"] else "Move test pin")
        else:
            self.start_button.setText("Apply to iPhone" if phone else "Start preview")
        self.mode_detail.setText("Uses the paired Apple developer service. Restore GPS when finished." if phone
                                 else "Shows test positions on this map.")
        self.play_button.setText("Play on iPhone" if phone else "Preview route")
        self.play_button.setEnabled(enabled and self.selected_route() is not None)
        self.stop_button.setText("Stop preview" if self.session and not self.session["phone"] else "Restore GPS")
        self.stop_button.setEnabled(bool(self.session or self.restore_needed or self.selected_serial()) and not self.closing)
        route_active = self.session is not None and self.session["track"] is not None
        self.pause_button.setVisible(route_active)
        self.progress.setVisible(route_active)
        self.pause_button.setText("Resume" if route_active and self.session["paused"] else "Pause")

    def start_point(self):
        if not self.target:
            return
        if self.session:
            self.pending_point = self.target
            self.move_active_point()
        elif self.launch(self.target.name, None, self.target.point):
            self.remember_point(self.target)

    def move_active_point(self):
        session = self.session
        destination = self.pending_point
        if session is None or destination is None or self.in_flight or self.closing:
            return
        if session["phone"] and not self.send("set", lat=destination.point.lat, lon=destination.point.lon):
            return
        self.pending_point = None
        if session["track"] is not None:
            self.map.path = ()
        session.update(name=destination.name, track=None, sent=destination.point, paused=False, ending=False)
        if not session["phone"]:
            self.display_test(destination.point)
        self.remember_point(destination)
        self.update_controls()

    def remember_point(self, place):
        if self.library.recent and self.library.recent[0].point == place.point:
            return
        self.library.recent = [place] + [item for item in self.library.recent if item.point != place.point][:14]
        self.persist()
        self.refresh_places()

    def start_route(self):
        selected = self.selected_route()
        if selected:
            self.launch(*selected)

    def launch(self, name, track, point=None):
        phone = self.mode.currentIndex() == 1
        if self.session or self.closing or self.restore_queued:
            return False
        if phone and (not self.selected_serial() or self.in_flight or self.restore_needed):
            self.status("Connect your iPhone and finish any pending GPS restoration first.")
            return False
        start = track.points[0] if track else point
        speed = self.library.preferences["speed"] / 3.6
        self.progress.setValue(0)
        self.session = {"name": name, "track": track, "speed": speed, "phone": phone, "paused": False, "elapsed": 0,
                        "started": None if phone else monotonic(), "sent": start,
                        "last_send": monotonic(), "ending": False}
        if track:
            self.map.path = track.points
            self.map.focus_on(start)
        if phone:
            self.mark_restore(True)
            if not self.send("set", lat=start.lat, lon=start.lon):
                self.session = None
                self.mark_restore(False)
                self.update_controls()
                return False
            self.status(f"Opening iPhone test · {name}")
        else:
            self.display_test(start)
        self.update_controls()
        return True

    def display_test(self, point):
        if self.session is None:
            return
        self.map.test = point
        self.map.update()
        kind = "iPhone test" if self.session["phone"] else "Isolated preview"
        self.status(f"{kind} · {self.session['name']} · {point.lat:.5f}, {point.lon:.5f}")

    def update_playback(self):
        session = self.session
        if not session or not session["track"] or session["paused"] or session["started"] is None or session["ending"]:
            return
        now = monotonic()
        track = session["track"]
        elapsed = session["elapsed"] + now - session["started"]
        meters = elapsed * session["speed"]
        if session["phone"] and (self.in_flight or now - session["last_send"] < 0.95 and meters < track.meters):
            return
        point = track.sample(meters)
        final_position = meters >= track.meters
        self.progress.setValue(1000 if final_position else int(1000 * meters / track.meters))
        if session["phone"]:
            if not self.send("set", lat=point.lat, lon=point.lon):
                return
            session["sent"] = point
            session["last_send"] = now
        else:
            self.display_test(point)
        session["ending"] = final_position
        if final_position and not session["phone"]:
            self.finish_route_after_delay(session)

    def finish_route_after_delay(self, session):
        def finish():
            if self.session is session and session["ending"] and self.pending_point is None:
                self.stop_session()
        QTimer.singleShot(650, finish)

    def toggle_pause(self):
        session = self.session
        if not session or session["started"] is None or session["ending"]:
            return
        now = monotonic()
        if session["paused"]:
            session["started"] = now
        else:
            session["elapsed"] += now - session["started"]
        session["paused"] = not session["paused"]
        self.status("Route paused." if session["paused"] else "Route resumed.")
        self.update_controls()

    def restart_route(self):
        route = self.selected_route()
        if not route:
            return
        if self.session and self.session["phone"]:
            self.restart_pending = route
            self.stop_session()
        else:
            if self.session:
                self.stop_session()
            self.launch(*route)

    def stop_session(self):
        old = self.session
        self.session = None
        self.pending_point = None
        self.map.test = None
        self.map.update()
        if self.restore_needed or old is None and self.selected_serial():
            self.restore_gps()
        elif old:
            self.status("Preview ended.")
        self.update_controls()

    def restore_gps(self):
        if self.session and self.session["phone"]:
            self.session = None
            self.pending_point = None
            self.map.test = None
            self.map.update()
        if self.in_flight:
            self.restore_queued = True
            return
        self.send("restore")

    def record(self, description):
        self.diagnostics.append(datetime.now().isoformat(timespec="seconds") + " " + description)
        self.diagnostics = self.diagnostics[-200:]

    def export_log(self):
        path, _ = QFileDialog.getSaveFileName(self, "Export diagnostic log", "RoutePilot-diagnostics.txt", "Text (*.txt)")
        if path:
            try:
                Path(path).write_text("\n".join([f"RoutePilot {VERSION}", *self.diagnostics]) + "\n", encoding="utf-8")
                self.status("Diagnostic log exported.")
            except OSError as error:
                self.status(str(error))

    def open_pairing(self):
        exe = LOCAL / "idevice_pair.exe"
        if exe.is_file():
            try:
                os.startfile(exe)
            except OSError as error:
                self.status(str(error))
        else:
            self.status("Run Windows-Setup.cmd in the Windows bundle to install the pairing utility.")

    def finish_close(self):
        if self.restore_needed:
            QMessageBox.warning(self, "GPS restore pending", "Reconnect the iPhone and use Restore GPS. Restart the iPhone and verify a real fix if the connection cannot be restored.")
        self.send("quit")

    def closeEvent(self, event):
        if self.allow_close:
            event.accept()
            return
        event.ignore()
        if self.closing:
            return
        self.closing = True
        self.session = None
        self.pending_point = None
        if self.restore_needed:
            self.restore_gps()
        elif not self.in_flight:
            self.finish_close()


def main():
    if "--version" in sys.argv:
        value = f"RoutePilot {VERSION}"
        if len(sys.argv) == 3:
            Path(sys.argv[2]).write_text(value + "\n", encoding="ascii")
        else:
            print(value)
        return
    if "--runtime-smoke" in sys.argv and len(sys.argv) == 3:
        worker = Worker()
        worker.requests.put({"op": "ping"})
        _, response = worker.responses.get(timeout=20)
        worker.requests.put({"op": "quit"})
        worker.responses.get(timeout=18)
        Path(sys.argv[2]).write_text(json.dumps(response), encoding="ascii")
        return
    application = QApplication(sys.argv)
    application.setApplicationName("RoutePilot")
    application.setStyle("Fusion")
    smoke = "--smoke-test" in sys.argv and len(sys.argv) == 3
    window = RoutePilot(network=not smoke)
    window.show()
    if smoke:
        application.processEvents()
        assert window.map.width() > 0 and window.inspector.count() == 4
        Path(sys.argv[2]).write_text(window.windowTitle(), encoding="ascii")
        window.allow_close = True
        window.close()
        return
    sys.exit(application.exec())


if __name__ == "__main__":
    main()
