import asyncio
import unittest

from loft import kwinkeys


class Shortcut(unittest.TestCase):
    def test_voice_action(self):
        actions, _ = kwinkeys.build("")
        self.assertIn(("loft-hermes", "F23"), [(kwinkeys.name_of(a), a.keys) for a in actions])

    def test_gestures(self):
        from loft.hermes import Gesture

        g = Gesture()
        self.assertEqual(g.edge(True, 1), "arm")
        self.assertIsNone(g.edge(True, 1.1))
        self.assertEqual(g.edge(False, 1.5), "send")
        self.assertEqual(g.edge(True, 1.6), "arm")
        self.assertEqual(g.edge(False, 1.7), "discard")
        self.assertEqual(g.edge(True, 1.9), "conversation")
        self.assertIsNone(g.edge(False, 2.4))
        self.assertEqual(g.edge(True, 3, conversation=True), "exit")
        self.assertIsNone(g.edge(False, 3.1))


class Voice(unittest.IsolatedAsyncioTestCase):
    async def test_wake_routes_to_phrase_owner_and_closes_capture(self):
        from loft.hermes import Bridge

        snapshots, calls = [], []
        bridge = Bridge(snapshots.append)

        async def frames():
            yield bytes(2560)

        async def rpc(method, **params):
            calls.append(method)
            if method == "wake.start":
                return {"started": True, "capture": "client"}
            if method == "wake.feed":
                bridge.event({"type": "wake.detected", "payload": {"profile": "assistant"}})
                return {"fed": True}

        bridge.frames = frames
        bridge.rpc = rpc
        await bridge.wake()
        self.assertEqual(bridge.profile, "assistant")
        self.assertEqual(calls, ["wake.start", "wake.feed", "wake.stop"])
        self.assertEqual([(s["state"], s["mic"]) for s in snapshots], [("idle", True), ("listening", False)])

    async def test_invalid_config_then_off(self):
        from unittest.mock import patch

        from loft.hermes import Bridge

        snapshots = []
        bridge = Bridge(snapshots.append)
        with patch.object(bridge, "configure", side_effect=ValueError):
            await bridge.command({"cmd": "configure", "mode": "ptt"})
            self.assertEqual(snapshots[-1]["state"], "error")
            await bridge.command({"cmd": "configure", "mode": "off"})
            self.assertEqual(snapshots[-1]["state"], "idle")

    async def test_mute_and_exit(self):
        from loft.hermes import Bridge

        snapshots = []
        bridge = Bridge(snapshots.append)
        bridge.token = "test-only"
        stopped = asyncio.Event()

        async def listen(mode):
            try:
                bridge.show("listening", mic=True)
                await asyncio.Event().wait()
            finally:
                stopped.set()

        bridge.turn = listen
        async with bridge:
            await bridge.command({"cmd": "configure", "mode": "conversation"})
            await asyncio.sleep(0.01)
            self.assertTrue(snapshots[-1]["mic"])
            await bridge.command({"cmd": "configure", "mode": "conversation", "muted": True})
            self.assertTrue(stopped.is_set())
            self.assertFalse(snapshots[-1]["mic"])
            await bridge.command({"cmd": "down"})
            self.assertFalse(snapshots[-1]["mic"])
            await bridge.command({"cmd": "configure", "mode": "conversation"})
            await bridge.command({"cmd": "down"})
            self.assertIn({"mode": "ptt"}, snapshots)
            self.assertIsNone(bridge.job)

    async def test_turn(self):
        from aiohttp import web
        from aiohttp.test_utils import TestServer
        from loft.hermes import Bridge

        requests, snapshots = [], []

        async def rpc(request):
            self.assertNotIn("token", request.query)
            self.assertEqual(request.query["ticket"], "gateway")
            ws = web.WebSocketResponse()
            await ws.prepare(request)
            async for frame in ws:
                msg = frame.json()
                requests.append(msg["method"])
                await ws.send_json(
                    {
                        "id": msg["id"],
                        "result": {"session_id": "live", "stored_session_id": "saved", "status": "streaming"},
                    }
                )
                if msg["method"] == "prompt.submit":
                    for sid, kind, data in [
                        ("foreign", "message.complete", {"text": "wrong"}),
                        ("live", "tool.start", {"name": "search"}),
                        ("live", "message.complete", {"text": "Done.\nDetails"}),
                    ]:
                        await ws.send_json(
                            {"method": "event", "params": {"session_id": sid, "type": kind, "payload": data}}
                        )
            return ws

        async def preview(request):
            ws = web.WebSocketResponse()
            await ws.prepare(request)
            await ws.receive_json()
            await ws.receive_bytes()
            await ws.send_json({"type": "partial", "text": "hel"})
            await ws.receive()
            return ws

        async def final(request):
            requests.append(request.path)
            self.assertTrue((await request.json())["data_url"].startswith("data:audio/wav;base64,"))
            return web.json_response({"transcript": "hello"})

        app = web.Application()

        async def ticket(request):
            self.assertEqual(request.headers["Authorization"], "Bearer test-only")
            return web.json_response({"ticket": request.query["socket"]})

        app.router.add_post("/api/webapp/socket-ticket", ticket)
        app.router.add_get("/api/ws", rpc)
        app.router.add_get("/api/audio/transcribe-stream", preview)
        app.router.add_post("/api/audio/transcribe", final)
        async with TestServer(app) as server:
            bridge = Bridge(snapshots.append)
            bridge.origin = str(server.make_url("/")).rstrip("/")
            bridge.token = "test-only"

            async def frames():
                for _ in range(10):
                    yield b"\x00\x20" * 1280
                    await asyncio.sleep(0.01)

            bridge.frames = frames
            async with bridge:
                await bridge.turn("ptt")
                self.assertEqual(bridge.thread, bridge.origin + "/#/saved?profile=default")
        self.assertEqual(requests, ["/api/audio/transcribe", "session.create", "prompt.submit"])
        self.assertIn("hel", [s["text"] for s in snapshots])
        self.assertIn("search", [s["text"] for s in snapshots])
        self.assertEqual(snapshots[-1]["text"], "Done.")
        self.assertFalse(snapshots[-1]["mic"])
