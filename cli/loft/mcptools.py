"""The tools `loft mcp` serves (protocol: mcp.py).

- windows: read windows / workspaces / outputs; focus, move, full screen,
  maximize, workspaces, overview, launch — through the shell's loft-kwin
  daemon (`loft-kwin state` / `loft-kwin send`, docs/KWIN.md §4.9).
- screenshots: an output or a window (`loft-kwin shot`, KWin's ScreenShot2),
  PNG, downscaled to `max_width`.
- loft: window rules, themes, appearance, keyboard — the `loft` CLI in a
  subprocess (the same Python, the same --dev targeting).
- shell: Quickshell IPC to the running Loft shell, limited to SHELL_ALLOW.

Nothing here powers off, logs out, locks, kills processes or deletes data.
Every subprocess gets stdin=/dev/null and its own stdout pipe: the server's
stdin/stdout are the protocol channel.
"""

from __future__ import annotations

import json
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

from .mcp import Image, Tool, ToolError

INSTRUCTIONS = (
    "Controls Cody's Loft desktop (KDE Plasma's KWin with a Quickshell shell; windows all float). Window and "
    "workspace ids come from list_windows / list_workspaces; ids are stable while a window lives. "
    "Prefer these structured tools over pixel coordinates. Screenshots are PNGs scaled to "
    "max_width; the accompanying JSON gives the logical region they cover. Toggle actions "
    "(fullscreen_window, maximize_window) flip state: read list_windows first. When an app's keyboard "
    "shortcuts misbehave, loft_keys_app with its app_id explains which remaps reach it, then fixes that app only."
)

# Quickshell IPC the agent may call: target → functions. Left out on purpose:
# lock, systemmenu (restart / shut down / log out), quit, phone (calls, SMS),
# action (arbitrary Everyday actions), cleaning (blocks input), idle
# sleep / hibernate, clipboard
# (contents, wipe), camera, capture, recorder, mic, audio, pwclock (live
# audio routing), and `enter` in the bar menus (it activates the item under
# the cursor: Lock Screen, Wi-Fi off …).
SHELL_ALLOW: dict[str, frozenset[str]] = {
    t: frozenset(fns.split())
    for t, fns in {
        "ai": "refresh",
        "alerts": "test",
        "appmenu": "toggle global close right left down up",
        "arrange": "open apply",
        "calendar": "refresh events",
        "controlcenter": "toggle close expand wifi bluetooth sound display focus nowPlaying back toggleDnd",
        "desktopmenu": "open close toggle theme appearance wallpaper screenshot down up right left esc state",
        "displays": "status",
        "downloads": "list",
        "drives": "list refresh",
        "extras": "show wifi wifiDetails bluetooth bluetoothDetails sound soundDetails nowPlaying focus "
        "display battery clock camera inputSource overflow details close down up left right esc",
        "focus": "toggle start stop pause",
        "fullscreen": "status reveal conceal",
        "island": "toggle close next prev page media system usage notifications live calendar timers "
        "controls ai scratchpad flash",
        "idle": "status saver",
        "keepawake": "on off toggle minutes status",
        "library": "refresh summary",
        "media": "status",
        "mixer": "toggle open close settings",
        "monitor": "toggle open close overview processes network disks",
        "motion": "status scale reduce",
        "notifications": "test pending dnd toggleDnd",
        "osd": "message",
        "perf": "status",
        "quickpanel": "toggle open close settings",
        "scratchpad": "toggle open close",
        "settings": "toggle displays input layout keybinds windowrules features desktopmenu quickpanel "
        "wallpaper lockscreen screensaver locksleep notifications capture island menubar spotlight phone dock spaces open",
        "shelf": "toggle open close list",
        "shell": "reload lastError",
        "snippets": "toggle open close settings",
        "spaces": "focus next prev list active switcher",
        "switcher": "next prev commit cancel",
        "theme": "current reload",
        "themes": "cycle open",
        "timers": "start stopwatch pause stop clear silence list",
        "transparency": "status setLevel setBlur",
        "utilities": "toggle open close ports updates cleaner media",
        "vibes": "current refresh next prev",
        "videowallpapers": "stats",
        "wallpaper": "toggle next prev sets applySet shuffle status refreshPlan",
        "windowrules": "status open opaque translucent glassOn glassOff toggleGlass toggleOpaqueFocused",
    }.items()
}

IDENT = r"^[A-Za-z][A-Za-z0-9_]{0,63}$"
APP_ID = r"^[A-Za-z0-9][A-Za-z0-9._+:-]{0,199}$"
# An xremap key combination: Mod-Mod-key (keys.py checks the names).
KEY_COMBO = r"^[A-Za-z0-9_]{1,24}(-[A-Za-z0-9_]{1,24}){0,5}$"
OUTPUT = r"^[A-Za-z0-9][A-Za-z0-9 ._+:-]{0,127}$"


