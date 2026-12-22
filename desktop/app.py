"""RoutePilot Windows companion."""
import json
import math
import os
from pathlib import Path
from queue import Empty, Queue
import subprocess
import sys
from threading import Thread
import tkinter as tk
from tkinter import filedialog, messagebox, ttk
from datetime import datetime
import webbrowser

ROOT = Path(getattr(sys, "_MEIPASS", Path(__file__).resolve().parents[1]))
if not getattr(sys, "frozen", False):
    sys.path.insert(0, str(ROOT))
from core.route import Point, Track, read_gpx, write_gpx

LOCAL = Path(os.environ.get("LOCALAPPDATA", Path.home())) / "RoutePilot"
SETUP_HELP = "Double-click Windows-Setup.cmd in the extracted Windows bundle. Then select Detect USB."
RECOVERY = {
    "ConnectionRefusedError": "Start Apple Mobile Device Service and connect an unlocked iPhone.",
    "ConnectionFailedToUsbmuxdError": "Install or start Apple Devices or iTunes, then reconnect the unlocked iPhone.",
    "NoDeviceConnectedError": "Reconnect the unlocked iPhone by USB.",
    "NotPairedError": "Select Pair / Trust and confirm the Trust prompt on your iPhone.",
    "PairingDialogResponsePendingError": "Unlock the iPhone and confirm Trust on the phone.",
    "UserDeniedPairingError": "Reconnect and accept the Trust prompt to establish pairing.",
    "InvalidServiceError": "Check Developer Mode, mount the developer image, and probe again.",
    "DeveloperModeIsNotEnabledError": "Enable Developer Mode on the iPhone and confirm after restart.",
    "TimeoutError": "The device did not respond. Reconnect USB and try Restore GPS.",
    "RuntimeMissing": SETUP_HELP,
    "WorkerExited": "Check the Windows setup script and Apple Mobile Device Service, then retry.",
    "RuntimeError": "Select a currently attached, trusted iPhone and retry.",
}
WINDOWS_FLAGS = getattr(subprocess, "CREATE_NO_WINDOW", 0)


class Worker:
    def __init__(self):
        self.requests, self.responses = Queue(), Queue()
        self.process = None
        Thread(target=self.run, daemon=True).start()

    def run(self):
        while True:
            request = self.requests.get()
            try:
                if request["op"] == "quit":
                    if self.process and self.process.poll() is None:
                        self.process.stdin.close()
                        try:
                            self.process.wait(timeout=12)
                        except subprocess.TimeoutExpired:
                            self.process.kill()
                    self.responses.put(("quit", {"ok": True}))
                    return
                if self.process is None or self.process.poll() is not None:
                    python = LOCAL / "runtime" / "Scripts" / "python.exe"
                    if not python.is_file():
                        self.responses.put((request["op"], {"ok": False, "error": "RuntimeMissing"}))
                        continue
                    self.process = subprocess.Popen(
                        [str(python), "-u", str(ROOT / "desktop" / "device_worker.py")],
                        stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                        text=True, encoding="utf-8", creationflags=WINDOWS_FLAGS
                    )
                self.process.stdin.write(json.dumps(request) + "\n")
                self.process.stdin.flush()
                response = json.loads(self.process.stdout.readline())
            except (OSError, ValueError):
                if self.process and self.process.poll() is None:
                    self.process.kill()
                response = {"ok": False, "error": "WorkerExited"}
            self.responses.put((request["op"], response))


