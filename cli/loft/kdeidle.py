"""Loft's power and idle policy, carried out by KDE's daemons (docs/KWIN.md §4.20).

Loft owns the policy (Settings → Lock & Sleep): when the screens dim, lock and
turn off, when and how the computer sleeps, what the power button and the lid
do, and what happens on a low or critical battery. It is one complete file,
<state>/overrides/lock-sleep.json; every value is Loft's own.

The hands are KDE's, one per action: kscreenlocker (inside KWin) locks,
PowerDevil does the rest. They keep working when the shell crashes, so a
critical battery never depends on the shell being alive. So while Loft is the
shell, the whole policy is written into their config:

  ~/.config/kscreenlockerrc
    [Daemon] Autolock, Timeout (minutes, a double: 0.5 = 30 s), Lock,
             LockGrace (seconds), LockOnResume (lock before sleep)
  ~/.config/powerdevilrc, for each profile [AC] [Battery] [LowBattery]
    [<p>][Display] DimDisplayWhenIdle, DimDisplayIdleTimeoutSec,
                   TurnOffDisplayWhenIdle, TurnOffDisplayIdleTimeoutSec,
                   TurnOffDisplayIdleTimeoutWhenLockedSec
    [<p>][SuspendAndShutdown] AutoSuspendAction, AutoSuspendIdleTimeoutSec,
                   SleepMode, PowerButtonAction, LidAction,
                   InhibitLidActionWhenExternalMonitorPresent
    [BatteryManagement] BatteryLowLevel, BatteryCriticalLevel,
                   BatteryCriticalAction, PeripheralBatteryLowLevel

then kscreenlocker re-reads its file (org.kde.screensaver.configure on
org.freedesktop.ScreenSaver /ScreenSaver) and PowerDevil reloads its profile
(org.kde.Solid.PowerManagement.refreshStatus). Both apply live.

`import` makes the policy file once, on the first run, from what was in effect:
KDE's values (its own defaults where nothing is set), or what an earlier Loft
applied. After that KDE's files are output only: when something else changes
them, the shell runs `apply` again.

<state>/kde-idle.prev holds, per key, the user's own value from before Loft
(null = not in the file) and Loft's. `revert` gives a key back while it still
holds Loft's value, then forgets the record. `stop` is the shell unit's
ExecStopPost: revert, unless the shell crashed (it is about to restart, or
Plasma's shell takes over and reverts). plasmashell's ExecStartPre reverts, so
a plain Plasma session gets the user's KDE values back.
"""

from __future__ import annotations

import copy
import json
import os
import subprocess
from pathlib import Path

from . import qtapps
from .qtapps import ini_get, ini_set
from .qtglobal import _read, _write, ini_delete
from .statefile import keep_broken

RECORD = "kde-idle.prev"
VERSION = 1
# Power sources, as Loft names them, and PowerDevil's profiles.
PROFILES = {"ac": "AC", "battery": "Battery", "low": "LowBattery"}
FILES = ("kscreenlockerrc", "powerdevilrc")

# PowerDevil's enums (powerdevilenums.h). Hibernate isn't a SleepMode there
# but an action of its own: with Loft's sleep mode "hibernate", every "sleep"
# is written as that action, and "suspend" is the way to still say suspend.
SLEEP_MODES = {"suspend": "1", "hybrid-sleep": "2", "suspend-then-hibernate": "3"}
ACTIONS = {"nothing": "0", "suspend": "1", "sleep": "1", "hibernate": "2", "poweroff": "8", "ask": "16", "lock": "32",
           "displayOff": "64", "displayToggle": "128"}
CRITICAL_ACTIONS = ("nothing", "suspend", "sleep", "hibernate", "poweroff")
# PowerDevil's idle steps: Loft's name → (group, on/off key, seconds key).
STEPS = ("dim", "displayOff", "sleep")


def each(ac, battery=None, low=None) -> dict:
    battery = ac if battery is None else battery
    return {"ac": ac, "battery": battery, "low": battery if low is None else low}