# ── environment and subprocesses ────────────────────────────────────────────


def kwin_bin() -> str:
    return os.environ.get("LOFT_KWIN_BIN") or "loft-kwin"


def env_problems() -> list[str]:
    out = []
    if not shutil.which(kwin_bin()):
        out.append(f"{kwin_bin()} is not on PATH (it comes with Loft; set LOFT_KWIN_BIN)")
    if not os.environ.get("WAYLAND_DISPLAY"):
        out.append("WAYLAND_DISPLAY is not set (start the server from the desktop session's environment)")
    return out


def _need_session() -> None:
    problems = env_problems()
    if problems:
        raise ToolError("no desktop session: " + "; ".join(problems))


def run(argv: list[str], timeout: float = 15, input: bytes | None = None) -> bytes:
    """Run a program; its stdout, or ToolError with its stderr."""
    exe = shutil.which(argv[0])
    if exe is None:
        raise ToolError(f"{argv[0]} is not on PATH")
    try:
        r = subprocess.run(
            [exe, *argv[1:]],
            input=input,
            stdin=None if input is not None else subprocess.DEVNULL,
            capture_output=True,
            timeout=timeout,
        )
    except subprocess.TimeoutExpired:
        raise ToolError(f"{argv[0]} timed out after {timeout:g} s") from None
    if r.returncode != 0:
        msg = (r.stderr or r.stdout).decode(errors="replace").strip()
        raise ToolError(f"{' '.join(argv[:3])} failed ({r.returncode}): {msg[-800:] or 'no output'}")
    return r.stdout


# ── KWin: the shell's loft-kwin daemon ──────────────────────────────────────


def kwin_state() -> dict:
    """The shell's KWin state (windows, workspaces, outputs, overview_open)."""
    _need_session()
    try:
        return json.loads(run([kwin_bin(), "state"], timeout=5))
    except ValueError as e:
        raise ToolError(f"loft-kwin state: bad JSON ({e})") from None


def kwin_send(cmd: dict) -> None:
    """One action for loft-kwin's KWin script (crates/loft-kwin/src/bridge.js)."""
    _need_session()
    run([kwin_bin(), "send", json.dumps(cmd)], timeout=5)


def _kwin_window_cmd(cmd: str, wid: int, **extra) -> dict:
    w = _window(wid)
    kwin_send({"cmd": cmd, "window": w["kwin_uuid"], **extra})
    return w


def _kwin_focused_output(state: dict) -> str | None:
    ws = next((w for w in state.get("workspaces", []) if w.get("is_focused")), None)
    return ws.get("output") if ws else None


# ── reading ────────────────────────────────────────────────────────────────


def _outputs() -> dict[str, dict]:
    out = {}
    for o in kwin_state().get("outputs", []):
        x, y, w, h = o.get("geometry") or [0, 0, 0, 0]
        out[o["name"]] = {"name": o["name"], "identity": o.get("identity") or o["name"], "logical": {"x": x, "y": y, "width": w, "height": h, "scale": o.get("scale")}}
    return out


def _workspaces() -> list[dict]:
    return kwin_state().get("workspaces", [])


def _windows() -> list[dict]:
    return kwin_state().get("windows", [])


def _window(wid: int) -> dict:
    for w in _windows():
        if w.get("id") == wid:
            return w
    raise ToolError(f"no window with id {wid} (list_windows shows the open ones)")


def _output_name(name: str) -> str:
    outs = _outputs()
    if name in outs:
        return name
    for o in outs.values():  # "Make Model Serial" identity also works
        if name == o["identity"]:
            return o["name"]
    raise ToolError(f"no output {name!r}; outputs: {', '.join(sorted(outs))}")


def _kwin_workspace(ref) -> dict:
    """A workspace index (on the focused output) or name → loft-kwin's record."""
    state = kwin_state()
    wss = state.get("workspaces", [])
    if isinstance(ref, int):
        out = _kwin_focused_output(state)
        for w in wss:
            if w.get("idx") == ref and w.get("output") == out:
                return w
        raise ToolError(f"no workspace {ref} (KWin has {len({w.get('kwin_desktop') for w in wss})} desktops)")
    for w in wss:
        if w.get("name") == ref:
            return w
    names = sorted({w.get("name") for w in wss if w.get("name")})
    raise ToolError(f"no workspace named {ref!r}; named workspaces: {', '.join(names) or 'none'}")


def _ws_brief(ws: dict | None) -> dict | None:
    if ws is None:
        return None
    return {"id": ws.get("id"), "idx": ws.get("idx"), "name": ws.get("name"), "output": ws.get("output")}


