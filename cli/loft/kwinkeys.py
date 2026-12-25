"""Loft's keyboard shortcuts in a Plasma session (docs/KWIN.md §4, §5): the
binds in shortcuts/shell-binds.kdl.in, plus the user's changes from Settings →
Keyboard Shortcuts (<state>/overrides/desktop.json, loft-config's
shortcuts.rs), turned into a KWin script that registers one kglobalaccel shortcut per action.

KWin scripts can't run processes, so a shortcut's callback asks the user's
systemd to start `loft-plasma-key@<id>:<n>.service` (StartUnit over D-Bus, a
fresh instance per press so quick repeats aren't merged into one job). That
template unit runs `<out>/actions/<id>`, a shell script with the bind's
command. Window actions (toggle-overview, fullscreen-window,
close-window, …; WINDOW_ACTIONS) become KWin calls inside the script. Spotlight's keys
(`loft-launcher MODE`) skip the unit: loft-kwin's `dev.loft.Launcher` hands
walker's service the command line, with the unit as the fallback
(docs/KWIN.md §4.22).

The script and its shortcuts exist only while Loft's shell runs: the
loft-plasma-shell unit loads it after start and, on stop, unloads it and
unregisters every name in <out>/names from kglobalaccel, so kglobalshortcutsrc
keeps nothing of Loft's.

  loft keys kwin render --binds RENDERED.kdl --out DIR [--overrides desktop.json]
  loft keys kwin claim --names DIR/names     take Loft's keys off other shortcuts
  loft keys kwin release                     give them back

KWin repeats a held global shortcut (after the keyboard's repeat delay, at
its repeat rate) and runs the callback each time. The script keeps a bind's
`repeat=false` and `cooldown-ms`: a `repeat=false` bind skips triggers that follow the last one
within REPEAT_GAP_MS (a repeat), a cooldown bind skips those within its
cooldown. The shell gets the press and release itself from loft-kwin
(docs/KWIN.md §4.13) for the keys that need them (⌘Q held).

Mod and Super are both Meta here. The keyboard layer makes the window-manager
key (Caps Lock / Esc / Right Ctrl held) send Meta (keys.py), so it reaches
these shortcuts, and KWin can't tell Left or Right Super from it: a bind that
would clash with a window-manager one takes its parity.json `kdeKeys`, so
⌘H / ⌘M hide on Meta+Ctrl+Alt+H / M, not Meta+H (focus left).
"""

from __future__ import annotations

import json
import os
import re
import shlex
from dataclasses import dataclass, field
from pathlib import Path

SCRIPT_NAME = "loft-keys"
UNIT_PREFIX = "loft-plasma-key@"
# KWin's own action names (kglobalaccel component "kwin").
KWIN_CLOSE = "Window Close"
KWIN_OVERVIEW = "Overview"
# A trigger this soon after the previous one is a key repeat (KWin's default
# rate is 25/s, 40 ms apart). The first repeat comes after the repeat delay
# (600 ms by default) and isn't caught; the shell drops it (Compositor.
# shortcutRecent).
REPEAT_GAP_MS = 250
# Spotlight's keys (`loft-launcher MODE`) skip the unit: the script asks
# loft-kwin's `dev.loft.Launcher` (crates/loft-kwin/src/launcher.rs), which
# hands walker's service the command line at once (docs/KWIN.md §4.22). The
# modes it knows; any other loft-launcher command runs through the unit.
LAUNCHER_MODES = ("open", "emoji", "clipboard", "help")
LAUNCHER_BUS = "dev.loft.Launcher"
# KWin's window-operations menu (Alt+F3): Loft's window menu takes its keys
# (WINDOW_MENU below, docs/KWIN.md §4.4 "Alt+F3").
KWIN_WINDOW_OPS = "Window Operations Menu"
WINDOW_MENU_ID = "window-menu"
WINDOW_MENU_KEYS = "Alt+F3"

# Bind modifier → Qt. Qt's portable text orders them Meta, Ctrl, Alt, Shift.
QT_MODS = {
    "mod": "Meta",
    "super": "Meta",
    "win": "Meta",
    "iso_level3_shift": "Meta",
    "mod5": "Meta",
    "ctrl": "Ctrl",
    "control": "Ctrl",
    "alt": "Alt",
    "shift": "Shift",
}
QT_MOD_ORDER = ["Meta", "Ctrl", "Alt", "Shift"]

# xkb keysym names (case-insensitive) → QKeySequence
# portable text. Qt's xkb table (qxkbcommon.cpp) maps XF86LaunchA to
# Key_LaunchA, whose name is "Launch (A)".
QT_KEYS = {
    "period": ".",
    "comma": ",",
    "slash": "/",
    "backslash": "\\",
    "semicolon": ";",
    "apostrophe": "'",
    "grave": "`",
    "minus": "-",
    "equal": "=",
    "bracketleft": "[",
    "bracketright": "]",
    "space": "Space",
    "tab": "Tab",
    "escape": "Esc",
    "return": "Return",
    "backspace": "Backspace",
    "delete": "Del",
    "insert": "Ins",
    "home": "Home",
    "end": "End",
    "page_up": "PgUp",
    "prior": "PgUp",
    "page_down": "PgDown",
    "next": "PgDown",
    "left": "Left",
    "right": "Right",
    "up": "Up",
    "down": "Down",
    "print": "Print",
    "pause": "Pause",
    "menu": "Menu",
    "xf86monbrightnessup": "Monitor Brightness Up",
    "xf86monbrightnessdown": "Monitor Brightness Down",
    "xf86audioraisevolume": "Volume Up",
    "xf86audiolowervolume": "Volume Down",
    "xf86audiomute": "Volume Mute",
    "xf86audiomicmute": "Microphone Mute",
    "xf86audioplay": "Media Play",
    "xf86audiopause": "Media Pause",
    "xf86audiostop": "Media Stop",
    "xf86audionext": "Media Next",
    "xf86audioprev": "Media Previous",
    **{f"xf86launch{c.lower()}": f"Launch ({c})" for c in "0123456789ABCDEF"},
    **{f"f{n}": f"F{n}" for n in range(1, 36)},
}