# Loft's defaults. They match Plasma's on a computer that can suspend and
# hibernate (kscreenlockersettings.kcfg, powerdevilsettingsdefaults.cpp of
# 6.8), so importing a KDE nobody configured gives exactly these.
DEFAULTS = {
    "idle": {
        "dim": each(300, 120, 60),
        "lock": each(300),
        "displayOff": each(600, 300, 120),
        # On the lock screen; -1 = as when unlocked.
        "displayOffLocked": each(60),
        "sleep": each(900, 600, 300),
    },
    "lock": {"grace": 5, "beforeSleep": True},
    "sleepMode": "suspend",
    "powerButton": each("ask"),
    "lid": each("sleep"),
    # Does closing the lid act while an external display is connected?
    "lidWithDisplay": False,
    "battery": {"lowPercent": 10, "criticalPercent": 5, "criticalAction": "hibernate", "devicePercent": 10},
}
# What Loft applied before it had a policy file, where nothing was chosen.
EARLIER = {"lock": 300, "displayOff": 600, "sleep": 0}


def config_file(name: str) -> Path:
    return qtapps.config_home() / name


def nix_file() -> Path:
    """programs.loft.idle, where set: written by the home-manager module."""
    return qtapps.config_home() / "loft" / "idle.json"


def shell_overrides(state_dir: Path) -> Path:
    return Path(state_dir) / "overrides" / "shell.json"


def policy_file(state_dir: Path) -> Path:
    return Path(state_dir) / "overrides" / "lock-sleep.json"


def _load(path: Path) -> dict:
    try:
        doc = json.loads(path.read_text())
    except (OSError, ValueError):
        return {}
    return doc if isinstance(doc, dict) else {}


# ── the policy ──────────────────────────────────────────────────────────────


def _int(low: int, high: int = 10**7):
    return lambda v: isinstance(v, (int, float)) and not isinstance(v, bool) and low <= v <= high


def _one_of(names):
    return lambda v: isinstance(v, str) and v in names


def normalise(doc, base: dict = DEFAULTS) -> dict:
    """A complete policy: `doc`'s valid values over `base`'s. A source missing
    from a per-source value takes battery's for "low", else `base`'s."""
    out = copy.deepcopy({k: base[k] for k in DEFAULTS})
    doc = doc if isinstance(doc, dict) else {}

    def sub(d, key):
        v = d.get(key)
        return v if isinstance(v, dict) else {}

    def sources(into: dict, given: dict, ok) -> None:
        for source in PROFILES:
            v = given.get(source)
            if v is None and source == "low":
                v = given.get("battery")
            if ok(v):
                into[source] = int(v) if isinstance(v, float) else v

    for step in out["idle"]:
        sources(out["idle"][step], sub(sub(doc, "idle"), step), _int(-1 if step == "displayOffLocked" else 0))
    for key in ("powerButton", "lid"):
        sources(out[key], sub(doc, key), _one_of(ACTIONS))
    checks = {
        "lock": {"grace": _int(0), "beforeSleep": lambda v: isinstance(v, bool)},
        "battery": {"lowPercent": _int(0, 100), "criticalPercent": _int(1, 100), "devicePercent": _int(0, 100),
                    "criticalAction": _one_of(CRITICAL_ACTIONS)},
    }
    for group, keys in checks.items():
        for key, ok in keys.items():
            v = sub(doc, group).get(key)
            if ok(v):
                out[group][key] = int(v) if isinstance(v, float) else v
    if doc.get("sleepMode") in ("hibernate", *SLEEP_MODES):
        out["sleepMode"] = doc["sleepMode"]
    if isinstance(doc.get("lidWithDisplay"), bool):
        out["lidWithDisplay"] = doc["lidWithDisplay"]
    return out


def capabilities() -> dict:
    """What KDE's defaults depend on: can this computer suspend and hibernate,
    and is it a virtual machine? Only asks."""
    def ask(*cmd):
        try:
            return subprocess.run(cmd, capture_output=True, text=True, timeout=10)
        except (OSError, subprocess.SubprocessError):
            return None

    def can(what):
        r = ask("busctl", "--system", "--timeout=5", "call", "org.freedesktop.login1", "/org/freedesktop/login1",
                "org.freedesktop.login1.Manager", what)
        return r is not None and r.returncode == 0 and '"yes"' in r.stdout

    vm = ask("systemd-detect-virt", "--vm", "--quiet")
    return {"suspend": can("CanSuspend"), "hibernate": can("CanHibernate"), "vm": vm is not None and vm.returncode == 0}