def _window_info(w: dict, workspaces: dict[int, dict], outputs: dict[str, dict]) -> dict:
    ws = workspaces.get(w.get("workspace_id"))
    layout = w.get("layout") or {}
    out = {
        "id": w.get("id"),
        "app_id": w.get("app_id"),
        "title": w.get("title"),
        "pid": w.get("pid"),
        "workspace": _ws_brief(ws),
        "output": ws.get("output") if ws else None,
        "focused": bool(w.get("is_focused")),
        "urgent": bool(w.get("is_urgent")),
        "size": layout.get("window_size"),
    }
    rect = _window_rect(w, ws, outputs)
    if rect:
        out["rect"] = rect  # global logical px
    return out


def _window_rect(w: dict, ws: dict | None, outputs: dict[str, dict]) -> list[float] | None:
    layout = w.get("layout") or {}
    pos, size = layout.get("tile_pos_in_workspace_view"), layout.get("window_size")
    if not pos or not size or not ws:
        return None
    lo = (outputs.get(ws.get("output")) or {}).get("logical") or {}
    off = layout.get("window_offset_in_tile") or [0, 0]
    return [lo.get("x", 0) + pos[0] + off[0], lo.get("y", 0) + pos[1] + off[1], size[0], size[1]]


def list_windows(a: dict) -> dict:
    outputs = _outputs()
    workspaces = {w["id"]: w for w in _workspaces()}
    wins = [_window_info(w, workspaces, outputs) for w in _windows()]
    if a.get("app_id"):
        wins = [w for w in wins if w["app_id"] == a["app_id"]]
    wins.sort(key=lambda w: ((w["workspace"] or {}).get("output") or "", (w["workspace"] or {}).get("idx") or 0, w["id"]))
    return {"windows": wins}


def focused_window(a: dict) -> dict:
    outputs = _outputs()
    workspaces = {w["id"]: w for w in _workspaces()}
    for w in _windows():
        if w.get("is_focused"):
            return {"window": _window_info(w, workspaces, outputs)}
    return {"window": None}


def list_workspaces(a: dict) -> dict:
    wins = _windows()
    out = []
    for ws in sorted(_workspaces(), key=lambda w: (w.get("output") or "", w.get("idx") or 0)):
        out.append(
            {
                "id": ws.get("id"),
                "idx": ws.get("idx"),
                "name": ws.get("name"),
                "output": ws.get("output"),
                "active": bool(ws.get("is_active")),
                "focused": bool(ws.get("is_focused")),
                "urgent": bool(ws.get("is_urgent")),
                "active_window_id": ws.get("active_window_id"),
                "windows": sum(1 for w in wins if w.get("workspace_id") == ws.get("id")),
            }
        )
    return {"workspaces": out}


def list_outputs(a: dict) -> dict:
    focused = _kwin_focused_output(kwin_state())
    out = [dict(o, focused=o["name"] == focused) for o in _outputs().values()]
    out.sort(key=lambda o: (o["logical"]["x"], o["name"]))
    return {"outputs": out}


# ── acting ──────────────────────────────────────────────────────────────────


def _ok(**info) -> dict:
    return {"ok": True, **info}


def focus_window(a: dict) -> dict:
    _kwin_window_cmd("focusWindow", a["id"])
    return _ok(focused=a["id"])


def close_window(a: dict) -> dict:
    w = _kwin_window_cmd("closeWindow", a["id"])
    return _ok(closed=a["id"], app_id=w.get("app_id"), note="asked the app to close; it may show a save dialog")


def move_window_to_workspace(a: dict) -> dict:
    w = _window(a["id"])
    ws = _kwin_workspace(a["workspace"])
    kwin_send({"cmd": "moveToDesktop", "window": w["kwin_uuid"], "desktop": ws["kwin_desktop"], "focus": bool(a.get("focus"))})
    return _ok(window=a["id"], workspace=a["workspace"])


def move_window_to_monitor(a: dict) -> dict:
    w = _window(a["id"])
    out = _output_name(a["output"])
    kwin_send({"cmd": "moveToOutput", "window": w["kwin_uuid"], "output": out})
    return _ok(window=a["id"], output=out)


def fullscreen_window(a: dict) -> dict:
    _kwin_window_cmd("toggleFullscreen", a["id"])
    return _ok(window=a["id"], toggled="fullscreen")


def maximize_window(a: dict) -> dict:
    _kwin_window_cmd("toggleMaximize", a["id"])
    return _ok(window=a["id"], toggled="maximized")


def center_window(a: dict) -> dict:
    _kwin_window_cmd("center", a["id"])
    return _ok(window=a["id"])


def focus_workspace(a: dict) -> dict:
    kwin_send({"cmd": "focusDesktop", "desktop": _kwin_workspace(a["workspace"])["kwin_desktop"]})
    return _ok(workspace=a["workspace"])


def focus_output(a: dict) -> dict:
    out = _output_name(a["output"])
    kwin_send({"cmd": "focusOutput", "output": out})
    return _ok(output=out, note="focuses the topmost window there (none: nothing changes)")