# Shift + a key that types another symbol: KWin matches the shifted symbol
# without Shift (checked with KWin 6.8: Mod+Shift+5 fires `Meta+%`, never
# `Meta+Shift+5`; Mod+Shift+Period fires `Meta+>`). Letters keep Shift. This
# is the US layout, as the keysyms in shell-binds assume.
QT_SHIFTED = {
    "1": "!", "2": "@", "3": "#", "4": "$", "5": "%", "6": "^", "7": "&", "8": "*", "9": "(", "0": ")",
    ".": ">", ",": "<", "/": "?", ";": ":", "'": '"', "`": "~", "-": "_", "=": "+", "[": "{", "]": "}",
    "\\": "|",
}


class KwinKeysError(Exception):
    pass


@dataclass
class Bind:
    combo: str
    action: str
    args: list = field(default_factory=list)
    title: str | None = None
    origin: str = "shell-binds"
    # `repeat=false` and `cooldown-ms=N`.
    repeat: bool = True
    cooldown_ms: int = 0
    # The KWin key when it isn't qt_keys(combo) (parity.json `kdeKeys`).
    keys: str | None = None


@dataclass
class Action:
    id: str
    keys: str
    text: str
    # "exec": run `command` through the template unit; "kwin": `js` in the script.
    kind: str
    command: list[str] | None = None
    js: str | None = None
    combo: str = ""
    repeat: bool = True
    cooldown_ms: int = 0


# ── KDL (the subset shell-binds uses: one bind per line) ────────────────

_TOKEN = re.compile(r'\s*(?:(?P<str>"(?:[^"\\]|\\.)*")|(?P<word>[^\s;"=]+(?:=(?:"(?:[^"\\]|\\.)*"|[^\s;]+))?)|(?P<semi>;))')
_ESC = {"n": "\n", "t": "\t", "r": "\r", '"': '"', "\\": "\\", "/": "/"}


def _unquote(s: str) -> str:
    return re.sub(r"\\(.)", lambda m: _ESC.get(m.group(1), m.group(1)), s[1:-1])


def _value(v: str):
    if v.startswith('"'):
        return _unquote(v)
    if v in ("null", "#null"):
        return None
    if v in ("true", "#true"):
        return True
    if v in ("false", "#false"):
        return False
    try:
        return int(v)
    except ValueError:
        return v


def _tokens(text: str) -> list[tuple[str, str]]:
    out, pos = [], 0
    text = text.rstrip()
    while pos < len(text):
        m = _TOKEN.match(text, pos)
        if not m or m.end() == pos:
            raise KwinKeysError(f"can't parse {text[pos:]!r}")
        pos = m.end()
        kind = m.lastgroup or ""
        out.append((kind, m.group(kind) or ""))
    return out


_BIND_LINE = re.compile(r"^\s*(?P<combo>[A-Za-z0-9_+]+)(?P<props>[^{]*)\{(?P<body>.*)\}\s*$")


def parse_binds(text: str) -> list[Bind]:
    """The binds in the top-level `binds { }` section."""
    binds: list[Bind] = []
    inside = False
    for n, raw in enumerate(text.splitlines(), 1):
        line = raw.split("//", 1)[0] if not raw.lstrip().startswith("//") else ""
        stripped = line.strip()
        if not inside:
            if re.match(r"^binds\s*\{\s*$", line.rstrip()):
                inside = True
            continue
        if stripped == "}":
            inside = False
            continue
        if not stripped:
            continue
        # Comments after the body would be cut above; `//` inside a string
        # (a URL) is not expected in shell-binds.
        m = _BIND_LINE.match(raw)
        if not m:
            raise KwinKeysError(f"line {n}: not a one-line bind: {raw.strip()!r}")
        title = None
        repeat, cooldown = True, 0
        for kind, tok in _tokens(m.group("props")):
            if kind == "word" and "=" in tok:
                k, v = tok.split("=", 1)
                if k == "hotkey-overlay-title":
                    v = _value(v)
                    title = v if isinstance(v, str) else None
                elif k == "repeat":
                    repeat = _value(v) is not False
                elif k == "cooldown-ms":
                    v = _value(v)
                    cooldown = v if isinstance(v, int) and v > 0 else 0
        body = [t for t in _tokens(m.group("body"))]
        words = [(k, t) for k, t in body if k != "semi"]
        if not words:
            raise KwinKeysError(f"line {n}: empty action")
        action = words[0][1]
        args = [_value(t) for k, t in words[1:] if not (k == "word" and "=" in t)]
        binds.append(Bind(combo=m.group("combo"), action=action, args=args, title=title, repeat=repeat, cooldown_ms=cooldown))
    return binds


# ── Runtime changes (loft-config's overrides) ─────────────────────────────


def _norm(combo: str) -> str:
    """Order- and case-insensitive key for matching combos."""
    *mods, key = combo.split("+")
    return "+".join(sorted(m.lower() for m in mods) + [key.lower()])