def kde_policy(caps: dict) -> dict:
    """What KDE does now, as a policy: its files (the user's, then the
    system's), and its defaults for this computer where they say nothing."""
    dirs = [qtapps.config_home(), *(Path(d) for d in (os.environ.get("XDG_CONFIG_DIRS") or "/etc/xdg").split(":") if d)]
    texts = {name: [_read(d / name) for d in dirs] for name in FILES}

    def get(name, group, key):
        return next((v for t in texts[name] if (v := ini_get(t, group, key)) is not None), None)

    def number(v, default):
        try:
            return float(v)
        except (TypeError, ValueError):
            return default

    def flag(v, default):
        return default if v is None else v.lower() in ("true", "1", "yes", "on")

    out = copy.deepcopy(DEFAULTS)
    names = {v: k for k, v in ACTIONS.items()}
    sleeps = caps["suspend"] and not caps["vm"]

    def lock(key):
        return get("kscreenlockerrc", "Daemon", key)

    after = round(number(lock("Timeout"), 5) * 60) if flag(lock("Autolock"), True) else 0
    out["idle"]["lock"] = each(max(0, after))
    out["lock"] = {"grace": max(0, int(number(lock("LockGrace"), 5))), "beforeSleep": flag(lock("LockOnResume"), True)}

    actions, modes = {}, {}
    for source, profile in PROFILES.items():
        def power(group, key):
            return get("powerdevilrc", f"{profile}][{group}", key)

        for step, on, secs in (("dim", "DimDisplayWhenIdle", "DimDisplayIdleTimeoutSec"),
                               ("displayOff", "TurnOffDisplayWhenIdle", "TurnOffDisplayIdleTimeoutSec")):
            t = number(power("Display", secs), DEFAULTS["idle"][step][source])
            out["idle"][step][source] = max(0, int(t)) if flag(power("Display", on), True) else 0
        locked = int(number(power("Display", "TurnOffDisplayIdleTimeoutWhenLockedSec"), 60))
        out["idle"]["displayOffLocked"][source] = max(-1, locked)
        # On idle only sleep and hibernate are Loft's; anything else (KDE can
        # shut down there) starts as never.
        action = power("SuspendAndShutdown", "AutoSuspendAction") or ("1" if sleeps else "0")
        t = number(power("SuspendAndShutdown", "AutoSuspendIdleTimeoutSec"), DEFAULTS["idle"]["sleep"][source])
        out["idle"]["sleep"][source] = max(0, int(t)) if action in ("1", "2") else 0
        actions[source] = action
        mode = power("SuspendAndShutdown", "SleepMode")
        modes[source] = next((k for k, v in SLEEP_MODES.items() if v == mode), "suspend")
        out["powerButton"][source] = names.get(power("SuspendAndShutdown", "PowerButtonAction"), "ask")
        lid = power("SuspendAndShutdown", "LidAction")
        out["lid"][source] = names.get(lid, "nothing" if caps["vm"] else "sleep" if caps["suspend"] else "displayOff")
    # One sleep mode for all: that of the first source that sleeps on idle.
    first = next((s for s in PROFILES if out["idle"]["sleep"][s] > 0), "ac")
    out["sleepMode"] = "hibernate" if actions[first] == "2" else modes[first]
    out["lidWithDisplay"] = not flag(get("powerdevilrc", "AC][SuspendAndShutdown", "InhibitLidActionWhenExternalMonitorPresent"), True)

    def battery(key, default):
        return int(number(get("powerdevilrc", "BatteryManagement", key), default))

    critical = names.get(get("powerdevilrc", "BatteryManagement", "BatteryCriticalAction"))
    if critical not in CRITICAL_ACTIONS:
        critical = "hibernate" if caps["hibernate"] else "sleep" if caps["suspend"] else "nothing"
    out["battery"] = {"lowPercent": battery("BatteryLowLevel", 10), "criticalPercent": battery("BatteryCriticalLevel", 5),
                      "criticalAction": critical, "devicePercent": battery("PeripheralBatteryLowLevel", 10)}
    if out["sleepMode"] == "hibernate":
        def still(action):
            return "suspend" if action == "sleep" else action

        for key in ("powerButton", "lid"):
            out[key] = {s: still(a) for s, a in out[key].items()}
        out["battery"]["criticalAction"] = still(critical)
    return normalise(out)