def toggle_overview(a: dict) -> dict:
    state = a.get("state", "toggle")
    # KWin's Overview only toggles: open/close check its state first.
    is_open = bool(kwin_state().get("overview_open"))
    if state == "toggle" or (state == "open") != is_open:
        kwin_send({"cmd": "toggleOverview"})
    return _ok(overview=state, was_open=is_open)


def launch(a: dict) -> dict:
    cmd = a["command"]
    if any("\0" in c for c in cmd):
        raise ToolError("command: NUL bytes are not allowed")
    _spawn(cmd)
    return _ok(spawned=cmd, note="started in the session; use list_windows to find its window")


def _spawn(cmd: list[str]) -> None:
    """Start a program detached, in this (the session's) environment: KWin has no spawn."""
    _need_session()
    exe = shutil.which(cmd[0])
    if exe is None:
        raise ToolError(f"{cmd[0]} is not on PATH")
    subprocess.Popen([exe, *cmd[1:]], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)


def open_placed(a: dict) -> dict:
    """`loft open`: start a program, its windows to an Activity / desktop / display."""
    from . import openwin

    _need_session()
    if any("\0" in c for c in a["command"]):
        raise ToolError("command: NUL bytes are not allowed")
    placement = a.get("placement") or ""
    opts = {
        "command": a["command"],
        "activity": a.get("activity"),
        "desktop": a.get("desktop"),
        "monitor": a.get("monitor"),
        "fullscreen": placement == "fullscreen",
        "maximized": placement == "maximized",
        "size": a.get("size"),
        "position": a.get("position"),
        "keep_above": bool(a.get("keep_above")),
        "follow": bool(a.get("follow")),
        "app_id": a.get("app_id"),
        "count": a.get("count"),
        "ttl": a.get("ttl") or 30,
        "cwd": a.get("cwd"),
    }
    try:
        r = openwin.open_window(opts)
    except openwin.OpenError as e:
        raise ToolError(str(e)) from None
    return _ok(**r, summary=openwin.describe(r))


def spotlight_open(a: dict) -> dict:
    _spawn(["loft-launcher", "open"])
    return _ok(opened="spotlight")


# ── screenshots ─────────────────────────────────────────────────────────────


def png_size(data: bytes) -> tuple[int, int]:
    if data[:8] != b"\x89PNG\r\n\x1a\n" or data[12:16] != b"IHDR":
        raise ToolError("screenshot is not a PNG")
    return struct.unpack(">II", data[16:24])


def _shrink(png: bytes, max_width: int) -> bytes:
    """Scale a PNG down to max_width (ImageMagick, when on PATH)."""
    w, _ = png_size(png)
    if w <= max_width or not shutil.which("magick"):
        return png
    return run(["magick", "png:-", "-resize", f"{max_width}x>", "png:-"], input=png, timeout=30)


def _kwin_shot(*target: str) -> bytes:
    """`loft-kwin shot …` (KWin's ScreenShot2) → PNG bytes."""
    with tempfile.TemporaryDirectory(prefix="loft-mcp-") as d:
        path = Path(d) / "shot.png"
        run([kwin_bin(), "shot", *target, str(path)], timeout=30)
        return path.read_bytes()


def screenshot_output(a: dict) -> Image:
    outs = _outputs()
    name = _output_name(a["output"]) if a.get("output") else _kwin_focused_output(kwin_state())
    lo = (outs.get(name) or {}).get("logical")
    if not lo:
        raise ToolError(f"no output {name!r}")
    png = _shrink(_kwin_shot("screen", name), a.get("max_width", 1920))
    w, h = png_size(png)
    return Image(png, {"output": name, "region": [lo["x"], lo["y"], lo["width"], lo["height"]], "width": w, "height": h, "px_per_logical": round(w / max(lo["width"], 1), 4)})


def screenshot_window(a: dict) -> Image:
    # KWin renders the window alone (title bar included), on screen or not.
    w = _window(a["id"])
    png = _shrink(_kwin_shot("window", w["kwin_uuid"]), a.get("max_width", 1920))
    pw, ph = png_size(png)
    workspaces = {x["id"]: x for x in _workspaces()}
    rect = _window_rect(w, workspaces.get(w.get("workspace_id")), _outputs())
    return Image(png, {"window": w["id"], "method": "kwin-screenshot2", "region": rect, "width": pw, "height": ph, "note": "includes the title bar; region is the window's frame"})


# ── loft CLI ────────────────────────────────────────────────────────────────