class Companion:
    def __init__(self, root):
        self.root = root
        self.worker = Worker()
        self.devices = []
        self.routes = []
        self.log = []
        self.in_flight = None
        self.closing = False
        self.status = tk.StringVar(value="Connect an unlocked iPhone by USB.")
        self.details = tk.StringVar(value="No device inspected")
        self.latitude, self.longitude = tk.StringVar(), tk.StringVar()
        self.speed = tk.StringVar(value="5")
        self.action_buttons = []
        self.create_ui()
        root.protocol("WM_DELETE_WINDOW", self.close)
        root.after(100, self.poll)
        root.after(400, lambda: self.send("list"))
        root.after(1_500, self.observe)

    def create_ui(self):
        root = self.root
        root.title("RoutePilot")
        root.geometry("810x595")
        root.minsize(685, 555)
        main = ttk.Frame(root, padding=20)
        main.pack(fill="both", expand=True)
        ttk.Label(main, text="RoutePilot", font=("Segoe UI", 26, "bold")).pack(anchor="w")
        ttk.Label(main, text="USB location testing for iPhone", font=("Segoe UI", 11)).pack(anchor="w")
        tabs = ttk.Notebook(main)
        self.tabs = tabs
        tabs.pack(fill="both", expand=True, pady=12)
        device = ttk.Frame(tabs, padding=14)
        self.device_tab = device
        routes = ttk.Frame(tabs, padding=14)
        setup = ttk.Frame(tabs, padding=14)
        tabs.add(device, text=" Device ")
        tabs.add(routes, text=" Routes ")
        tabs.add(setup, text=" Setup ")
        self.device_box = ttk.Combobox(device, state="readonly", width=27)
        self.device_box.grid(row=0, column=0, sticky="w", pady=5)
        self.device_box.bind("<<ComboboxSelected>>", lambda _: self.send("info"))
        for column, (label, action) in enumerate([
            ("Detect USB", lambda: self.send("list")),
            ("Pair / Trust", lambda: self.send("pair")),
            ("Check device", lambda: self.send("info")),
        ], 1):
            self.button(device, label, action).grid(row=0, column=column, padx=4)
        ttk.Label(device, textvariable=self.details, wraplength=610).grid(row=1, columnspan=4, sticky="w", pady=10)
        self.button(device, "Mount developer image", lambda: self.send("mount")).grid(row=2, column=0, sticky="w")
        self.button(device, "Probe developer service", lambda: self.send("probe")).grid(row=2, column=1, columnspan=2)
        coords = ttk.LabelFrame(device, text="Test location", padding=12)
        coords.grid(row=3, columnspan=4, sticky="ew", pady=15)
        for column, (label, variable) in enumerate([("Latitude", self.latitude), ("Longitude", self.longitude)]):
            ttk.Label(coords, text=label).grid(row=0, column=column, sticky="w")
            ttk.Entry(coords, textvariable=variable, width=20).grid(row=1, column=column, padx=(0, 8))
        self.button(coords, "Send test location", self.set_location).grid(row=1, column=2, padx=(4, 8))
        self.button(coords, "Restore GPS", lambda: self.send("restore")).grid(row=1, column=3)
        ttk.Button(coords, text="Export coordinates as GPX", command=self.save_point).grid(
            row=2, column=0, columnspan=2, sticky="w", pady=(8, 0))
        self.route_box = tk.Listbox(routes, height=8, exportselection=False, font=("Segoe UI", 10))
        self.route_box.pack(fill="both", expand=True)
        bar = ttk.Frame(routes)
        bar.pack(fill="x", pady=8)
        for label, action in [("Import GPX", self.open_route), ("Export GPX", self.save_route),
                              ("Play over USB", self.play_route), ("Stop / Restore", lambda: self.send("restore"))]:
            self.button(bar, label, action).pack(side="left", padx=(0, 6))
        ttk.Label(bar, text="km/h").pack(side="right")
        ttk.Entry(bar, textvariable=self.speed, width=7).pack(side="right", padx=5)
        ttk.Button(routes, text="Use first point as test coordinates", command=self.use_first_point).pack(anchor="w")
        guide = ("1. Install Apple Devices or the desktop iTunes driver.\n"
                 "2. Double-click Windows-Setup.cmd once from the extracted package.\n"
                 "3. Unlock the iPhone, plug it in, and confirm Trust.\n"
                 "4. In Device, select Pair / Trust, mount the developer image, and probe.\n"
                 "5. For phone-only sessions, use idevice_pair to export a RemotePairing record,\n"
                 "    import it into RoutePilot on iOS, and connect your local VPN.\n"
                 "6. Sign the RoutePilot IPA with SideStore. See the installation guide.")
        ttk.Label(setup, text=guide, justify="left", wraplength=650).pack(anchor="w", pady=5)
        for label, url in [
            ("SideStore setup", "https://docs.sidestore.io/docs/installation/install.html"),
            ("idevice_pair v1.2.0", "https://github.com/jkcoxson/idevice_pair/releases/tag/v1.2.0"),
        ]:
            ttk.Button(setup, text=label, command=lambda link=url: webbrowser.open(link)).pack(anchor="w", pady=5)
        ttk.Button(setup, text="Open pairing utility", command=self.open_pairing_tool).pack(anchor="w", pady=5)
        ttk.Button(setup, text="Export diagnostic log", command=self.export_log).pack(anchor="w", pady=5)
        ttk.Label(main, textvariable=self.status, wraplength=715, justify="left").pack(anchor="w")

    def button(self, parent, label, action):
        button = ttk.Button(parent, text=label, command=action)
        self.action_buttons.append(button)
        return button

    def send(self, op, **values):
        if self.in_flight or self.closing:
            return
        index = self.device_box.current()
        if op not in {"list", "status", "ping"} and index < 0:
            self.status.set("Detect USB and select an iPhone first.")
            return
        if index >= 0:
            values["serial"] = self.devices[index]
        self.in_flight = op
        if op != "status":
            self.status.set("Waiting for " + op + "…")
            for button in self.action_buttons:
                button.state(["disabled"])
        self.worker.requests.put({"op": op, **values})

    def poll(self):
        try:
            while True:
                op, response = self.worker.responses.get_nowait()
                if op == "quit":
                    self.root.destroy()
                    return
                self.in_flight = None
                if self.closing:
                    continue
                for button in self.action_buttons:
                    button.state(["!disabled"])
                self.handle(op, response)
        except Empty:
            self.root.after(70, self.poll)

    def handle(self, op, response):
        if not response["ok"]:
            error = response["error"]
            self.note(op + " failed (" + error + ").")
            self.status.set(RECOVERY.get(error, f"{op.capitalize()} failed ({error}). Recheck Trust, USB and the image."))
            return
        data = response["result"]
        if op != "status":
            self.note(op + " succeeded.")
        if op == "list":
            self.devices = data
            self.device_box["values"] = [f"USB iPhone {i + 1}" for i in range(len(data))]
            self.details.set("No device inspected")
            if data:
                self.device_box.current(0)
                self.send("info")
            else:
                self.device_box.set("")
                self.status.set("No Apple mobile device detected over USB.")
        elif op in {"info", "pair", "mount"}:
            modes = {True: "enabled", False: "off", None: "not reported"}
            ddi = {True: "reported mounted", False: "none reported", None: "unknown"}
            self.details.set(f"{data['model']}  |  iOS {data['version']}  |  "
                             f"{'Trusted' if data['paired'] else 'Trust needed'}\n"
                             f"Developer Mode {modes[data['mode']]}  ·  Image {ddi[data['ddi']]}")
            self.status.set("Mount the developer image before probing the location service."
                            if op != "mount" else "Image preparation completed. Probe the developer service.")
        elif op == "restore":
            self.status.set("Restore command sent. Confirm a real fix in Maps.")
        elif op == "probe":
            self.status.set("Developer location channel opened.")
        elif op in {"set", "play"}:
            self.status.set("Device simulation active. Keep USB connected and use Restore GPS when finished.")
        if op == "status" and data and data.get("failure"):
            self.status.set("Session interrupted (" + data["failure"] + "). Reconnect and use Restore GPS.")
        if op == "status" and data and self.status.get().startswith("Device simulation active") and not data["connected"]:
            self.status.set("Session ended. Check the iPhone’s real location.")

    def note(self, message):
        self.log.append(datetime.now().isoformat(timespec="seconds") + " " + message)
        self.log = self.log[-250:]

    def open_pairing_tool(self):
        tool = LOCAL / "idevice_pair.exe"
        if not tool.is_file():
            self.status.set(SETUP_HELP)
            return
        try:
            subprocess.Popen([str(tool)])
        except OSError:
            self.status.set("The pairing utility could not start. Run Windows setup again.")

    def observe(self):
        if self.worker.process and self.worker.process.poll() is None:
            self.send("status")
        if not self.closing:
            self.root.after(1_500, self.observe)

    def set_location(self):
        try:
            point = Point(float(self.latitude.get()), float(self.longitude.get()))
            self.send("set", lat=point.lat, lon=point.lon)
        except ValueError as exc:
            messagebox.showerror("Coordinate error", str(exc))

    def save_point(self):
        try:
            point = Point(float(self.latitude.get()), float(self.longitude.get()))
        except ValueError as exc:
            messagebox.showerror("Coordinate error", str(exc))
            return
        self.export_track("Test location", Track([point]))

    def use_first_point(self):
        route = self.selected_route()
        if route is None:
            return
        point = route[1].points[0]
        self.latitude.set(str(point.lat))
        self.longitude.set(str(point.lon))
        self.tabs.select(self.device_tab)
        self.status.set("Imported coordinates are ready to send.")

    def open_route(self):
        path = filedialog.askopenfilename(filetypes=[("GPX files", "*.gpx")])
        if path:
            try:
                for name, track in read_gpx(path):
                    self.routes.append((name, track))
                    self.route_box.insert("end", f"{name}  ·  {len(track.points):,} points  ·  {track.meters / 1000:.2f} km")
            except (ValueError, OSError) as exc:
                messagebox.showerror("GPX import failed", str(exc))

    def selected_route(self):
        selected = self.route_box.curselection()
        if not selected:
            self.status.set("Select an imported route first.")
            return None
        return self.routes[selected[0]]

    def save_route(self):
        route = self.selected_route()
        if route is not None:
            self.export_track(*route)

    def export_track(self, name, track):
        path = filedialog.asksaveasfilename(defaultextension=".gpx", filetypes=[("GPX files", "*.gpx")])
        if path:
            try:
                write_gpx(path, name, track)
            except OSError:
                messagebox.showerror("GPX export failed", "Choose a writable file.")

    def play_route(self):
        route = self.selected_route()
        if route is None:
            return
        try:
            kmh = float(self.speed.get())
            if not math.isfinite(kmh) or not 0.5 <= kmh <= 300:
                raise ValueError()
        except ValueError:
            messagebox.showerror("Invalid speed", "Enter a speed from 0.5 to 300 km/h.")
            return
        track = route[1]
        speed = kmh / 3.6
        duration = track.meters / speed
        if duration > 86_400:
            messagebox.showerror("Route too long", "Choose a route under 24 hours at the selected speed.")
            return
        step = max(1, math.ceil(duration / 14_400))
        times = [*range(0, math.ceil(duration), step), duration]
        samples = [(elapsed, p.lat, p.lon) for elapsed in times for p in [track.sample(elapsed * speed)]]
        self.send("play", samples=samples)

    def export_log(self):
        path = filedialog.asksaveasfilename(defaultextension=".txt", filetypes=[("Text files", "*.txt")])
        if path:
            try:
                Path(path).write_text("\n".join(["RoutePilot 0.1.0", *self.log]) + "\n", encoding="utf-8")
            except OSError:
                messagebox.showerror("Export failed", "Choose a writable file.")

    def close(self):
        self.closing = True
        self.status.set("Closing the developer session…")
        self.worker.requests.put({"op": "quit"})


if __name__ == "__main__":
    if "--version" in sys.argv:
        # A deliberately isolated health flag for packaging verification.
        if len(sys.argv) == 3:
            Path(sys.argv[2]).write_text("RoutePilot 0.1.0\n", encoding="ascii")
        else:
            print("RoutePilot 0.1.0")
    elif "--smoke-test" in sys.argv and len(sys.argv) == 3:
        root = tk.Tk()
        companion = Companion(root)
        root.update_idletasks()
        Path(sys.argv[2]).write_text(root.title(), encoding="ascii")
        root.destroy()
    elif "--runtime-smoke" in sys.argv and len(sys.argv) == 3:
        worker = Worker()
        worker.requests.put({"op": "ping"})
        _, response = worker.responses.get(timeout=20)
        worker.requests.put({"op": "quit"})
        worker.responses.get(timeout=18)
        Path(sys.argv[2]).write_text(json.dumps(response), encoding="ascii")
    else:
        root = tk.Tk()
        Companion(root)
        root.mainloop()