def import_policy(state_dir: Path, upgraded: bool = False, caps: dict | None = None) -> bool:
    """First run: write the policy file from what is in effect. Last wins:
    KDE's values, what an earlier Loft applied (`upgraded`), programs.loft.idle,
    what was chosen in an earlier Loft. False when there is one already."""
    path = policy_file(state_dir)
    doc = _load(path)
    if isinstance(doc.get("version"), int) and doc["version"] >= VERSION:
        return False
    out = kde_policy(capabilities() if caps is None else caps)
    if upgraded:
        out["idle"].update({k: each(v) for k, v in EARLIER.items()})
        out["lock"] = dict(DEFAULTS["lock"])
    layers = {"lock": "lockAfter", "displayOff": "screenOffAfter", "sleep": "suspendAfter"}
    nix, shell = _load(nix_file()), _load(shell_overrides(state_dir))
    chosen = shell.get("idle") if isinstance(shell.get("idle"), dict) else {}
    for step, key in layers.items():
        # null = never in Nix; -1 = not chosen in the shell's file.
        if key in nix:
            out = normalise({"idle": {step: each(0 if nix[key] is None else nix[key])}}, out)
        out = normalise({"idle": {step: each(chosen.get(key))}}, out)
    out = normalise({"lock": {"grace": chosen.get("lockGrace")}}, out)
    if chosen.get("lockOnResume") is False:
        out["lock"]["beforeSleep"] = False
    system = shell.get("system") if isinstance(shell.get("system"), dict) else {}
    if system.get("batteryThreshold") not in (None, 15):  # 15: the old default
        out = normalise({"battery": {"lowPercent": system["batteryThreshold"]}}, out)
    out = normalise(doc, out)
    # The screen saver and its look, which KDE has no part in, stay.
    merged = {**doc, **out, "version": VERSION}
    if isinstance(doc.get("idle"), dict) and "screenSaver" in doc["idle"]:
        merged["idle"] = {**out["idle"], "screenSaver": doc["idle"]["screenSaver"]}
    keep_broken(path)
    _write(path, json.dumps(merged, indent=4) + "\n")
    return True


def policy(state_dir: Path, given: dict | None = None) -> dict:
    """The policy in force: what the shell passes, else the file."""
    return normalise(_load(policy_file(state_dir)) if given is None else given)


def _bool(b: bool) -> str:
    return "true" if b else "false"


def _minutes(seconds: int) -> str:
    m = seconds / 60
    return str(int(m)) if m == int(m) else f"{m:.4f}".rstrip("0")


def wanted(pol: dict, source: str = "ac") -> dict[str, list[tuple[str, str, str]]]:
    """{file: [(group, key, value)]} for a complete policy. kscreenlocker has
    no profiles: its time is the one for the current power `source`."""
    after = pol["idle"]["lock"][source]
    lock = [("Daemon", "Autolock", _bool(after > 0))]
    if after > 0:
        lock += [("Daemon", "Timeout", _minutes(after)), ("Daemon", "Lock", "true")]
    lock += [("Daemon", "LockGrace", str(pol["lock"]["grace"])), ("Daemon", "LockOnResume", _bool(pol["lock"]["beforeSleep"]))]

    mode = pol["sleepMode"]

    def action(name: str) -> str:
        return ACTIONS["hibernate" if name == "sleep" and mode == "hibernate" else name]

    power: list[tuple[str, str, str]] = []
    for src, profile in PROFILES.items():
        display, suspend = f"{profile}][Display", f"{profile}][SuspendAndShutdown"
        dim, off, sleep = (pol["idle"][k][src] for k in STEPS)
        power.append((display, "DimDisplayWhenIdle", _bool(dim > 0)))
        if dim > 0:
            power.append((display, "DimDisplayIdleTimeoutSec", str(dim)))
        power.append((display, "TurnOffDisplayWhenIdle", _bool(off > 0)))
        if off > 0:
            power.append((display, "TurnOffDisplayIdleTimeoutSec", str(off)))
        power.append((display, "TurnOffDisplayIdleTimeoutWhenLockedSec", str(pol["idle"]["displayOffLocked"][src])))
        power.append((suspend, "AutoSuspendAction", action("sleep") if sleep > 0 else "0"))
        if sleep > 0:
            power.append((suspend, "AutoSuspendIdleTimeoutSec", str(sleep)))
        power += [(suspend, "SleepMode", SLEEP_MODES.get(mode, "1")),
                  (suspend, "PowerButtonAction", action(pol["powerButton"][src])),
                  (suspend, "LidAction", action(pol["lid"][src])),
                  (suspend, "InhibitLidActionWhenExternalMonitorPresent", _bool(not pol["lidWithDisplay"]))]
    b = pol["battery"]
    power += [("BatteryManagement", "BatteryLowLevel", str(b["lowPercent"])),
              ("BatteryManagement", "BatteryCriticalLevel", str(b["criticalPercent"])),
              ("BatteryManagement", "BatteryCriticalAction", action(b["criticalAction"])),
              ("BatteryManagement", "PeripheralBatteryLowLevel", str(b["devicePercent"]))]
    return {"kscreenlockerrc": lock, "powerdevilrc": power}