class LoftCli:
    def __init__(self, dev: bool):
        self.dev = dev

    def __call__(self, *args: str, timeout: float = 60) -> str:
        # This same package, as `python3 cli/loft …` (what bin/loft runs).
        pkg = Path(__file__).resolve().parent
        argv = [sys.executable, "-B", str(pkg), *(["--dev"] if self.dev else []), *args]
        try:
            r = subprocess.run(argv, stdin=subprocess.DEVNULL, capture_output=True, timeout=timeout)
        except subprocess.TimeoutExpired:
            raise ToolError(f"loft {' '.join(args[:2])} timed out") from None
        out = r.stdout.decode(errors="replace").strip()
        if r.returncode != 0:
            err = r.stderr.decode(errors="replace").strip()
            raise ToolError(f"loft {' '.join(args)} failed ({r.returncode}): {(err or out)[-800:]}")
        return out

    def json(self, *args: str):
        out = self(*args)
        try:
            return json.loads(out)
        except ValueError:
            return {"output": out}


# crates/loft-config/src/window_rules.rs RULE_FIELDS (tests/test_mcp.py compares).
RULE_FIELDS = {
    "open-on-workspace",
    "open-on-output",
    "open-on-activity",
    "open-on-desktop",
    "open-maximized",
    "open-fullscreen",
    "open-size",
    "open-position",
    "keep-above",
    "follow",
    "glass",
    "opacity",
    "opacity-unfocused",
    "blur",
    "square-corners",
    "block-out-from",
    "match-app-id",
    "match-title",
    "exclude-app-id",
    "exclude-title",
}

APPEARANCE_KEYS = ("transparency", "blur", "terminals", "gtk")


