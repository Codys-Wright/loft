"""Unit tests for `loft mcp` (cli/loft/mcp.py, mcptools.py) that need no
desktop: JSON-RPC framing over a pipe, the schema validator, tool listing,
error results, the Quickshell IPC allowlist and `ipc show` parsing, and the
niri tools against a fake `niri` on PATH, the KWin paths against a fake
`loft-kwin`. The live part (a real session) is
tests/mcp_session.py, run by hand against a loft-dev session.
"""

from __future__ import annotations

import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from loft import mcp, mcptools

CLI = Path(__file__).resolve().parents[1] / "cli" / "loft"

WINDOWS = [
    {"id": 2, "title": "foot", "app_id": "foot", "pid": 10, "workspace_id": 1, "is_focused": False, "is_floating": False, "is_urgent": False,
     "layout": {"pos_in_scrolling_layout": [1, 1], "tile_size": [782.0, 870.0], "window_size": [782, 870], "tile_pos_in_workspace_view": None, "window_offset_in_tile": [0.0, 0.0]}},
    {"id": 3, "title": "notes", "app_id": "dev.test.app", "pid": 11, "workspace_id": 1, "is_focused": True, "is_floating": True, "is_urgent": False,
     "layout": {"pos_in_scrolling_layout": None, "tile_size": [400.0, 300.0], "window_size": [400, 300], "tile_pos_in_workspace_view": [100.0, 50.0], "window_offset_in_tile": [0.0, 0.0]}},
]
WORKSPACES = [
    {"id": 1, "idx": 1, "name": "code", "output": "DP-1", "is_urgent": False, "is_active": True, "is_focused": True, "active_window_id": 3},
    {"id": 4, "idx": 2, "name": None, "output": "DP-1", "is_urgent": False, "is_active": False, "is_focused": False, "active_window_id": None},
]
OUTPUTS = {"DP-1": {"name": "DP-1", "make": "Dell", "model": "U2720Q", "serial": "ABC", "modes": [{"width": 3840, "height": 2160, "refresh_rate": 60000, "is_preferred": True}],
                    "current_mode": 0, "logical": {"x": 1000, "y": 0, "width": 1920, "height": 1080, "scale": 2.0, "transform": "Normal"}}}

FAKE_NIRI = r"""#!/usr/bin/env python3
import json, os, sys
a = sys.argv[1:]
with open(os.environ["FAKE_NIRI_LOG"], "a") as f:
    f.write(json.dumps(a) + "\n")
data = json.load(open(os.environ["FAKE_NIRI_DATA"]))
if a[:2] == ["msg", "--json"]:
    print(json.dumps(data[a[2]]))
elif a[:2] == ["msg", "action"]:
    pass
else:
    sys.exit(2)
"""


KWIN_STATE = {
    "windows": [
        {"id": 1, "title": "kwrite", "app_id": "org.kde.kwrite", "pid": 20, "workspace_id": 1, "is_focused": True, "is_floating": True, "is_urgent": False,
         "layout": {"window_size": [800, 600], "tile_size": [800.0, 600.0], "tile_pos_in_workspace_view": [100.0, 50.0], "pos_in_scrolling_layout": None},
         "kwin_uuid": "{aaaa}"},
    ],
    "workspaces": [
        {"id": 1, "idx": 1, "name": None, "output": "WL-1", "is_active": True, "is_focused": True, "is_urgent": False, "active_window_id": 1, "kwin_desktop": "d1"},
        {"id": 2, "idx": 2, "name": "Music", "output": "WL-1", "is_active": False, "is_focused": False, "is_urgent": False, "active_window_id": None, "kwin_desktop": "d2"},
    ],
    "outputs": [{"name": "WL-1", "geometry": [0, 0, 1280, 800], "identity": "Unknown Virtual Unknown", "model": "Virtual"}],
    "overview_open": False,
}

