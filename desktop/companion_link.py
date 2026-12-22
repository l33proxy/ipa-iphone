"""Windows application bridge to the packaged USB sidecar."""
import json
import os
import subprocess
import sys
from pathlib import Path
from queue import Queue
from threading import Thread

ROOT = Path(getattr(sys, "_MEIPASS", Path(__file__).resolve().parents[1]))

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
