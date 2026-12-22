import asyncio
import json
from pathlib import Path
import subprocess
import sys
import unittest
from unittest.mock import AsyncMock, patch

from desktop.device_worker import Device


class ConnectionTests(unittest.IsolatedAsyncioTestCase):
    async def test_fail_closed_without_usb(self):
        device = Device()
        with patch("desktop.device_worker.usbmux.list_devices", AsyncMock(return_value=[])):
            self.assertEqual(await device.dispatch({"op": "list"}), [])
            with self.assertRaises(RuntimeError):
                await device.connect("device")
        self.assertFalse(device.status()["connected"])

    async def test_failed_tunnel_never_reports_connected(self):
        device = Device()
        failed = AsyncMock()
        failed.__aenter__.side_effect = TimeoutError
        with patch.object(device, "list", AsyncMock(return_value=["device"])), patch(
            "desktop.device_worker.UserspaceRsdTunnel", return_value=failed
        ):
            with self.assertRaises(TimeoutError):
                await device.connect("device")
        self.assertFalse(device.status()["connected"])
        self.assertIsNone(device.session)

    async def test_explicit_cancel_clears_once(self):
        device = Device()
        channel, session = AsyncMock(), AsyncMock()
        device.channel, device.session, device.serial = channel, session, "device"
        playing = asyncio.create_task(device.track([(100, 2, 3)]))
        device.playback = playing
        await asyncio.sleep(0)
        await device.restore("device")
        channel.clear.assert_awaited_once()
        session.aclose.assert_awaited_once()
        self.assertFalse(device.status()["connected"])

    async def test_recovery_disconnects_after_clear_fails(self):
        device = Device()
        channel, session = AsyncMock(), AsyncMock()
        channel.clear.side_effect = TimeoutError
        device.channel, device.session, device.serial = channel, session, "device"
        with self.assertRaises(TimeoutError):
            await device.restore("device")
        session.aclose.assert_awaited_once()
        self.assertFalse(device.status()["connected"])

    async def test_invalid_coordinates_never_sent_to_service(self):
        device = Device()
        device.channel = AsyncMock()
        with self.assertRaises(ValueError):
            await device.set_point(91, 0)
        device.channel.set.assert_not_awaited()

    def test_worker_protocol_process(self):
        script = Path(__file__).resolve().parents[1] / "desktop/device_worker.py"
        response = subprocess.run([sys.executable, str(script)], check=True, capture_output=True,
                                  input='{"op":"ping"}\n{"op":"status"}\n', text=True, timeout=20)
        rows = [json.loads(line) for line in response.stdout.splitlines()]
        self.assertEqual(rows[0], {"ok": True, "result": "pymobiledevice3 11.80.1"})
        self.assertEqual(rows[1]["result"], {"playing": False, "connected": False, "failure": None})