# A 1x1 PNG.
TINY_PNG = bytes.fromhex(
    "89504e470d0a1a0a0000000d4948445200000001000000010806000000"
    "1f15c4890000000d49444154789c6360000002000154a24f5d0000000049454e44ae426082"
)

FAKE_KWIN = r"""#!/usr/bin/env python3
import json, os, sys
a = sys.argv[1:]
with open(os.environ["FAKE_KWIN_LOG"], "a") as f:
    f.write(json.dumps(a) + "\n")
if a == ["state"]:
    print(open(os.environ["FAKE_KWIN_DATA"]).read())
elif a[:1] == ["send"]:
    pass
elif a[:1] == ["shot"]:
    open(a[-1], "wb").write(bytes.fromhex(os.environ["FAKE_KWIN_PNG"]))
else:
    sys.exit(2)
"""


def rpc(server: mcp.Server, *msgs) -> list[dict]:
    rx = io.StringIO("".join(json.dumps(m) + "\n" for m in msgs))
    tx = io.StringIO()
    server.serve(rx, tx)
    return [json.loads(line) for line in tx.getvalue().splitlines()]


def call(server, name, args=None, mid=1):
    (resp,) = rpc(server, {"jsonrpc": "2.0", "id": mid, "method": "tools/call", "params": {"name": name, "arguments": args or {}}})
    return resp