def loft_tools(loft: LoftCli) -> list[Tool]:
    def windows_list(a):
        return loft.json("windows", "--json", "list")

    def windows_rule(a):
        args = []
        for k, v in (a.get("fields") or {}).items():
            if k not in RULE_FIELDS:
                raise ToolError(f"fields.{k}: unknown rule field (allowed: {', '.join(sorted(RULE_FIELDS))})")
            if isinstance(v, bool):
                v = "true" if v else "false"
            elif v is None:
                v = ""
            v = str(v)
            if "\n" in v or len(v) > 200:
                raise ToolError(f"fields.{k}: bad value")
            args.append(f"{k}={v}")
        return {"app_id": a["app_id"], "output": loft("windows", "rule", a["app_id"], *args)}

    def theme_list(a):
        packs = loft.json("theme", "list", "--json")
        if isinstance(packs, list):
            packs = [{"name": p.get("name"), "polarity": p.get("polarity")} for p in packs if isinstance(p, dict)]
        current = loft("theme", "current").splitlines()
        return {"current": current[0] if current else None, "themes": packs}

    def theme_apply(a):
        args = ["theme", "apply", a["name"]]
        if a.get("mode"):
            args += ["--mode", a["mode"]]
        return {"applied": a["name"], "output": loft(*args, timeout=120)}

    def appearance_get(a):
        return loft.json("appearance", "status", "--json")

    def appearance_set(a):
        pairs = []
        for k in APPEARANCE_KEYS:
            if k in a:
                v = a[k]
                pairs.append(f"{k}={v if isinstance(v, str) else f'{v:g}'}")
        if not pairs:
            raise ToolError(f"give at least one of {', '.join(APPEARANCE_KEYS)}")
        loft("appearance", "set", *pairs)
        return loft.json("appearance", "status", "--json")

    def keys_show(a):
        return loft.json("keys", "show", "--json")

    def keys_app(a):
        args = ["keys", "app", a["app_id"], "--json"]
        for field, flag in (("like", "--like"), ("unlike", "--unlike"), ("off", "--off"), ("on", "--on")):
            for v in a.get(field) or []:
                args += [flag, v]
        for k, v in (a.get("remap") or {}).items():
            if not re.match(KEY_COMBO, k):
                raise ToolError(f"remap.{k}: not a key combination (e.g. Super_L-k)")
            if v is None or v == "":
                args += ["--unmap", k]
            else:
                args += ["--remap", f"{k}={','.join(v) if isinstance(v, list) else v}"]
        if "leave_alone" in a:
            args.append("--leave-alone" if a["leave_alone"] else "--no-leave-alone")
        if a.get("reset"):
            args.append("--reset")
        return loft.json(*args)

    def keys_group(a):
        loft("keys", "group", a["id"], a["state"])
        return loft.json("keys", "group", a["id"])

    level = {"type": ["number", "string"], "minimum": 0, "maximum": 1, "pattern": r"^(theme|(0(\.\d+)?|1(\.0+)?)|\d{1,3}%)$"}
    return [
        Tool("loft_windows_list", "Loft's window settings: glass (translucency) on/off, apps kept opaque, and every per-app window rule. blur and square-corners are only saved: KWin has nothing to apply them with.", _obj({}), windows_list, read_only=True),
        Tool(
            "loft_windows_rule",
            "Show or edit Loft's per-app window rule for one exact app id (placement applies when windows open, the look at once). "
            "fields: open-on-activity (KDE Activity name), open-on-desktop (number or name), open-on-output (also a role: main/left/right/…), "
            "open-on-workspace (a desktop by name, older rules), open-maximized/open-fullscreen (bool), "
            "open-size (WxH or W%xH%), open-position (center|left|right|X,Y), keep-above, follow (bool), "
            "match-app-id / match-title / exclude-app-id / exclude-title (regex). "
            "glass (opaque|custom|native), with custom: opacity and opacity-unfocused (0-1); "
            "block-out-from (screencast|screen-capture: hidden from both). "
            "Saved but without effect on KWin: blur, square-corners. null/\"\" drops a field. No fields = show.",
            _obj(
                {
                    "app_id": {"type": "string", "pattern": APP_ID},
                    "fields": {"type": "object", "additionalProperties": {"type": ["string", "number", "boolean", "null"]}},
                },
                ["app_id"],
            ),
            windows_rule,
        ),
        Tool("loft_theme_list", "List installed Loft themes (name, light/dark) and the current one.", _obj({}), theme_list, read_only=True),
        Tool(
            "loft_theme_apply",
            "Apply a Loft theme by name (re-themes the shell, terminals, GTK …).",
            _obj({"name": {"type": "string", "pattern": r"^[A-Za-z0-9][A-Za-z0-9._@:-]{0,99}$"}, "mode": {"enum": ["light", "dark", "auto"]}}, ["name"]),
            theme_apply,
        ),
        Tool("loft_appearance_get", "Read Loft's Transparency / Blur dials (stored and effective values).", _obj({}), appearance_get, read_only=True),
        Tool(
            "loft_appearance_set",
            "Set Loft's appearance dials: transparency (0 solid … 0.5 theme … 1 clear), blur, terminals, gtk — each 0-1, a percentage, or \"theme\".",
            _obj({k: level for k in APPEARANCE_KEYS}),
            appearance_set,
        ),
        Tool(
            "loft_keys_show",
            "Loft's keyboard layer (macOS-style remaps run by xremap): every remap group (on/off, where set), the app classes "
            "(terminals, browsers, fileManagers, codeEditors, jetbrains …), per-app rules, apps left alone, and whether xremap reads the config.",
            _obj({}),
            keys_show,
            read_only=True,
        ),
        Tool(
            "loft_keys_app",
            "Fix how the keyboard behaves in one app (exact app id). With no other fields: show which remap groups reach it and why. "
            "like/unlike: join or leave app classes (e.g. a terminal Loft doesn't know → like [\"terminals\"]); off/on: turn groups off "
            "or back on in this app only; remap: the app's own remaps {\"Super_L-k\": \"Ctrl-k\"} (xremap key names; a list = a sequence; "
            "null drops one), which win over every group; leave_alone: no Loft remaps or window shortcuts at all in it; reset: drop its "
            "runtime rule first. Each change is checked before xremap reloads.",
            _obj(
                {
                    "app_id": {"type": "string", "pattern": APP_ID},
                    **{f: {"type": "array", "items": {"type": "string", "pattern": r"^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$"}, "maxItems": 20} for f in ("like", "unlike", "off", "on")},
                    "remap": {
                        "type": "object",
                        "maxProperties": 50,
                        "additionalProperties": {"type": ["string", "array", "null"], "items": {"type": "string", "pattern": KEY_COMBO}, "pattern": KEY_COMBO},
                    },
                    "leave_alone": {"type": "boolean"},
                    "reset": {"type": "boolean"},
                },
                ["app_id"],
            ),
            keys_app,
        ),
        Tool(
            "loft_keys_group",
            "Turn one of Loft's remap groups on or off everywhere (ids from loft_keys_show, e.g. symbols, text-editing); default = back to the configured default.",
            _obj({"id": {"type": "string", "pattern": r"^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$"}, "state": {"enum": ["on", "off", "default"]}}, ["id", "state"]),
            keys_group,
        ),
    ]


# ── Quickshell IPC ──────────────────────────────────────────────────────────


def shell_pid() -> int:
    """The running Loft shell's Quickshell instance: $LOFT_SHELL_PID, else the
    newest instance whose config is $LOFT_SHELL_PATH, else the newest Loft-like
    one (a src/shell.qml), else the only one."""
    _need_session()
    if os.environ.get("LOFT_SHELL_PID", "").isdigit():
        return int(os.environ["LOFT_SHELL_PID"])
    try:
        inst = json.loads(run(["quickshell", "list", "--all", "--json"], timeout=5) or b"[]")
    except ValueError:
        inst = []
    if not inst:
        raise ToolError("no Quickshell instance is running in this session (is the Loft shell up?)")
    inst.sort(key=lambda i: i.get("launch_time") or "", reverse=True)
    want = os.environ.get("LOFT_SHELL_PATH")
    for pick in (
        lambda i: want and Path(i.get("config_path", "")).parent == Path(want),
        lambda i: (Path(i.get("config_path", "")).parent / "services" / "Perf.qml").exists(),
        lambda i: len(inst) == 1,
    ):
        for i in inst:
            if pick(i):
                return int(i["pid"])
    raise ToolError("several Quickshell instances and none is the Loft shell; set LOFT_SHELL_PID")