def apply_overrides(binds: list[Bind], overrides: dict) -> list[Bind]:
    """Settings → Keyboard Shortcuts on top: a `disabled` key loses its bind, an
    action record (custom, or a moved default) replaces or adds one, `off`
    records are skipped. Records for keys Loft doesn't bind only matter when
    they carry an action. A moved default runs the default's command as it is
    now: the record holds the one from the day it was moved, with the store
    path of that Loft."""
    recs = overrides.get("binds") if isinstance(overrides, dict) else None
    if not isinstance(recs, dict):
        return list(binds)
    out = {_norm(b.combo): b for b in binds}
    order = [_norm(b.combo) for b in binds]
    defaults = dict(out)
    for combo, r in recs.items():
        if not isinstance(r, dict):
            continue
        k = _norm(combo)
        if r.get("disabled"):
            out.pop(k, None)
            continue
        if r.get("off") or not isinstance(r.get("action"), str):
            continue
        args = r.get("args")
        args = args if isinstance(args, list) else []
        origin = defaults.get(_norm(r["moved_from"])) if isinstance(r.get("moved_from"), str) else None
        if origin and origin.action == r["action"] and _same_command(origin.args, args):
            args = origin.args
        title = r.get("title")
        title = title if isinstance(title, str) else None
        props = r.get("props") if isinstance(r.get("props"), dict) else {}
        cooldown = props.get("cooldown-ms")
        if k not in out:
            order.append(k)
        out[k] = Bind(combo=combo, action=r["action"], args=list(args), title=title, origin="overrides",
                      repeat=props.get("repeat") is not False,
                      cooldown_ms=cooldown if isinstance(cooldown, int) and cooldown > 0 else 0)
    return [out[k] for k in order if k in out]


# ── Translation ─────────────────────────────────────────────────────────


def qt_keys(combo: str) -> str | None:
    """`Mod+Shift+R` → `Meta+Shift+R` (QKeySequence portable text), None when
    the key has no Qt name here (mouse/wheel triggers, unknown keysyms)."""
    *mods, key = combo.split("+")
    qmods = set()
    for m in mods:
        q = QT_MODS.get(m.strip().lower())
        if q is None:
            return None
        qmods.add(q)
    k = key.strip()
    if len(k) == 1 and k.isalnum():
        qk = k.upper()
    else:
        qk = QT_KEYS.get(k.lower())
        if qk is None:
            return None
    if "Shift" in qmods and qk in QT_SHIFTED:
        qmods.discard("Shift")
        qk = QT_SHIFTED[qk]
    return "+".join([m for m in QT_MOD_ORDER if m in qmods] + [qk])


def _slug(s: str) -> str:
    return re.sub(r"[^a-z0-9]+", "-", s.lower()).strip("-")[:48] or "action"


def _ipc_args(args: list) -> list[str] | None:
    """The `<target> <function> [args]` of a `quickshell ipc … call` command."""
    for i, a in enumerate(args):
        if a == "call" and i > 0 and "ipc" in args[:i]:
            return [str(x) for x in args[i + 1 :]]
    return None


def _same_command(a: list, b: list) -> bool:
    """Whether two spawn commands are the same but for where Loft is
    installed: the same IPC call, quit guard or program with its arguments."""
    if a == b:
        return True
    if not a or not b:
        return False
    if "loft-quit" in a or "loft-quit" in b:
        return "loft-quit" in a and "loft-quit" in b
    ia, ib = _ipc_args(a), _ipc_args(b)
    if ia is not None or ib is not None:
        return ia == ib
    return Path(str(a[0])).name == Path(str(b[0])).name and a[1:] == b[1:]


def _base_id(b: Bind) -> str:
    if b.action == "spawn":
        ipc = _ipc_args(b.args)
        if b.args and b.args[0] == "sh" and "loft-quit" in b.args:
            return "quit"
        if ipc and b.origin == "spaces":
            return _slug("-".join(ipc))  # spaces-focus-3, spaces-movewindow-3
        if ipc:
            return _slug("-".join(ipc[:2]))
        if b.args and str(b.args[0]).endswith("loft-launcher"):
            return _slug("launcher-" + "-".join(str(a) for a in b.args[1:2]))
        if b.title:
            return _slug(b.title)
        return _slug(Path(str(b.args[0])).name if b.args else "spawn")
    return _slug(b.action)


# The quit guard's fallback in shortcuts saved while Loft still ran on niri.
_NIRI_CLOSE = "niri msg action close-window"
_KWIN_CLOSE_SH = f"qdbus org.kde.kglobalaccel /component/kwin org.kde.kglobalaccel.Component.invokeShortcut {shlex.quote(KWIN_CLOSE)}"


def _command(b: Bind) -> list[str]:
    return [str(a).replace(_NIRI_CLOSE, _KWIN_CLOSE_SH) for a in b.args]


def _kwin_js(action: str) -> str | None:
    if action == "toggle-overview":
        return f'loftKwin("{KWIN_OVERVIEW}");'
    if action == "close-window":
        return "var w = workspace.activeWindow; if (w) w.closeWindow();"
    if action in WINDOW_ACTIONS:
        return WINDOW_ACTIONS[action][0] + ";"
    return None


def translate(binds: list[Bind]) -> tuple[list[Action], list[str]]:
    """(actions, skipped reasons). Binds whose keys collapse to the same Qt
    sequence (Mod+Space and Super+Space are both Meta+Space) keep the first."""
    actions: list[Action] = []
    skipped: list[str] = []
    seen_keys: dict[str, str] = {}
    ids: set[str] = set()
    # Titles by command, so a `hotkey-overlay-title=null` twin is named too.
    titles: dict[str, str] = {}
    for b in binds:
        if b.title:
            titles.setdefault(json.dumps([b.action, b.args]), b.title)
    for b in binds:
        keys = b.keys or qt_keys(b.combo)
        if keys is None:
            skipped.append(f"{b.combo}: no Qt key name")
            continue
        if keys in seen_keys:
            if seen_keys[keys] != b.combo:
                skipped.append(f"{b.combo}: same key as {seen_keys[keys]} here ({keys})")
            continue
        if b.action == "spawn":
            if not b.args:
                skipped.append(f"{b.combo}: spawn without a command")
                continue
            kind, command, js = "exec", _command(b), None
        else:
            js = _kwin_js(b.action)
            if js is None:
                skipped.append(f"{b.combo}: KWin has no `{b.action}`")
                continue
            kind, command = "kwin", None
        base = _base_id(b)
        aid, n = base, 2
        while aid in ids:
            aid, n = f"{base}-{n}", n + 1
        ids.add(aid)
        seen_keys[keys] = b.combo
        title = b.title or titles.get(json.dumps([b.action, b.args])) or (WINDOW_ACTIONS.get(b.action) or (None, None))[1] or aid
        actions.append(
            Action(id=aid, keys=keys, text=f"Loft: {title}", kind=kind, command=command, js=js, combo=b.combo,
                   repeat=b.repeat, cooldown_ms=b.cooldown_ms)
        )
    return actions, skipped


