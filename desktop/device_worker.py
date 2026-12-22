"""Separate process using the user's pinned pymobiledevice3 installation."""
import asyncio
import json
import logging
import sys
import time
from contextlib import AsyncExitStack, suppress
from math import isfinite

from pymobiledevice3 import usbmux
from pymobiledevice3.exceptions import AlreadyMountedError
from pymobiledevice3.lockdown import create_using_usbmux
from pymobiledevice3.remote.userspace_tunnel import UserspaceRsdTunnel
from pymobiledevice3.services.dvt.instruments.dvt_provider import DvtProvider
from pymobiledevice3.services.dvt.instruments.location_simulation import LocationSimulation
from pymobiledevice3.services.mobile_image_mounter import MobileImageMounterService, auto_mount

# Keep logs from library internals and device identifiers out of the diagnostic stream.
logging.disable(logging.CRITICAL)
protocol_out = sys.stdout
sys.stdout = sys.stderr


class Device:
    def __init__(self):
        self.session = None
        self.channel = None
        self.serial = None
        self.playback = None
        self.failure = None

    async def list(self):
        return [item.serial for item in await usbmux.list_devices()
                if item.connection_type.upper() == "USB"]

    async def device(self, serial, *, pair=False):
        if serial not in await self.list():
            raise RuntimeError("Selected device is no longer attached by USB.")
        return await create_using_usbmux(serial=serial, connection_type="USB",
                                        autopair=pair, pair_timeout=65)

    async def info(self, serial, pair=False):
        async with await self.device(serial, pair=pair) as lockdown:
            info = {"model": await lockdown.get_value(key="ProductType"),
                    "version": lockdown.product_version,
                    "paired": lockdown.paired,
                    "ddi": None, "mode": None}
            if lockdown.paired:
                async with MobileImageMounterService(lockdown) as mounter:
                    with suppress(Exception):
                        info["mode"] = await mounter.query_developer_mode_status()
                    with suppress(Exception):
                        info["ddi"] = bool(await mounter.copy_devices())
            return info

    async def mount(self, serial):
        async with await self.device(serial) as lockdown:
            if not lockdown.paired:
                raise RuntimeError("Pair the device before mounting.")
            async with UserspaceRsdTunnel(serial=serial, autopair=False,
                                          remotepairing_fallback=False) as rsd:
                with suppress(AlreadyMountedError):
                    await auto_mount(rsd)

    async def connect(self, serial):
        if self.serial == serial and self.channel is not None:
            return
        if serial not in await self.list():
            raise RuntimeError("Selected device is no longer attached by USB.")
        if self.channel is not None:
            await self.restore(self.serial)
        async with AsyncExitStack() as stack:
            rsd = await stack.enter_async_context(
                UserspaceRsdTunnel(serial=serial, autopair=False, remotepairing_fallback=False)
            )
            dvt = await stack.enter_async_context(DvtProvider(rsd))
            self.channel = await stack.enter_async_context(LocationSimulation(dvt))
            self.session = stack.pop_all()
            self.serial = serial

    async def stop_playback(self):
        if self.playback is not None:
            self.playback.cancel()
            with suppress(asyncio.CancelledError):
                await self.playback
            self.playback = None

    async def close_link(self):
        session = self.session
        self.session = self.channel = self.serial = None
        if session is not None:
            await session.aclose()

    async def restore(self, serial):
        await self.stop_playback()
        try:
            await self.connect(serial)
            await self.channel.clear()
            self.failure = None
        finally:
            await self.close_link()

    async def set_point(self, lat, lon):
        if not isfinite(lat) or not isfinite(lon) or abs(lat) > 90 or abs(lon) > 180:
            raise ValueError("Invalid coordinates.")
        await asyncio.wait_for(self.channel.set(lat, lon), timeout=8)

    async def track(self, samples):
        serial = self.serial
        try:
            started = time.monotonic()
            for seconds, lat, lon in samples:
                await asyncio.sleep(max(0, started + seconds - time.monotonic()))
                await self.set_point(lat, lon)
            await asyncio.sleep(1)
        except asyncio.CancelledError:
            raise
        except Exception as exc:
            self.failure = type(exc).__name__
        finally:
            # Explicit stop owns cancellation cleanup. Natural completion owns its own clear.
            if not asyncio.current_task().cancelling() and self.serial == serial:
                try:
                    await asyncio.wait_for(self.channel.clear(), timeout=8)
                except Exception as exc:
                    self.failure = "Restore needed (" + type(exc).__name__ + ")"
                finally:
                    with suppress(Exception):
                        await self.close_link()

    def status(self):
        playing = self.playback is not None and not self.playback.done()
        return {"playing": playing, "connected": self.channel is not None,
                "failure": self.failure}

    async def dispatch(self, request):
        op = request["op"]
        serial = request.get("serial")
        if op == "ping":
            return "pymobiledevice3 11.80.1"
        if op == "list":
            return await self.list()
        if op in {"info", "pair"}:
            return await self.info(serial, op == "pair")
        if op == "status":
            return self.status()
        if op == "mount":
            if self.channel is not None:
                await self.restore(self.serial)
            await self.mount(serial)
            return await self.info(serial)
        if op == "restore":
            await self.restore(serial)
            return self.status()
        if op in {"probe", "set", "play"}:
            await self.stop_playback()
            await self.connect(serial)
            self.failure = None
            if op == "set":
                await self.set_point(request["lat"], request["lon"])
            elif op == "play":
                self.playback = asyncio.create_task(self.track(request["samples"]))
            return self.status()
        raise ValueError("Unknown operation.")

    async def shutdown(self):
        if self.serial:
            with suppress(Exception):
                await asyncio.wait_for(self.restore(self.serial), 10)


async def main():
    device = Device()
    try:
        while line := await asyncio.to_thread(sys.stdin.readline):
            try:
                request = json.loads(line)
                deadline = {"mount": 210, "pair": 80}.get(request["op"], 28)
                result = await asyncio.wait_for(device.dispatch(request), deadline)
                response = {"ok": True, "result": result}
            except Exception as exc:
                response = {"ok": False, "error": type(exc).__name__}
            protocol_out.write(json.dumps(response) + "\n")
            protocol_out.flush()
    finally:
        await device.shutdown()


if __name__ == "__main__":
    asyncio.run(main())