class Protocol(unittest.TestCase):
    def setUp(self):
        self.server = mcp.Server(mcptools.tools(), mcptools.INSTRUCTIONS)

    def test_handshake_and_list(self):
        out = rpc(
            self.server,
            {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "t", "version": "0"}}},
            {"jsonrpc": "2.0", "method": "notifications/initialized"},
            {"jsonrpc": "2.0", "id": 2, "method": "ping"},
            {"jsonrpc": "2.0", "id": 3, "method": "tools/list"},
        )
        self.assertEqual([r["id"] for r in out], [1, 2, 3])  # no reply to the notification
        init = out[0]["result"]
        self.assertEqual(init["protocolVersion"], "2025-06-18")
        self.assertIn("tools", init["capabilities"])
        self.assertEqual(init["serverInfo"]["name"], "loft")
        self.assertEqual(out[1]["result"], {})
        names = [t["name"] for t in out[2]["result"]["tools"]]
        for want in ("list_windows", "screenshot_output", "shell_ipc_call", "loft_windows_rule", "loft_niri_set", "loft_keys_show", "loft_keys_app", "loft_keys_group"):
            self.assertIn(want, names)
        self.assertEqual(len(names), len(set(names)))
        for t in out[2]["result"]["tools"]:
            self.assertEqual(t["inputSchema"]["type"], "object", t["name"])
            self.assertFalse(t["inputSchema"]["additionalProperties"], t["name"])
            self.assertTrue(t["description"] and "\n" not in t["description"], t["name"])
        self.assertTrue(self.server.initialized)

    def test_older_version_is_echoed_unknown_gets_ours(self):
        (r,) = rpc(self.server, {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2024-11-05"}})
        self.assertEqual(r["result"]["protocolVersion"], "2024-11-05")
        (r,) = rpc(self.server, {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "1999-01-01"}})
        self.assertEqual(r["result"]["protocolVersion"], mcp.PROTOCOL_VERSION)

    def test_jsonrpc_errors(self):
        tx = io.StringIO()
        self.server.serve(io.StringIO('{"jsonrpc": "2.0", "id": 1, "method": \n[1,2]\n{"id": 5, "method": "ping"}\n'), tx)
        codes = [json.loads(line)["error"]["code"] for line in tx.getvalue().splitlines()]
        self.assertEqual(codes, [mcp.PARSE_ERROR, mcp.INVALID_REQUEST, mcp.INVALID_REQUEST])
        (r,) = rpc(self.server, {"jsonrpc": "2.0", "id": "x", "method": "resources/list"})
        self.assertEqual((r["id"], r["error"]["code"]), ("x", mcp.METHOD_NOT_FOUND))
        r = call(self.server, "power_off")
        self.assertEqual(r["error"]["code"], mcp.INVALID_PARAMS)

    def test_bad_arguments_are_tool_errors(self):
        for name, args, needle in [
            ("focus_window", {}, "missing required 'id'"),
            ("focus_window", {"id": "3"}, "expected integer"),
            ("focus_window", {"id": True}, "expected integer"),
            ("focus_window", {"id": 0}, "≥ 1"),
            ("focus_window", {"id": 3, "extra": 1}, "unknown field 'extra'"),
            ("set_column_width", {"id": 3, "proportion": 2}, "≤ 1"),
            ("launch", {"command": []}, "at least 1"),
            ("toggle_overview", {"state": "maybe"}, "one of"),
            ("shell_ipc_call", {"target": "lock", "function": "lock"}, "not allowed"),
            ("shell_ipc_call", {"target": "systemmenu", "function": "shutdown"}, "not allowed"),
            ("shell_ipc_call", {"target": "x;rm", "function": "f"}, "does not match"),
            ("loft_niri_set", {"key": "layout.gaps", "value": "8\nx"}, "does not match"),
        ]:
            r = call(self.server, name, args)["result"]
            self.assertTrue(r["isError"], (name, args))
            self.assertIn(needle, r["content"][0]["text"], (name, args))

    def test_missing_session_is_a_clear_error(self):
        env = {k: v for k, v in os.environ.items() if k not in ("NIRI_SOCKET", "WAYLAND_DISPLAY", "LOFT_COMPOSITOR", "XDG_CURRENT_DESKTOP")}
        with _env(env):
            r = call(self.server, "list_windows")["result"]
        self.assertTrue(r["isError"])
        self.assertIn("NIRI_SOCKET is not set", r["content"][0]["text"])

    def test_results(self):
        r = mcp.tool_result({"a": 1})
        self.assertEqual(r["structuredContent"], {"a": 1})
        self.assertEqual(json.loads(r["content"][0]["text"]), {"a": 1})
        png = _png(4, 3)
        r = mcp.tool_result(mcp.Image(png, {"width": 4}))
        self.assertEqual(r["content"][0]["type"], "image")
        self.assertEqual(r["content"][0]["mimeType"], "image/png")
        self.assertEqual(mcptools.png_size(png), (4, 3))

    def test_stdio_subprocess(self):
        """The real entry point: stdout carries only protocol lines."""
        env = {k: v for k, v in os.environ.items() if k not in ("NIRI_SOCKET", "WAYLAND_DISPLAY", "LOFT_COMPOSITOR", "XDG_CURRENT_DESKTOP")}
        msgs = [
            {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-06-18"}},
            {"jsonrpc": "2.0", "method": "notifications/initialized"},
            {"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": {"name": "list_outputs"}},
        ]
        p = subprocess.run([sys.executable, "-B", str(CLI), "mcp"], input="".join(json.dumps(m) + "\n" for m in msgs),
                           capture_output=True, text=True, env=env, timeout=30)
        self.assertEqual(p.returncode, 0, p.stderr)
        lines = [json.loads(line) for line in p.stdout.splitlines()]
        self.assertEqual([r["id"] for r in lines], [1, 2])
        self.assertTrue(lines[1]["result"]["isError"])
        self.assertIn("warning: NIRI_SOCKET is not set", p.stderr)
        self.assertIn("call list_outputs {} → error", p.stderr)


class Allowlist(unittest.TestCase):
    def test_nothing_destructive(self):
        for target in ("lock", "systemmenu", "quit", "phone", "action", "cleaning", "clipboard", "camera", "recorder", "pwclock", "audio", "mic", "capture"):
            self.assertNotIn(target, mcptools.SHELL_ALLOW)
        for target, fns in mcptools.SHELL_ALLOW.items():
            self.assertNotIn("enter", fns, target)
            banned = {"wipe", "deleteSet", "hardReload", "shutdown", "restart", "logout", "reset", "clear", "devUnlock"}
            if target == "timers":
                banned.discard("clear")  # clears finished timers only
            self.assertFalse(banned & fns, target)

    def test_allowlist_matches_the_shell(self):
        """Every allowed function exists in some IpcHandler in src/ (catches renames)."""
        src = Path(__file__).resolve().parents[1] / "src"
        if not src.is_dir():
            self.skipTest("no src/ in this tree")
        text = "\n".join(p.read_text(errors="replace") for p in src.rglob("*.qml") if "IpcHandler" in p.read_text(errors="replace"))
        for target, fns in mcptools.SHELL_ALLOW.items():
            self.assertIn(f'target: "{target}"', text, target)
            for fn in fns:
                self.assertRegex(text, rf"function {fn}\(", f"{target}.{fn}")

    def test_parse_ipc_show(self):
        shown = mcptools.parse_ipc_show(
            "target timers\n  function start(spec: string, label: string): void\n  function list(): string\n"
            "target motion\n  function scale(factor: real): void\n"
        )
        self.assertEqual(shown["timers"]["start"]["params"], [("spec", "string"), ("label", "string")])
        self.assertEqual(shown["timers"]["list"], {"params": [], "returns": "string"})
        self.assertEqual(shown["motion"]["scale"]["params"], [("factor", "real")])
        self.assertEqual(mcptools._ipc_arg(True, "bool", "x"), "true")
        self.assertEqual(mcptools._ipc_arg(0.5, "real", "x"), "0.5")
        with self.assertRaises(mcp.ToolError):
            mcptools._ipc_arg("abc", "int", "x")


class FakeNiri(unittest.TestCase):
    """The niri tools against a fake `niri msg` (records argv, serves fixtures)."""

    def setUp(self):
        self.dir = Path(tempfile.mkdtemp(prefix="loft-mcp-"))
        self.addCleanup(shutil.rmtree, self.dir)
        bin_ = self.dir / "bin"
        bin_.mkdir()
        (bin_ / "niri").write_text(FAKE_NIRI.replace("/usr/bin/env python3", sys.executable))
        (bin_ / "niri").chmod(0o755)
        data = self.dir / "data.json"
        data.write_text(json.dumps({"windows": WINDOWS, "workspaces": WORKSPACES, "outputs": OUTPUTS, "focused-output": OUTPUTS["DP-1"]}))
        sock = self.dir / "niri.sock"
        sock.touch()
        self.log = self.dir / "log"
        self.log.touch()
        env = dict(os.environ, PATH=f"{bin_}:{os.environ.get('PATH', '')}", NIRI_SOCKET=str(sock), WAYLAND_DISPLAY="wayland-test",
                   FAKE_NIRI_LOG=str(self.log), FAKE_NIRI_DATA=str(data))
        ctx = _env(env)
        ctx.__enter__()
        self.addCleanup(ctx.__exit__, None, None, None)
        self.server = mcp.Server(mcptools.tools())

    def actions(self):
        return [json.loads(line)[2:] for line in self.log.read_text().splitlines() if json.loads(line)[1] == "action"]

    def ok(self, name, args=None):
        r = call(self.server, name, args)["result"]
        self.assertFalse(r["isError"], r["content"][0]["text"])
        return json.loads(r["content"][0]["text"])

    def test_list_windows(self):
        wins = self.ok("list_windows")["windows"]
        self.assertEqual([w["id"] for w in wins], [3, 2])  # floating (no column) first, then columns
        tiled = next(w for w in wins if w["id"] == 2)
        self.assertEqual(tiled["workspace"], {"id": 1, "idx": 1, "name": "code", "output": "DP-1"})
        self.assertEqual((tiled["column"], tiled["row"], tiled["floating"]), (1, 1, False))
        self.assertNotIn("rect", tiled)
        floating = next(w for w in wins if w["id"] == 3)
        self.assertEqual(floating["rect"], [1100.0, 50.0, 400, 300])  # output x + position in view
        self.assertEqual(self.ok("list_windows", {"app_id": "foot"})["windows"][0]["id"], 2)
        self.assertEqual(self.ok("focused_window")["window"]["id"], 3)

    def test_workspaces_outputs(self):
        ws = self.ok("list_workspaces")["workspaces"]
        self.assertEqual([(w["idx"], w["windows"]) for w in ws], [(1, 2), (2, 0)])
        (o,) = self.ok("list_outputs")["outputs"]
        self.assertEqual((o["name"], o["identity"], o["focused"]), ("DP-1", "Dell U2720Q ABC", True))
        self.assertEqual(o["mode"], {"width": 3840, "height": 2160, "refresh_hz": 60.0})

    def test_actions(self):
        self.ok("focus_window", {"id": 2})
        self.ok("move_window_to_workspace", {"id": 2, "workspace": "code", "focus": True})
        self.ok("move_window_to_workspace", {"id": 2, "workspace": 2})
        self.ok("move_window_to_monitor", {"id": 3, "output": "Dell U2720Q ABC"})
        self.ok("set_window_floating", {"id": 2, "floating": True})
        self.ok("set_window_floating", {"id": 3, "floating": False})
        self.ok("set_column_width", {"id": 2, "proportion": 0.5})
        self.ok("toggle_overview", {"state": "open"})
        self.ok("launch", {"command": ["foot", "-e", "sh", "-c", "echo hi; sleep 1"]})
        self.assertEqual(
            self.actions(),
            [
                ["focus-window", "--id", "2"],
                ["move-window-to-workspace", "--window-id", "2", "--focus", "true", "code"],
                ["move-window-to-workspace", "--window-id", "2", "--focus", "false", "2"],
                ["move-window-to-monitor", "--id", "3", "DP-1"],
                ["move-window-to-floating", "--id", "2"],
                ["move-window-to-tiling", "--id", "3"],
                ["focus-window", "--id", "2"],
                ["set-column-width", "50%"],
                ["open-overview"],
                ["spawn", "--", "foot", "-e", "sh", "-c", "echo hi; sleep 1"],
            ],
        )

    def test_unknown_targets_do_nothing(self):
        for name, args, needle in [
            ("focus_window", {"id": 99}, "no window with id 99"),
            ("move_window_to_workspace", {"id": 2, "workspace": "nope"}, "no workspace named 'nope'"),
            ("move_window_to_monitor", {"id": 2, "output": "HDMI-9"}, "no output 'HDMI-9'"),
        ]:
            r = call(self.server, name, args)["result"]
            self.assertTrue(r["isError"])
            self.assertIn(needle, r["content"][0]["text"])
        self.assertEqual(self.actions(), [])


class FakeKWin(unittest.TestCase):
    """The same tools in a KDE session, against a fake `loft-kwin` (records argv, serves a state)."""

    def setUp(self):
        self.dir = Path(tempfile.mkdtemp(prefix="loft-mcp-"))
        self.addCleanup(shutil.rmtree, self.dir)
        bin_ = self.dir / "bin"
        bin_.mkdir()
        (bin_ / "loft-kwin").write_text(FAKE_KWIN.replace("/usr/bin/env python3", sys.executable))
        (bin_ / "loft-kwin").chmod(0o755)
        self.data = self.dir / "state.json"
        self.data.write_text(json.dumps(KWIN_STATE))
        self.log = self.dir / "log"
        self.log.touch()
        env = {k: v for k, v in os.environ.items() if k not in ("NIRI_SOCKET", "LOFT_COMPOSITOR", "LOFT_KWIN_BIN")}
        env.update(PATH=f"{bin_}:{os.environ.get('PATH', '')}", XDG_CURRENT_DESKTOP="KDE", WAYLAND_DISPLAY="wayland-test",
                   FAKE_KWIN_LOG=str(self.log), FAKE_KWIN_DATA=str(self.data), FAKE_KWIN_PNG=TINY_PNG.hex())
        ctx = _env(env)
        ctx.__enter__()
        self.addCleanup(ctx.__exit__, None, None, None)
        self.server = mcp.Server(mcptools.tools())

    def sent(self):
        return [json.loads(a[1]) for a in map(json.loads, self.log.read_text().splitlines()) if a[0] == "send"]

    def ok(self, name, args=None):
        r = call(self.server, name, args)["result"]
        self.assertFalse(r["isError"], r["content"][0].get("text"))
        return r["content"]

    def test_session(self):
        self.assertEqual(mcptools.session(), "kwin")
        os.environ["LOFT_COMPOSITOR"] = "niri"
        self.assertEqual(mcptools.session(), "niri")

    def test_reading(self):
        (w,) = json.loads(self.ok("list_windows")[0]["text"])["windows"]
        self.assertEqual((w["id"], w["app_id"], w["output"], w["rect"]), (1, "org.kde.kwrite", "WL-1", [100.0, 50.0, 800, 600]))
        (o,) = json.loads(self.ok("list_outputs")[0]["text"])["outputs"]
        self.assertEqual((o["name"], o["identity"], o["focused"]), ("WL-1", "Unknown Virtual Unknown", True))
        self.assertEqual(len(json.loads(self.ok("list_workspaces")[0]["text"])["workspaces"]), 2)

    def test_actions(self):
        self.ok("focus_window", {"id": 1})
        self.ok("maximize_window", {"id": 1})
        self.ok("fullscreen_window", {"id": 1})
        self.ok("center_window", {"id": 1})
        self.ok("close_window", {"id": 1})
        self.ok("move_window_to_workspace", {"id": 1, "workspace": "Music", "focus": True})
        self.ok("move_window_to_workspace", {"id": 1, "workspace": 2})
        self.ok("move_window_to_monitor", {"id": 1, "output": "Unknown Virtual Unknown"})
        self.ok("focus_workspace", {"workspace": 2})
        self.ok("focus_output", {"output": "WL-1"})
        self.ok("toggle_overview", {"state": "close"})  # already closed: nothing sent
        self.ok("toggle_overview", {"state": "open"})
        u = "{aaaa}"
        self.assertEqual(
            self.sent(),
            [
                {"cmd": "focusWindow", "window": u},
                {"cmd": "toggleMaximize", "window": u},
                {"cmd": "toggleFullscreen", "window": u},
                {"cmd": "center", "window": u},
                {"cmd": "closeWindow", "window": u},
                {"cmd": "moveToDesktop", "window": u, "desktop": "d2", "focus": True},
                {"cmd": "moveToDesktop", "window": u, "desktop": "d2", "focus": False},
                {"cmd": "moveToOutput", "window": u, "output": "WL-1"},
                {"cmd": "focusDesktop", "desktop": "d2"},
                {"cmd": "focusOutput", "output": "WL-1"},
                {"cmd": "toggleOverview"},
            ],
        )

    def test_niri_only_tools_say_so(self):
        for name, args in [("set_window_floating", {"id": 1, "floating": True}), ("maximize_column", {"id": 1}), ("set_column_width", {"id": 1, "proportion": 0.5})]:
            r = call(self.server, name, args)["result"]
            self.assertTrue(r["isError"], name)
            self.assertIn("niri-only", r["content"][0]["text"])
        self.assertEqual(self.sent(), [])

    def test_screenshots(self):
        content = self.ok("screenshot_window", {"id": 1})
        meta = json.loads(next(c for c in content if c["type"] == "text")["text"])
        self.assertEqual((meta["method"], meta["width"], meta["region"]), ("kwin-screenshot2", 1, [100.0, 50.0, 800, 600]))
        content = self.ok("screenshot_output", {})
        meta = json.loads(next(c for c in content if c["type"] == "text")["text"])
        self.assertEqual((meta["output"], meta["region"]), ("WL-1", [0, 0, 1280, 800]))
        shots = [a for a in map(json.loads, self.log.read_text().splitlines()) if a[0] == "shot"]
        self.assertEqual([a[:3] for a in shots], [["shot", "window", "{aaaa}"], ["shot", "screen", "WL-1"]])

    def test_missing_daemon_binary(self):
        os.environ["LOFT_KWIN_BIN"] = "no-such-loft-kwin"
        r = call(self.server, "list_windows")["result"]
        self.assertTrue(r["isError"])
        self.assertIn("no-such-loft-kwin is not on PATH", r["content"][0]["text"])


class _env:
    """Swap os.environ for a block."""

    def __init__(self, env):
        self.env = env

    def __enter__(self):
        self.saved = dict(os.environ)
        os.environ.clear()
        os.environ.update(self.env)

    def __exit__(self, *exc):
        os.environ.clear()
        os.environ.update(self.saved)


def _png(w: int, h: int) -> bytes:
    import struct
    import zlib

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    raw = b"".join(b"\0" + b"\0\0\0" * w for _ in range(h))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")


class KeysTools(unittest.TestCase):
    """loft_keys_* through the real `loft keys` CLI, in a scratch state dir."""

    def setUp(self):
        tmp = Path(tempfile.mkdtemp(prefix="loft-mcp-keys-"))
        self.addCleanup(shutil.rmtree, tmp)
        self.state = tmp / "state"
        env = {"LOFT_STATE_DIR": str(self.state), "LOFT_KEYMAP_SEED": str(tmp / "seed.json"), "XDG_CURRENT_DESKTOP": "niri"}
        old = {k: os.environ.get(k) for k in env}
        os.environ.update(env)
        self.addCleanup(lambda: [os.environ.pop(k) if v is None else os.environ.__setitem__(k, v) for k, v in old.items()])
        self.server = mcp.Server(mcptools.tools(), mcptools.INSTRUCTIONS)

    def result(self, name, args):
        r = call(self.server, name, args)["result"]
        self.assertFalse(r.get("isError"), r)
        return json.loads(r["content"][0]["text"])

    def test_app_rule_round_trip(self):
        v = self.result("loft_keys_app", {"app_id": "dev.cody.term", "like": ["terminals"], "off": ["app-switching"], "remap": {"Super_L-k": "Ctrl-l"}})
        self.assertEqual(v["classes"], ["terminals"])
        self.assertEqual(v["rule"]["remap"], {"Super_L-k": "Ctrl-l"})
        why = {g["id"]: g["why"] for g in v["groups"]}
        self.assertEqual(why["app-switching"], "off for this app")
        cfg = json.loads((self.state / "xremap" / "config.json").read_text())
        self.assertEqual(cfg["keymap"][0]["application"], {"only": ["dev.cody.term"]})
        v = self.result("loft_keys_app", {"app_id": "dev.cody.term", "remap": {"Super_L-k": None}, "leave_alone": True})
        self.assertTrue(v["leaveAlone"])
        self.assertEqual(v["rule"]["remap"], {})
        v = self.result("loft_keys_app", {"app_id": "dev.cody.term", "reset": True, "leave_alone": False})
        self.assertEqual((v["rule"]["like"], v["rule"]["off"], v["classes"]), ([], [], []), "reset drops the runtime rule")
        self.result("loft_keys_app", {"app_id": "dev.cody.term", "leave_alone": True})
        g = self.result("loft_keys_group", {"id": "symbols", "state": "on"})
        self.assertTrue(g["on"])
        show = self.result("loft_keys_show", {})
        self.assertEqual(show["leaveAlone"], ["dev.cody.term"])

    def test_bad_remaps_are_errors(self):
        for args in ({"app_id": "x", "remap": {"Super_L-k": "Ctrl-Bogus"}}, {"app_id": "x", "remap": {"--reset": "a"}}):
            r = call(self.server, "loft_keys_app", args)["result"]
            self.assertTrue(r.get("isError"), args)
        self.assertFalse((self.state / "overrides" / "keymap.json").exists())


if __name__ == "__main__":
    unittest.main()