# ── Output ──────────────────────────────────────────────────────────────


def _js_str(s: str) -> str:
    return json.dumps(s, ensure_ascii=False)


# The window keys that move and size the active window (WINDOW_ACTIONS):
# Mod+C centers it in its output's work area, Mod+W gives it the next of
# the preset widths (LOFT_PRESETS). A resize lands when the client acks
# it, so a quick second press reads the size it asked for (loftFrame), as
# loft-kwin's bridge does. Mod+W keeps the window's height and place on the
# vertical axis. A window flush with the left or right edge of the work area
# (quick-tiled to that side, or sized there by an earlier Mod+W) stays on
# that side and grows from it; any other is centered horizontally.
_WINDOW_JS = """\
var loftAsked = {};
function loftWindow() {
    var w = workspace.activeWindow;
    return w && w.normalWindow && !w.fullScreen ? w : null;
}
function loftArea(w) {
    return workspace.clientArea(KWin.MaximizeArea, w.output, workspace.currentDesktop);
}
function loftFrame(w) {
    var a = loftAsked["" + w.internalId];
    if (a && Date.now() - a.at < 1000) return a.rect;
    var f = w.frameGeometry;
    return { x: f.x, y: f.y, width: f.width, height: f.height };
}
function loftPlace(w, x, y, width, height) {
    if (w.maximizeMode !== 0) w.setMaximize(false, false);
    if (w.tile) w.tile = null;
    var r = { x: Math.round(x), y: Math.round(y), width: Math.round(width), height: Math.round(height) };
    loftAsked["" + w.internalId] = { rect: r, at: Date.now() };
    w.frameGeometry = r;
}
function loftFullscreen() {
    var w = workspace.activeWindow;
    if (w) w.fullScreen = !w.fullScreen;
}
function loftCenter() {
    var w = loftWindow();
    if (!w || !w.moveable || w.maximizeMode === 3) return;
    var a = loftArea(w), f = loftFrame(w);
    var width = Math.min(f.width, a.width), height = Math.min(f.height, a.height);
    loftPlace(w, a.x + (a.width - width) / 2, a.y + (a.height - height) / 2, width, height);
}
function loftPresetWidth() {
    var w = loftWindow();
    if (!w || !w.resizeable) return;
    var a = loftArea(w), f = loftFrame(w);
    var widths = LOFT_PRESETS.map(function (p) {
        return Math.round(Math.min(a.width, typeof p === "number" ? a.width * p : p.fixed));
    });
    // The next preset wider than the window, else the first.
    var next = widths.filter(function (x) { return x > f.width + 2; }).sort(function (p, q) { return p - q; })[0];
    if (next === undefined) next = Math.min.apply(null, widths);
    // Flush with one side of the work area (quick-tiled there, or widened
    // from there before): it stays on that side.
    var left = Math.abs(f.x - a.x) <= 1, right = Math.abs(f.x + f.width - a.x - a.width) <= 1;
    var side = left && !right ? -1 : right && !left ? 1 : 0;
    var x = side < 0 ? a.x : side > 0 ? a.x + a.width - next : a.x + (a.width - next) / 2;
    loftPlace(w, x, f.y, next, f.height);
}
"""


def render_js(actions: list[Action], presets: list | None = None) -> str:
    lines = [
        "// Loft's shortcuts in a Plasma session. Generated by `loft keys kwin`",
        "// (cli/loft/kwinkeys.py) from shortcuts/shell-binds.kdl.in and Settings →",
        "// Keyboard Shortcuts; loaded by loft-plasma-shell.service while Loft runs.",
        "// KWin scripts can't run processes: the user's systemd runs the command",
        f"// (`{UNIT_PREFIX}<id>:<n>.service`, a new instance per press).",
        "// The preset widths (Mod+W): a proportion, or {fixed: px}.",
        f"var LOFT_PRESETS = {json.dumps(presets or DEFAULT_PRESETS)};",
        *_WINDOW_JS.splitlines(),
    ]
    lines += [
        "var loftSeq = Date.now() % 1000000;",
        "function loftRun(id) {",
        "    loftSeq += 1;",
        '    callDBus("org.freedesktop.systemd1", "/org/freedesktop/systemd1",',
        '        "org.freedesktop.systemd1.Manager", "StartUnit",',
        f'        {_js_str(UNIT_PREFIX)} + id + ":" + loftSeq + ".service", "replace");',
        "}",
        "function loftKwin(name) {",
        '    callDBus("org.kde.kglobalaccel", "/component/kwin",',
        '        "org.kde.kglobalaccel.Component", "invokeShortcut", name);',
        "}",
        "// KWin runs a callback again on every key repeat. A bind's repeat=false:",
        f"// a trigger within {REPEAT_GAP_MS} ms of the last one is a repeat. cooldown-ms: at",
        "// most one run per cooldown.",
        "var loftLast = {};",
        "function loftOnce(id) {",
        "    var now = Date.now(), last = loftLast[id] || 0;",
        "    loftLast[id] = now;",
        f"    return now - last >= {REPEAT_GAP_MS};",
        "}",
        "function loftCooldown(id, ms) {",
        "    var now = Date.now();",
        "    if (now - (loftLast[id] || 0) < ms) return false;",
        "    loftLast[id] = now;",
        "    return true;",
        "}",
        "// Spotlight: loft-kwin hands walker's service the command line (no",
        "// process per key). callDBus never calls back on an error, so ask first",
        "// whether loft-kwin's launcher is there; without it, or when walker",
        "// didn't take it, the unit runs `loft-launcher MODE` as for any key.",
        "function loftLauncher(id, mode) {",
        '    callDBus("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",',
        f'        "NameHasOwner", {_js_str(LAUNCHER_BUS)}, function (has) {{',
        "            if (!has) {",
        "                loftRun(id);",
        "                return;",
        "            }",
        f'            callDBus({_js_str(LAUNCHER_BUS)}, "/Launcher", {_js_str(LAUNCHER_BUS)}, "Open", mode,',
        "                function (ok) { if (!ok) loftRun(id); });",
        "        });",
        "}",
        "// Loft's window menu for the active window (loft-kwin's bridge script",
        "// opens it under the green bead); KWin's own when loft-kwin isn't there.",
        "function loftWindowMenu() {",
        '    callDBus("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",',
        '        "NameHasOwner", "dev.loft.KWinBridge", function (has) {',
        "            if (has)",
        '                callDBus("dev.loft.KWinBridge", "/Bridge", "dev.loft.KWinBridge", "Command",',
        '                    JSON.stringify({ cmd: "windowMenu" }));',
        "            else",
        "                workspace.slotWindowOperations();",
        "        });",
        "}",
    ]
    for a in actions:
        mode = launcher_mode(a)
        if mode is not None:
            body = f"loftLauncher({_js_str(a.id)}, {_js_str(mode)});"
        else:
            body = f"loftRun({_js_str(a.id)});" if a.kind == "exec" else a.js
        if not a.repeat:
            body = f"if (loftOnce({_js_str(a.id)})) {{ {body} }}"
        elif a.cooldown_ms:
            body = f"if (loftCooldown({_js_str(a.id)}, {a.cooldown_ms})) {{ {body} }}"
        lines.append(
            f"registerShortcut({_js_str(name_of(a))}, {_js_str(a.text)}, {_js_str(a.keys)}, function () {{ {body} }});"
        )
    return "\n".join(lines) + "\n"