def _qs(*args: str, timeout: float = 10) -> str:
    return run(["quickshell", "ipc", "--pid", str(shell_pid()), *args], timeout=timeout).decode(errors="replace")


def parse_ipc_show(text: str) -> dict[str, dict[str, dict]]:
    """`quickshell ipc show` → {target: {function: {"params": [(name, type)], "returns": type}}}."""
    out: dict[str, dict[str, dict]] = {}
    target = None
    for line in text.splitlines():
        m = re.match(r"^target (\S+)", line)
        if m:
            target = m.group(1)
            out[target] = {}
            continue
        m = re.match(r"^\s+function (\w+)\((.*)\): *(\S+)", line)
        if m and target:
            params = []
            for p in filter(None, (x.strip() for x in m.group(2).split(","))):
                name, _, typ = p.partition(":")
                params.append((name.strip(), typ.strip() or "string"))
            out[target][m.group(1)] = {"params": params, "returns": m.group(3)}
    return out


def shell_ipc_list(a: dict) -> dict:
    shown = parse_ipc_show(_qs("show"))
    targets = {}
    for t in sorted(shown):
        allowed = SHELL_ALLOW.get(t, frozenset())
        fns = {f: s for f, s in shown[t].items() if f in allowed}
        if fns:
            targets[t] = [f"{f}({', '.join(f'{n}: {ty}' for n, ty in s['params'])}): {s['returns']}" for f, s in sorted(fns.items())]
    return {"targets": targets, "note": "only these targets/functions may be called with shell_ipc_call"}


def _ipc_arg(v, typ: str, where: str) -> str:
    if typ == "bool":
        if isinstance(v, bool):
            return "true" if v else "false"
        if v in ("true", "false"):
            return v
    elif typ == "int":
        if isinstance(v, int) and not isinstance(v, bool) or isinstance(v, str) and re.fullmatch(r"-?\d{1,9}", v):
            return str(v)
    elif typ == "real":
        if isinstance(v, (int, float)) and not isinstance(v, bool):
            return f"{v:g}"
        if isinstance(v, str) and re.fullmatch(r"-?\d+(\.\d+)?", v):
            return v
    else:
        if isinstance(v, str) and len(v) <= 500 and "\0" not in v:
            return v
    raise ToolError(f"{where}: expected {typ}")


def shell_ipc_call(a: dict) -> dict:
    target, fn, args = a["target"], a["function"], a.get("args") or []
    if fn not in SHELL_ALLOW.get(target, frozenset()):
        raise ToolError(f"{target}.{fn} is not allowed (shell_ipc_list shows what is)")
    shown = parse_ipc_show(_qs("show"))
    sig = shown.get(target, {}).get(fn)
    if sig is None:
        raise ToolError(f"the running shell has no {target}.{fn} (module switched off?)")
    if len(args) != len(sig["params"]):
        want = ", ".join(f"{n}: {t}" for n, t in sig["params"]) or "no arguments"
        raise ToolError(f"{target}.{fn} takes ({want}), got {len(args)} argument(s)")
    argv = [_ipc_arg(v, t, f"args[{i}] ({n})") for i, (v, (n, t)) in enumerate(zip(args, sig["params"]))]
    out = _qs("call", target, fn, *argv).strip()
    try:
        value = json.loads(out) if out else None
    except ValueError:
        value = out
    return {"target": target, "function": fn, "result": value}


# ── the tool list ───────────────────────────────────────────────────────────


def _obj(props: dict, required: list[str] | None = None) -> dict:
    s = {"type": "object", "properties": props, "additionalProperties": False}
    if required:
        s["required"] = required
    return s


WID = {"type": "integer", "minimum": 1, "description": "window id (list_windows)"}
WS = {"type": ["integer", "string"], "minimum": 1, "maximum": 255, "minLength": 1, "maxLength": 100, "description": "workspace index (on the focused output) or name"}
OUT = {"type": "string", "pattern": OUTPUT, "description": "output connector (e.g. DP-4) or \"Make Model Serial\""}
MAXW = {"type": "integer", "minimum": 256, "maximum": 3840, "description": "max image width in px (default 1920)"}


