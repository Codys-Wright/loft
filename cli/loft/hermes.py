"""Loft's single-owner Hermes voice bridge. Stdio JSON, never a listening port."""

import asyncio
import base64
import contextlib
import io
import json
import os
import sys
import time
import wave
from array import array
from pathlib import Path
from urllib.parse import quote, urlencode, urlsplit

import aiohttp


class Gesture:
    HOLD = 0.22
    DOUBLE = 0.34

    def __init__(self):
        self.down = self.tap = None

    def edge(self, pressed, now, conversation=False):
        if pressed:
            if conversation:
                self.__init__()
                return "exit"
            if self.down is not None:
                return
            if self.tap is not None and now - self.tap <= self.DOUBLE:
                self.__init__()
                return "conversation"
            self.down, self.tap = now, None
            return "arm"
        if self.down is not None:
            duration = now - self.down
            self.down = None
            if duration >= self.HOLD:
                return "send"
            self.tap = now
            return "discard"


def wav_url(pcm):
    out = io.BytesIO()
    with wave.open(out, "wb") as wav:
        wav.setparams((1, 2, 16000, 0, "NONE", ""))
        wav.writeframes(pcm)
    return "data:audio/wav;base64," + base64.b64encode(out.getvalue()).decode()


@contextlib.asynccontextmanager
async def child(*args, **kwargs):
    proc = await asyncio.create_subprocess_exec(*args, **kwargs)
    try:
        yield proc
    finally:
        if proc.returncode is None:
            with contextlib.suppress(ProcessLookupError):
                proc.kill()
        await proc.wait()