def launcher_mode(a: Action) -> str | None:
    """`loft-launcher [MODE]` → MODE ("open" without one), for the modes
    loft-kwin's launcher takes; None for anything else."""
    if a.kind != "exec" or not a.command or Path(str(a.command[0])).name != "loft-launcher":
        return None
    if len(a.command) > 2:
        return None
    mode = str(a.command[1]) if len(a.command) == 2 else "open"
    return mode if mode in LAUNCHER_MODES else None


def name_of(a: Action) -> str:
    """The kglobalaccel action name (component "kwin")."""
    return f"loft-{a.id}"


def write(out: Path, actions: list[Action], presets: list | None = None) -> None:
    """<out>/loft-keys.js, <out>/actions/<id> (the commands), <out>/names (to
    unregister on stop), <out>/actions.json (for people and tests)."""
    out.mkdir(parents=True, exist_ok=True)
    adir = out / "actions"
    adir.mkdir(exist_ok=True)
    for old in adir.iterdir():
        old.unlink()
    for a in actions:
        if a.kind == "exec" and a.command:
            (adir / a.id).write_text("exec " + shlex.join(a.command) + "\n")
    (out / f"{SCRIPT_NAME}.js").write_text(render_js(actions, presets))
    (out / "names").write_text("".join(name_of(a) + "\n" for a in actions))
    (out / "actions.json").write_text(
        json.dumps(
            [{"id": a.id, "name": name_of(a), "keys": a.keys, "from": a.combo, "text": a.text, "kind": a.kind,
              "command": a.command} for a in actions],
            indent=2,
            ensure_ascii=False,
        )
        + "\n"
    )


def stale(old: Path, new: Path) -> list[str]:
    """The names `old` (a directory `write` wrote) registered that `new` drops
    or has on another key. kglobalaccel remembers a registered name's key, so
    these must be unregistered before `new` is loaded."""

    def keys(d: Path) -> dict[str, str]:
        return {a["name"]: a["keys"] for a in json.loads((d / "actions.json").read_text())}

    now = keys(new)
    return [name for name, k in keys(old).items() if now.get(name) != k]


# Spaces under KWin are the user's KDE Activities (docs/KWIN.md §4.2), and
# KDE's own keys for them stay KDE's: Meta+1…9/0 are kactivitymanagerd's
# "Switch to activity" shortcuts, Meta+Ctrl+←/→ (what ⌃←/→ sends through the
# keyboard layer) KWin's "Switch One Desktop to the Left/Right" — the virtual
# desktops inside the Activity, as ⌃←/→ steps Spaces on macOS. So Loft binds
# neither here, and never takes a key from these components.
KDE_OWNED_IPC = (["spaces", "prev"], ["spaces", "next"])
PROTECTED_COMPONENTS = {"ActivityManager"}
# Loft actions that give their key up when another action has it, instead of
# taking it: ⌘⇧N (move to Space N) is only Loft's where KDE binds nothing.
YIELD_PREFIXES = ("loft-spaces-movewindow-",)


def space_binds(binds: list[Bind]) -> list[Bind]:
    """Spaces (docs/KWIN.md §4.2): Mod+1…9 (switch)
    stay KDE's own "Switch to activity" shortcuts; only Mod+Shift+1…9, 0 go to
    the shell (`spaces moveWindow N`: the Space whose KDE key is Meta+N), with
    the IPC command of shell-binds' own `spaces` binds. Each yields to a KDE
    action that has the same key (`claim`)."""
    proto = next((b for b in binds if b.action == "spawn" and (_ipc_args(b.args) or [""])[0] == "spaces"), None)
    if proto is None:
        return []
    ipc = _ipc_args(proto.args) or []
    prefix = proto.args[: len(proto.args) - len(ipc)]
    return [
        Bind(combo=f"Mod+Shift+{n}", action="spawn", args=[*prefix, "spaces", "moveWindow", str(n)],
             title=f"Move Window to Space {n}", origin="spaces")
        for n in [*range(1, 10), 0]
    ]