def _record_path(state_dir: Path) -> Path:
    return Path(state_dir) / RECORD


def read_record(state_dir: Path) -> dict:
    return _load(_record_path(state_dir))


# ── apply / revert ──────────────────────────────────────────────────────────


def _give_back(text: str, slot: str, r) -> tuple[str, bool]:
    """`text` with a recorded key back at the user's value, if it still holds
    Loft's; and whether it did."""
    group, _, key = slot.partition("\x1f")
    if not isinstance(r, dict) or ini_get(text, group, key) != r.get("ours"):
        return text, False
    prev = r.get("prev")
    return (ini_delete(text, group, key) if prev is None else ini_set(text, group, key, prev)), True


def apply(state_dir: Path, given: dict | None = None, source: str = "ac") -> list[str]:
    """Write the policy into KDE's files, recording what was there before Loft.
    A key the policy leaves out (the time of a step set to never) goes back to
    the user's value."""
    rec = read_record(state_dir)
    notes: list[str] = []
    texts: dict[str, str] = {}
    for name, entries in wanted(policy(state_dir, given), source).items():
        path = config_file(name)
        text = before = _read(path)
        keys = rec.setdefault(name, {})
        n = 0
        for slot in keys.keys() - {f"{g}\x1f{k}" for g, k, _ in entries}:
            text, back = _give_back(text, slot, keys[slot])
            if back:
                del keys[slot]
                n += 1
        for group, key, value in entries:
            have = ini_get(text, group, key)
            r = keys.get(f"{group}\x1f{key}")
            # The first time is what revert gives back. A change someone makes
            # after that is drift: Loft's value goes back in.
            if r is None:
                keys[f"{group}\x1f{key}"] = {"prev": have, "ours": value}
            else:
                if have != r.get("ours"):
                    notes.append(f"{path}: {key} was changed to {have}")
                r["ours"] = value
            if have != value:
                text = ini_set(text, group, key, value)
                n += 1
        if text != before:
            texts[name] = text
            notes.append(f"{path}: {n} keys")
    # The record first: a crash in between must not lose the user's values.
    _record_path(state_dir).parent.mkdir(parents=True, exist_ok=True)
    keep_broken(_record_path(state_dir))
    _write(_record_path(state_dir), json.dumps(rec, indent=1, sort_keys=True) + "\n")
    for name, text in texts.items():
        _write(config_file(name), text)
    notes += notify(set(texts))
    return notes


def revert(state_dir: Path) -> list[str]:
    """Put the recorded keys back (those still Loft's), then forget the record."""
    rec = read_record(state_dir)
    if not rec:
        return []
    notes: list[str] = []
    changed: set[str] = set()
    for name, keys in rec.items():
        if name not in FILES or not isinstance(keys, dict):
            continue
        path = config_file(name)
        text = before = _read(path)
        n = 0
        for slot, r in keys.items():
            text, back = _give_back(text, slot, r)
            n += back
        if text != before:
            if text or path.exists():
                _write(path, text)
            changed.add(name)
            notes.append(f"{path}: {n} keys back")
    _record_path(state_dir).unlink(missing_ok=True)
    notes += notify(changed)
    return notes