def tools(dev: bool = False) -> list[Tool]:
    T = Tool
    return [
        T("list_windows", "List open windows: id, app_id, title, workspace, output, focused, size, rect.", _obj({"app_id": {"type": "string", "pattern": APP_ID}}), list_windows, read_only=True),
        T("focused_window", "The focused window (same fields as list_windows), or null.", _obj({}), focused_window, read_only=True),
        T("list_workspaces", "List workspaces per output: id, idx, name, active, focused, window count.", _obj({}), list_workspaces, read_only=True),
        T("list_outputs", "List displays: connector name, identity, logical position/size/scale, focused.", _obj({}), list_outputs, read_only=True),
        T("focus_window", "Focus a window by id (switches to its workspace/output).", _obj({"id": WID}, ["id"]), focus_window),
        T("close_window", "Ask a window to close (like clicking its close button; the app may prompt).", _obj({"id": WID}, ["id"]), close_window),
        T("move_window_to_workspace", "Move a window to a workspace (index or name); focus=true follows it.", _obj({"id": WID, "workspace": WS, "focus": {"type": "boolean"}}, ["id", "workspace"]), move_window_to_workspace),
        T("move_window_to_monitor", "Move a window to another display.", _obj({"id": WID, "output": OUT}, ["id", "output"]), move_window_to_monitor),
        T("fullscreen_window", "Toggle fullscreen for a window.", _obj({"id": WID}, ["id"]), fullscreen_window),
        T("maximize_window", "Toggle maximized for a window.", _obj({"id": WID}, ["id"]), maximize_window),
        T("center_window", "Center a window on its output.", _obj({"id": WID}, ["id"]), center_window),
        T("focus_workspace", "Switch to a workspace by index (on the focused output) or name.", _obj({"workspace": WS}, ["workspace"]), focus_workspace),
        T("focus_output", "Move focus to a display.", _obj({"output": OUT}, ["output"]), focus_output),
        T("toggle_overview", "Open, close or toggle the overview (KWin's Overview effect).", _obj({"state": {"enum": ["toggle", "open", "close"]}}), toggle_overview),
        T("launch", "Start a program in the desktop session: command as argv list, e.g. [\"foot\", \"-e\", \"htop\"].", _obj({"command": {"type": "array", "minItems": 1, "maxItems": 64, "items": {"type": "string", "minLength": 1, "maxLength": 4096}}}, ["command"]), launch),
        T(
            "open",
            "Start a program and send its windows (the whole process tree's, for ttl seconds) to a KDE Activity (by name), "
            "a desktop (number or name), a display (role: main/left/right/… or connector), full screen / maximized / a size; "
            "the user stays where they are unless follow. For agent terminals and dev sessions whose app id is shared.",
            _obj(
                {
                    "command": {"type": "array", "minItems": 1, "maxItems": 64, "items": {"type": "string", "minLength": 1, "maxLength": 4096}},
                    "activity": {"type": "string", "minLength": 1, "maxLength": 128},
                    "desktop": {"type": ["integer", "string"], "minimum": 1, "minLength": 1, "maxLength": 128},
                    "monitor": {"type": "string", "pattern": OUTPUT},
                    "placement": {"enum": ["fullscreen", "maximized", "normal"]},
                    "size": {"type": "string", "pattern": r"^\d{1,5}%?[xX]\d{1,5}%?$"},
                    "position": {"type": "string", "pattern": r"^(center|left|right|-?\d{1,5},-?\d{1,5})$"},
                    "keep_above": {"type": "boolean"},
                    "follow": {"type": "boolean"},
                    "app_id": {"type": "string", "minLength": 1, "maxLength": 256},
                    "count": {"type": "integer", "minimum": 0, "maximum": 32},
                    "ttl": {"type": "number", "minimum": 1, "maximum": 300},
                    "cwd": {"type": "string", "minLength": 1, "maxLength": 4096},
                },
                ["command"],
            ),
            open_placed,
        ),
        T("spotlight_open", "Open Loft's Spotlight launcher on the focused display.", _obj({}), spotlight_open),
        T("screenshot_output", "Screenshot a display (default: the focused one) as a PNG, scaled to max_width.", _obj({"output": OUT, "max_width": MAXW}), screenshot_output, read_only=True),
        T("screenshot_window", "Screenshot one window as a PNG, scaled to max_width (any window, on screen or not, title bar included).", _obj({"id": WID, "max_width": MAXW}, ["id"]), screenshot_window, read_only=True),
        *loft_tools(LoftCli(dev)),
        T("shell_ipc_list", "List the Loft shell's IPC targets and functions that shell_ipc_call may use, with signatures.", _obj({}), shell_ipc_list, read_only=True),
        T(
            "shell_ipc_call",
            "Call a Loft shell IPC function (island, controlcenter, settings, mixer, monitor, wallpaper, timers …); args match its signature.",
            _obj(
                {
                    "target": {"type": "string", "pattern": IDENT},
                    "function": {"type": "string", "pattern": IDENT},
                    "args": {"type": "array", "maxItems": 8, "items": {"type": ["string", "number", "boolean"]}},
                },
                ["target", "function"],
            ),
            shell_ipc_call,
        ),
    ]