def kde_owned(b: Bind) -> bool:
    """A shell bind that KDE does itself under KWin (⌃←/→: desktops)."""
    ipc = _ipc_args(b.args) if b.action == "spawn" else None
    return bool(ipc) and any(ipc[: len(k)] == list(k) for k in KDE_OWNED_IPC)


def window_menu_action(taken: set[str]) -> Action | None:
    """Loft's window menu on KWin's Window Operations Menu key (Alt+F3; `claim`
    moves it to whatever key that action has). None when a bind of the user's
    already uses Alt+F3."""
    if WINDOW_MENU_KEYS in taken:
        return None
    return Action(id=WINDOW_MENU_ID, keys=WINDOW_MENU_KEYS, text="Loft: Window Menu", kind="kwin",
                  js="loftWindowMenu();", combo="Alt+F3")


# The window actions of shell-binds and of people's saved shortcuts, by their
# names there (they date from niri, so they speak of columns), as KWin does
# them (docs/KWIN.md §4.5): the JS call and the title. Focus is KWin's "Switch
# to Window to the Left/Below/Above/Right" (directional, across outputs), and
# move is its quick tile to that half (a second press at an output's edge moves
# the window to the next output). maximize-column is KWin's maximize toggle,
# fullscreen-window its fullscreen toggle; center-column and
# switch-preset-column-width move and size the active window in its output's
# work area (loftCenter / loftPresetWidth in the script). The workspace slots
# are KWin 6.8's WorkspaceWrapper.
WINDOW_ACTIONS = {
    "focus-column-left": ("workspace.slotSwitchWindowLeft()", "Focus Window Left"),
    "focus-column-right": ("workspace.slotSwitchWindowRight()", "Focus Window Right"),
    "focus-window-or-workspace-down": ("workspace.slotSwitchWindowDown()", "Focus Window Below"),
    "focus-window-or-workspace-up": ("workspace.slotSwitchWindowUp()", "Focus Window Above"),
    "move-column-left": ("workspace.slotWindowQuickTileLeft()", "Move Window Left (Tile Left)"),
    "move-column-right": ("workspace.slotWindowQuickTileRight()", "Move Window Right (Tile Right)"),
    "move-window-down-or-to-workspace-down": ("workspace.slotWindowQuickTileBottom()", "Move Window Down (Tile Bottom)"),
    "move-window-up-or-to-workspace-up": ("workspace.slotWindowQuickTileTop()", "Move Window Up (Tile Top)"),
    "maximize-column": ("workspace.slotWindowMaximize()", "Maximize Window"),
    "fullscreen-window": ("loftFullscreen()", "Full Screen"),
    "center-column": ("loftCenter()", "Center Window"),
    "switch-preset-column-width": ("loftPresetWidth()", "Next Preset Width"),
}

# The widths Mod+W steps through (Settings → Windows can change them,
# <state>/overrides/desktop.json `layout.preset-column-widths`): a number is a
# proportion of the work area's width, {"fixed": N} N logical pixels.
DEFAULT_PRESETS: list = [0.33333, 0.5, 0.66667]


def presets_of(overrides: dict | None) -> list:
    """The preset widths Mod+W cycles through: the user's (overrides), else
    the defaults. Each a proportion (float) or {"fixed": px}; bad entries are
    dropped."""
    layout = overrides.get("layout") if isinstance(overrides, dict) else None
    raw = layout.get("preset-column-widths") if isinstance(layout, dict) else None
    out = []
    for p in raw if isinstance(raw, list) else []:
        if isinstance(p, (int, float)) and not isinstance(p, bool) and 0 < p <= 1:
            out.append(float(p))
        elif isinstance(p, dict) and isinstance(p.get("fixed"), (int, float)) and p["fixed"] > 0:
            out.append({"fixed": int(p["fixed"])})
    return out or list(DEFAULT_PRESETS)


def plasma_keys() -> dict[str, str]:
    """{normalized combo: KWin key} for binds that take another key than their
    combo's (parity.json `kdeKeys`): ⌘H / ⌘M hide are Super+H / Super+M, which
    would be Meta+H, the window-manager key's focus left, so the keyboard
    layer sends them as Meta+Ctrl+Alt+H / M instead."""
    from . import parity

    return {_norm(c): k for c, k in parity.kde_keys(parity.load()).items()}


def build(binds_text: str, overrides: dict | None = None) -> tuple[list[Action], list[str]]:
    binds = parse_binds(binds_text)
    kde = [f"{b.combo}: KDE's own here (desktops inside the Activity)" for b in binds if kde_owned(b)]
    binds = [b for b in binds if not kde_owned(b)]
    moved = plasma_keys()
    for b in binds:
        b.keys = moved.get(_norm(b.combo))
    # After shell-binds, before the user's changes: a moved or disabled key wins.
    binds = binds + space_binds(binds)
    if overrides:
        binds = apply_overrides(binds, overrides)
    actions, skipped = translate(binds)
    wm = window_menu_action({a.keys for a in actions})
    if wm is not None and wm.id not in {a.id for a in actions}:
        actions.append(wm)
    return actions, kde + skipped


# ── Keys other actions hold (record + revert) ───────────────────────────
#
# kglobalaccel accepts a key that another action already has, and then the
# other one wins (checked with KWin 6.8: Meta+I opened System Settings, not
# the Island). So while Loft runs, the keys it binds are taken off their other
# owners (KWin's Walk Through Windows, Window Close, Switch One Desktop…,
# plasmashell, System Settings, emojier …) and given back when it stops. The
# record lives in Loft's state dir, not the runtime dir, so a session that
# ended without a stop job is still put right at the next start (of Loft's
# shell or of plasmashell).

KGA = "org.kde.kglobalaccel"
KGA_IFACE = "org.kde.KGlobalAccel"
COMP_IFACE = "org.kde.kglobalaccel.Component"