def stop(state_dir: Path) -> list[str]:
    """The shell's unit stopped (ExecStopPost, systemd sets SERVICE_RESULT).
    After a crash Loft's policy stays: Loft is still the session's shell."""
    result = os.environ.get("SERVICE_RESULT", "success")
    return revert(state_dir) if result == "success" else [f"the shell crashed ({result}): Loft's settings stay"]


# ── telling kscreenlocker and PowerDevil ────────────────────────────────────

RELOAD = {
    # kscreenlocker (in KWin): KScreenSaverSettings::load(), new idle timeout.
    "kscreenlockerrc": ("org.freedesktop.ScreenSaver", "/ScreenSaver", "org.kde.screensaver", "configure"),
    # PowerDevil: reparseConfiguration() + loadProfile(force) (the KCM's call).
    "powerdevilrc": ("org.kde.Solid.PowerManagement", "/org/kde/Solid/PowerManagement", "org.kde.Solid.PowerManagement", "refreshStatus"),
}


def notify(files: set[str]) -> list[str]:
    """Ask the daemons whose files changed to re-read them. Quietly nothing
    without a session bus or the service (they read the file when they start)."""
    if os.environ.get("LOFT_IDLE_NO_NOTIFY") == "1":
        return []
    notes = []
    for name in sorted(files):
        service, path, iface, method = RELOAD[name]
        try:
            r = subprocess.run(["busctl", "--user", "--timeout=5", "call", service, path, iface, method],
                               capture_output=True, text=True, timeout=10)
        except (OSError, subprocess.SubprocessError) as e:
            notes.append(f"{service}: not told ({e})")
            continue
        notes.append(f"{service}: reloaded" if r.returncode == 0 else f"{service}: not running ({r.stderr.strip() or r.returncode})")
    return notes


# ── the CLI ─────────────────────────────────────────────────────────────────


def status(state_dir: Path, given: dict | None = None, source: str = "ac") -> dict:
    pol = policy(state_dir, given)
    texts = {name: _read(config_file(name)) for name in FILES}
    differs = [f"{group}/{key}" for name, entries in wanted(pol, source).items() for group, key, value in entries
               if ini_get(texts[name], group, key) != value]
    return {"policy": pol, "source": source, "matches": not differs, "differs": differs,
            "applied": bool(read_record(state_dir)), "imported": bool(_load(policy_file(state_dir)).get("version"))}


def add_parser(top, state_dir_of) -> None:
    p = top.add_parser("idle", help="Loft's power and idle settings (dim, lock, displays off, sleep, power button, lid, battery), carried out by KDE's locker and PowerDevil (docs/KWIN.md §4.20)")
    sub = p.add_subparsers(dest="idle_cmd", required=True)

    def add(name, help_text, fn, *, policy_args=False):
        q = sub.add_parser(name, help=help_text)
        if policy_args:
            q.add_argument("--settings", help="the shell's policy as JSON (else lock-sleep.json's)")
            q.add_argument("--power", choices=tuple(PROFILES), default="ac", help="the current power source, for the lock's time")

        def run(ctx, a):
            for line in fn(Path(state_dir_of(ctx)), a):
                print(line)

        q.set_defaults(fn=run)
        return q

    def given_of(a):
        if not a.settings:
            return None
        try:
            v = json.loads(a.settings)
        except ValueError as e:
            raise SystemExit(f"loft idle: --settings: {e}")
        return v if isinstance(v, dict) else None

    q = add("import", "first run: make lock-sleep.json from what KDE does now; nothing once it exists",
            lambda d, a: ["imported"] if import_policy(d, a.upgraded) else [])
    q.add_argument("--upgraded", action="store_true", help="Loft ran here before: keep the idle times it applied")
    add("apply", "write Loft's settings into KDE's files (recording KDE's) and reload kscreenlocker / PowerDevil",
        lambda d, a: apply(d, given_of(a), a.power), policy_args=True)
    add("revert", "give KDE's own values back (keys still Loft's) and forget the record", lambda d, a: revert(d))
    add("stop", "for the shell's unit: revert, unless SERVICE_RESULT says it crashed", lambda d, a: stop(d))

    def show(d, a):
        st = status(d, given_of(a), a.power)
        return [json.dumps(st)] if a.json else [f"{k}: {v}" for k, v in st.items()]

    q = add("status", "Loft's settings, and whether KDE's files hold them", show, policy_args=True)
    q.add_argument("--json", action="store_true")