class Bridge:
    def __init__(self, emit):
        self.emit = emit
        self.origin = self.token = self.thread = ""
        self.profile = self.home = "default"
        self.ws = self.sid = self.woken = self.reply = None
        self.seq = 0
        self.voice = self.pending = False
        self.release = asyncio.Event()
        self.gesture = Gesture()
        self.mode = "off"
        self.muted = False
        self.job = None
        self.last = None

    async def stop(self):
        if self.job:
            self.job.cancel()
            await asyncio.gather(self.job, return_exceptions=True)
            self.job = None
        await self.disconnect()
        self.profile = self.home
        self.gesture = Gesture()
        self.show("idle")

    async def listen(self, mode):
        try:
            if mode == "ptt":
                await asyncio.sleep(Gesture.HOLD)
            while True:
                await self.turn(mode)
                if mode == "ptt":
                    break
                if mode == "wake":
                    await self.disconnect()
        except (aiohttp.ClientError, OSError, EOFError, RuntimeError, ValueError, TypeError, KeyError):
            # Never send exception text: a failed handshake may contain a token.
            self.show("error", "Check microphone or Hermes connection")
            await self.disconnect()

    async def command(self, msg):
        cmd = msg["cmd"]
        if cmd == "open" and self.thread:
            await asyncio.create_subprocess_exec("xdg-open", self.thread, stdout=asyncio.subprocess.DEVNULL)
            return
        if cmd in ("down", "up"):
            if self.muted or self.mode not in ("ptt", "conversation"):
                return
            action = self.gesture.edge(cmd == "down", time.monotonic(), self.mode == "conversation")
            if action == "arm" and (not self.job or self.job.done()):
                self.release.clear()
                self.job = asyncio.create_task(self.listen("ptt"))
            elif action == "discard" and self.job and not self.job.done() and not self.release.is_set():
                self.job.cancel()
                await asyncio.gather(self.job, return_exceptions=True)
                self.job = None
                self.show("idle")
            elif action == "send":
                self.release.set()
            elif action in ("conversation", "exit"):
                mode = "ptt" if action == "exit" else "conversation"
                self.emit({"mode": mode})
                await self.command({"cmd": "configure", "mode": mode, "voice": self.voice})
            return
        if cmd == "cancel":
            await self.stop()
            if self.mode in ("wake", "conversation"):
                self.mode = "ptt"
                self.emit({"mode": "ptt"})
        elif cmd == "configure":
            mode, muted = msg["mode"], bool(msg.get("muted"))
            voice = bool(msg.get("voice"))
            if (self.mode, self.muted, self.voice) == (mode, muted, voice):
                return
            await self.stop()
            self.mode, self.muted, self.voice = mode, muted, voice
            if muted or mode == "off":
                return
            if not self.token:
                try:
                    self.configure()
                except (KeyError, OSError, ValueError, TypeError):
                    self.mode = "unavailable"
                    self.token = ""
                    self.show("error", "Check loft/hermes.json")
                    return
            if mode in ("conversation", "wake"):
                self.job = asyncio.create_task(self.listen(mode))

    def configure(self):
        folder = Path(os.getenv("XDG_CONFIG_HOME") or Path.home() / ".config") / "loft"
        config = json.loads((folder / "hermes.json").read_text())
        self.origin = config["origin"].rstrip("/")
        url = urlsplit(self.origin)
        if url.scheme != "https" or not url.hostname or url.username or url.path or url.query or url.fragment:
            raise ValueError("Expected an HTTPS origin")
        self.token = Path(config["tokenFile"]).expanduser().read_text().strip()
        if not self.token:
            raise ValueError("Missing session token")
        self.profile = self.home = config.get("profile", "default")

    async def __aenter__(self):
        self.http = aiohttp.ClientSession(
            timeout=aiohttp.ClientTimeout(total=60, connect=8), raise_for_status=True
        )
        return self

    async def __aexit__(self, *exc):
        await self.disconnect()
        await self.http.close()

    def show(self, state, text="", mic=False):
        snapshot = {"state": state, "text": text[:240], "mic": mic, "thread": bool(self.thread)}
        if snapshot != self.last:
            self.last = snapshot
            self.emit(snapshot)

    async def post(self, path, **body):
        async with self.http.post(
            self.origin + "/api/audio/" + path,
            json=body,
            params={"profile": self.profile},
            allow_redirects=False,
            headers={"Authorization": "Bearer " + self.token},
        ) as response:
            return await response.json()

    async def socket(self, path, profile, **params):
        # Use short-lived single-use tickets, never a session token in an upgrade URL.
        kind = "gateway" if path == "ws" else "transcribe-stream"
        async with self.http.post(
            self.origin + "/api/webapp/socket-ticket",
            params={"socket": kind, "profile": profile},
            allow_redirects=False,
            headers={"Authorization": "Bearer " + self.token},
        ) as response:
            ticket = (await response.json())["ticket"]
        return await self.http.ws_connect(
            self.origin + "/api/" + path, heartbeat=20, params=dict(ticket=ticket, profile=profile, **params)
        )

    async def disconnect(self):
        if self.ws is not None:
            if self.pending and not self.ws.closed:
                with contextlib.suppress(Exception):
                    await asyncio.wait_for(self.rpc("session.interrupt", session_id=self.sid), 2)
            if self.pump:
                self.pump.cancel()
                await asyncio.gather(self.pump, return_exceptions=True)
            await self.ws.close()
        self.pending = False
        self.ws = self.sid = self.reply = self.woken = None

    def event(self, event):
        kind, data = event["type"], event.get("payload") or {}
        if kind == "wake.detected":
            self.woken = data
        elif self.pending and event.get("session_id") == self.sid:
            if kind == "tool.start":
                self.show("working", data.get("name", ""))
            elif kind in ("tool.complete", "message.start"):
                self.show("thinking")
            elif kind == "message.complete":
                self.reply = data
            elif kind == "error":
                raise RuntimeError("Turn failed")

    async def read_socket(self):
        # Keep servicing ping/pong even between push-to-talk turns.
        try:
            async for message in self.ws:
                frame = message.json()
                if frame.get("method") == "event" or "id" in frame:
                    await self.inbox.put(frame)
        finally:
            if not self.inbox.full():
                self.inbox.put_nowait(None)

    async def receive(self):
        frame = await self.inbox.get()
        if frame is None:
            raise ConnectionError("Gateway disconnected")
        if frame.get("method") == "event":
            self.event(frame["params"])
        return frame

    async def rpc(self, method, **params):
        # Exactly one outstanding RPC. Events can arrive before its acknowledgement.
        if self.ws is None:
            self.ws = await self.socket("ws", self.profile)
            self.inbox = asyncio.Queue(maxsize=256)
            self.pump = asyncio.create_task(self.read_socket())
        self.seq += 1
        await self.ws.send_json({"jsonrpc": "2.0", "id": self.seq, "method": method, "params": params})
        async with asyncio.timeout(30):
            while True:
                frame = await self.receive()
                if frame.get("id") == self.seq:
                    if "error" in frame:
                        raise RuntimeError(method)
                    return frame["result"]

    async def frames(self):
        # Ask PipeWire for native webcam format. Average triples for 16 kHz mono.
        async with child(
            "pw-record",
            "--raw",
            "--rate=48000",
            "--channels=1",
            "--format=f32",
            "-",
            stdout=asyncio.subprocess.PIPE,
        ) as mic:
            while True:
                samples = array("f", await asyncio.wait_for(mic.stdout.readexactly(3840 * 4), 3))
                yield array(
                    "h",
                    (
                        max(-32768, min(32767, int((a + b + c) * 32767 / 3)))
                        for a, b, c in zip(*[iter(samples)] * 3)
                    ),
                ).tobytes()

    async def wake(self):
        self.profile = self.home
        self.woken = None
        result = await self.rpc("wake.start", surface="gui", profile=self.home, client_capture=True)
        if not result.get("started") or result.get("capture") != "client":
            raise RuntimeError("Wake unavailable")
        async with contextlib.aclosing(self.frames()) as frames:
            async for pcm in frames:
                if not self.woken:
                    self.show("idle", mic=True)
                result = await self.rpc("wake.feed", pcm=base64.b64encode(pcm).decode(), profile=self.home)
                if self.woken:
                    break
                if not result.get("fed"):
                    raise RuntimeError("Wake lease lost")
        self.show("listening")
        await self.rpc("wake.stop", profile=self.home)
        self.profile = self.woken.get("profile") or self.home
        if self.woken.get("start_new_session") or self.profile != self.home:
            await self.disconnect()

    async def preview(self, queue):
        # Preview works with batch providers too. Only the final WAV may submit a prompt.
        async with await self.socket("audio/transcribe-stream", self.profile, mode="preview") as ws:
            await ws.send_json({"sample_rate": 16000})

            async def send():
                while True:
                    await ws.send_bytes(await queue.get())

            sender = asyncio.create_task(send())
            try:
                while True:
                    msg = await ws.receive_json()
                    if msg["type"] != "partial":
                        return
                    self.show("listening", msg["text"], True)
            finally:
                sender.cancel()
                await asyncio.gather(sender, return_exceptions=True)

    async def record(self, mode):
        pcm = bytearray()
        queue = asyncio.Queue(maxsize=50)
        preview = None
        quiet = voiced = 0
        try:
            async with contextlib.aclosing(self.frames()) as frames:
                async for block in frames:
                    if mode == "ptt" and self.release.is_set():
                        break
                    if not pcm:
                        self.show("listening", mic=True)
                    pcm.extend(block)
                    loud = max(map(abs, memoryview(block).cast("h"))) > 600
                    quiet = 0 if loud else quiet + 1
                    voiced += int(loud)
                    if voiced and preview is None:
                        preview = asyncio.create_task(self.preview(queue))
                    if not queue.full():
                        queue.put_nowait(block)
                    if mode != "ptt" and voiced >= 3 and quiet >= 10:
                        break
                    if not voiced and len(pcm) >= 32000 * 8 and mode != "ptt":
                        return None
                    if len(pcm) >= 32000 * 60:
                        raise TimeoutError("Capture limit")
        finally:
            if preview:
                preview.cancel()
                await asyncio.gather(preview, return_exceptions=True)
        return pcm if voiced >= 3 else None

    async def prompt(self, text):
        if not self.sid:
            session = await self.rpc(
                "session.create", profile=self.profile, source="gui", close_on_disconnect=True
            )
            self.sid = session["session_id"]
            stored = quote(session["stored_session_id"], safe="")
            self.thread = f"{self.origin}/#/{stored}?" + urlencode({"profile": self.profile})
        self.show("thinking", text)
        self.reply = None
        self.pending = True
        result = await self.rpc("prompt.submit", session_id=self.sid, text=text, voice_turn=True)
        if result.get("voice_stopped"):
            self.pending = False
            return ""
        async with asyncio.timeout(600):
            while self.reply is None:
                await self.receive()
        self.pending = False
        if self.reply.get("status", "complete") != "complete" or self.reply.get("error"):
            raise RuntimeError("Turn failed")
        return self.reply["text"].strip().split("\n")[0][:180]

    async def turn(self, mode):
        if mode == "wake":
            await self.wake()
        pcm = await self.record(mode)
        if not pcm:
            self.show("idle")
            return
        self.show("transcribing")
        text = (await self.post("transcribe", data_url=wav_url(pcm)))["transcript"].strip()
        if not text:
            self.show("idle")
            return
        reply = await self.prompt(text)
        if self.voice and reply:
            data = (await self.post("speak", text=reply))["data_url"]
            self.show("speaking", reply)
            async with child(
                "ffplay",
                "-nodisp",
                "-autoexit",
                "-loglevel",
                "error",
                "-i",
                "pipe:0",
                stdin=asyncio.subprocess.PIPE,
            ) as player:
                await player.communicate(base64.b64decode(data.split(",", 1)[1]))
                if player.returncode:
                    raise RuntimeError("Playback failed")
            await asyncio.sleep(0.35)
        self.show("idle", reply)


async def main():
    reader = asyncio.StreamReader()
    await asyncio.get_running_loop().connect_read_pipe(lambda: asyncio.StreamReaderProtocol(reader), sys.stdin)
    import signal

    # A shell reload sends SIGTERM rather than an input command.
    asyncio.get_running_loop().add_signal_handler(signal.SIGTERM, reader.feed_eof)
    async with Bridge(lambda data: print(json.dumps(data), flush=True)) as bridge:
        bridge.show("idle")
        try:
            async for line in reader:
                await bridge.command(json.loads(line))
        finally:
            await bridge.stop()


if __name__ == "__main__":
    asyncio.run(main())