class Busctl:
    """kglobalaccel over `busctl` (the session bus, or --address)."""

    def __init__(self, address: str | None = None, busctl: str = "busctl"):
        self.base = [busctl, f"--address={address}"] if address else [busctl, "--user"]

    def _call(self, path: str, iface: str, method: str, *sig_args: str):
        import subprocess

        out = subprocess.run(
            [*self.base, "--json=short", "call", KGA, path, iface, method, *sig_args],
            check=True, capture_output=True, text=True,
        ).stdout.strip()
        return json.loads(out)["data"] if out else None

    def components(self) -> list[str]:
        return list(self._call("/kglobalaccel", KGA_IFACE, "allComponents")[0])

    def infos(self, path: str) -> list[list]:
        """(action, actionFriendly, component, componentFriendly, context,
        contextFriendly, keys, defaultKeys) per action."""
        return [list(i) for i in self._call(path, COMP_IFACE, "allShortcutInfos")[0]]

    def keys(self, action_id: list[str]) -> list[list[int]]:
        """The action's key sequences, each as its keys (a QKeySequence comes
        as four ints, 0 past its length)."""
        raw = self._call("/kglobalaccel", KGA_IFACE, "shortcutKeys", "as", str(len(action_id)), *action_id)[0]
        out = []
        for seq in raw:
            seq = seq[0] if seq and isinstance(seq[0], list) else seq
            ks = [int(k) for k in seq if int(k)]
            if ks:
                out.append(ks)
        return out

    def set_foreign(self, action_id: list[str], keys: list[list[int]]) -> None:
        args = ["asa(ai)", str(len(action_id)), *action_id, str(len(keys))]
        for k in keys:
            args += [str(len(k)), *map(str, k)]
        self._call("/kglobalaccel", KGA_IFACE, "setForeignShortcutKeys", *args)


def _read_record(path: Path) -> list[dict]:
    try:
        data = json.loads(path.read_text())
    except (OSError, json.JSONDecodeError):
        return []
    return [r for r in data if isinstance(r, dict) and isinstance(r.get("id"), list)] if isinstance(data, list) else []


def _write_record(path: Path, taken: list[dict]) -> None:
    """The whole record or the old one, never half of it; none left: no file."""
    if not taken:
        path.unlink(missing_ok=True)
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(f".{path.name}.{os.getpid()}")
    tmp.write_text(json.dumps(taken, indent=2) + "\n")
    os.replace(tmp, path)


def give_back_protected(bus, record: Path) -> list[dict]:
    """Older Loft builds took KDE's activity keys (ActivityManager's "Switch to
    activity …") for their own Spaces: give those back and drop them from the
    record, so the next release can't take them away again either."""
    taken = _read_record(record)
    back = [t for t in taken if t["id"][0] in PROTECTED_COMPONENTS]
    if not back:
        return []
    done = _give_back(bus, back)
    _write_record(record, [t for t in taken if t not in done])
    return done


def _give_back(bus, entries: list[dict]) -> list[dict]:
    """The entries whose action has its keys again; one that fails doesn't
    keep the others from theirs."""
    done = []
    for t in entries:
        try:
            bus.set_foreign(t["id"], [list(k) for k in t.get("keys", [])])
            done.append(t)
        except Exception as e:
            print(f"loft keys kwin: couldn't give {t['id'][:2]} its keys back: {e}")
    return done


def _is_default_context(r) -> bool:
    return r[4] in ("", "default")


def claim(bus, names: set[str], record: Path) -> list[dict]:
    """Take Loft's keys (those of the `kwin` actions in `names`) off every
    other action that has one; append what was taken to `record` (an action
    already in it keeps its first, original keys). Returns the new entries.

    Never from PROTECTED_COMPONENTS (KDE's Activities): a key one of those
    has stays theirs (and KDE's action wins it). A Loft action in
    YIELD_PREFIXES whose key another action has gives its key up instead."""
    give_back_protected(bus, record)
    infos = {path: bus.infos(path) for path in bus.components()}
    taken = _read_record(record)
    _adopt_window_ops_keys(bus, infos, names, taken)
    rows = [r for rs in infos.values() for r in rs]
    is_ours = lambda r: r[2] == "kwin" and r[0] in names  # noqa: E731
    held: set[int] = {int(k) for r in rows if not is_ours(r) and _is_default_context(r) for k in r[6] if int(k)}
    kde: set[int] = {int(k) for r in rows if r[2] in PROTECTED_COMPONENTS for k in r[6] if int(k)}
    ours: set[int] = set()
    for r in rows:
        if not is_ours(r):
            continue
        keys = {int(k) for k in r[6] if int(k)}
        if r[0].startswith(YIELD_PREFIXES) and keys & held:
            bus.set_foreign([r[2], r[0], r[3], r[1]], [])
            print(f"left {r[1]} without a key: another shortcut has it")
            continue
        ours.update(keys - kde)
    known = {tuple(t["id"][:2]) for t in taken}
    new: list[dict] = []
    for r in rows:
        action, friendly, comp, comp_friendly = r[0], r[1], r[2], r[3]
        if is_ours(r) or comp in PROTECTED_COMPONENTS or not ours.intersection(int(k) for k in r[6]):
            continue
        if not _is_default_context(r):
            continue
        aid = [comp, action, comp_friendly, friendly]
        keys = bus.keys(aid)
        keep = [k for k in keys if not (len(k) == 1 and k[0] in ours)]
        entry = {"id": aid, "keys": keys}
        if tuple(aid[:2]) not in known:
            taken.append(entry)
            known.add(tuple(aid[:2]))
            # Before the key goes: stopped here, release still gives it back.
            _write_record(record, taken)
        new.append(entry)
        bus.set_foreign(aid, keep)
    return new


def _adopt_window_ops_keys(bus, infos: dict, names: set[str], taken: list[dict]) -> None:
    """Loft's Window Menu gets the keys KWin's Window Operations Menu has (the
    user may have moved it off Alt+F3), or had before an earlier claim took
    them (the record). `infos` is updated so claim takes those keys next."""
    ours_name = f"loft-{WINDOW_MENU_ID}"
    if ours_name not in names:
        return
    mine = ops = None
    for rows in infos.values():
        for r in rows:
            if r[2] == "kwin" and r[0] == ours_name:
                mine = r
            elif r[2] == "kwin" and r[0] == KWIN_WINDOW_OPS:
                ops = r
    if mine is None or ops is None:
        return
    rec = next((t for t in taken if t["id"][:2] == ["kwin", KWIN_WINDOW_OPS]), None)
    want = [list(k) for k in rec["keys"]] if rec else bus.keys([ops[2], ops[0], ops[3], ops[1]])
    if not want:
        return  # the user cleared it: keep Alt+F3
    if sorted(want) == sorted([int(k)] for k in mine[6] if int(k)):
        return
    bus.set_foreign([mine[2], mine[0], mine[3], mine[1]], want)
    mine[6] = [k[0] for k in want]


def give_back_unused(bus, names: set[str], record: Path) -> list[dict]:
    """After a change of Loft's shortcuts: the keys `claim` took that no Loft
    action (`names`) has any more go back; the rest stays taken."""
    ours = {
        int(k)
        for path in bus.components()
        for r in bus.infos(path)
        if r[2] == "kwin" and r[0] in names
        for k in r[6]
    }
    taken = _read_record(record)
    back = []
    for t in list(taken):
        free = [list(k) for k in t["keys"] if not (len(k) == 1 and k[0] in ours)]
        has = bus.keys(t["id"])
        if all(k in has for k in free):
            continue
        if not _give_back(bus, [{"id": t["id"], "keys": free}]):
            continue
        back.append(t)
        if len(free) == len(t["keys"]):
            taken.remove(t)
    _write_record(record, taken)
    return back


def release(bus, record: Path) -> list[dict]:
    """Give the recorded keys back and forget them. What couldn't be given
    back stays recorded for the next time."""
    taken = _read_record(record)
    done = _give_back(bus, taken)
    _write_record(record, [t for t in taken if t not in done])
    return done


def overrides_file(state_dir: Path) -> Path:
    """Where Settings → Keyboard Shortcuts saves (loft-config). Until
    loft-config first runs, that is still the file from Loft's niri days,
    which it migrates (crates/loft-config/src/state.rs)."""
    new = state_dir / "overrides" / "desktop.json"
    old = new.with_name("niri.json")
    return old if old.exists() and not new.exists() else new


def add_parser(sub, state_dir_of) -> None:
    k = sub.add_parser("kwin", help="Loft's shortcuts in a Plasma session: the KWin script, and the keys it takes (docs/KWIN.md)")
    ksub = k.add_subparsers(dest="kwin_cmd", required=True)

    def record_of(ctx, a) -> Path:
        return Path(a.record) if a.record else Path(state_dir_of(ctx)) / "kwin-shortcuts-taken.json"

    s = ksub.add_parser("render", help="write loft-keys.js, actions/, names into a directory")
    s.add_argument("--binds", required=True, help="the rendered shell-binds KDL (IPC command filled in)")
    s.add_argument("--out", required=True)
    s.add_argument("--overrides", help="loft-config's overrides (default <state>/overrides/desktop.json)")

    def _render(ctx, a):
        ov_path = Path(a.overrides) if a.overrides else overrides_file(Path(state_dir_of(ctx)))
        overrides = {}
        if ov_path.exists():
            try:
                overrides = json.loads(ov_path.read_text())
            except (OSError, json.JSONDecodeError) as e:
                print(f"loft keys kwin: ignoring {ov_path}: {e}")
        actions, skipped = build(Path(a.binds).read_text(), overrides)
        write(Path(a.out), actions, presets_of(overrides))
        print(f"{len(actions)} shortcuts → {Path(a.out) / (SCRIPT_NAME + '.js')}")
        for s_ in skipped:
            print(f"  skipped {s_}")

    s.set_defaults(fn=_render)

    s = ksub.add_parser("stale", help="the names to unregister between two rendered directories")
    s.add_argument("--old", required=True)
    s.add_argument("--new", required=True)

    def _stale(ctx, a):
        for name in stale(Path(a.old), Path(a.new)):
            print(name)

    s.set_defaults(fn=_stale)

    s = ksub.add_parser("claim", help="take Loft's keys off the other shortcuts that have them (recorded)")
    s.add_argument("--names", required=True, help="the names file `render` wrote")
    s.add_argument("--record", help="default <state>/kwin-shortcuts-taken.json")
    s.add_argument("--address", help="D-Bus address (default: the session bus)")
    s.add_argument("--changed", action="store_true", help="after a change: first give back what Loft no longer uses")

    def _claim(ctx, a):
        names = {n.strip() for n in Path(a.names).read_text().splitlines() if n.strip()}
        if a.changed:
            for t in give_back_unused(Busctl(a.address), names, record_of(ctx, a)):
                print(f"gave back {t['id'][2]} / {t['id'][3]} ({t['id'][0]})")
        for t in claim(Busctl(a.address), names, record_of(ctx, a)):
            print(f"took {t['id'][2]} / {t['id'][3]} ({t['id'][0]})")

    s.set_defaults(fn=_claim)

    s = ksub.add_parser("release", help="give the keys `claim` took back")
    s.add_argument("--record", help="default <state>/kwin-shortcuts-taken.json")
    s.add_argument("--address", help="D-Bus address (default: the session bus)")

    def _release(ctx, a):
        for t in release(Busctl(a.address), record_of(ctx, a)):
            print(f"gave back {t['id'][2]} / {t['id'][3]} ({t['id'][0]})")

    s.set_defaults(fn=_release)
