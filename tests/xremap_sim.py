"""Just enough of xremap 0.15 (src/event_handler.rs) to press keys against a
rendered config and see what the compositor gets: modmap keys and press /
release hooks, keymap entries (exact first, first match wins), modes, and a
key's release following its press when the focus moved in between. No tap /
hold keys and no nested remaps."""

from __future__ import annotations

MODS = {
    "shift": ("Shift_L", "Shift_R"),
    "ctrl": ("Ctrl_L", "Ctrl_R"),
    "alt": ("Alt_L", "Alt_R"),
    "super": ("Super_L", "Super_R"),
}
MOD_KEYS = {k for ks in MODS.values() for k in ks}


def _list(v) -> list:
    return v if isinstance(v, list) else [v]


class Xremap:
    def __init__(self, config: dict, app: str):
        self.cfg, self.app = config, app
        self.mode = "default"
        self.mods: list[str] = []  # xremap's own idea of the modifiers
        self.pressed: dict[str, str] = {}
        self.down: set[str] = set()  # the output device's keys, as the kernel keeps them
        self.log: list[str] = []  # "+key" / "-key" that the compositor sees

    def _applies(self, e: dict) -> bool:
        a = e.get("application") or {}
        return ("only" not in a or self.app in a["only"]) and self.app not in a.get("not", []) and self.mode in _list(e.get("mode", self.mode))

    def _emit(self, key: str, value: str) -> None:
        # The kernel drops a press of a key that is down and a release of one that is up.
        if (key in self.down) != (value == "+"):
            (self.down.add if value == "+" else self.down.discard)(key)
            self.log.append(value + key)

    def _combo(self, combo: str) -> None:
        *mods, key = combo.split("-")
        want = [MODS.get(m.lower(), (m,)) for m in mods]
        missing = [w[0] for w in want if not set(w) & set(self.mods)]
        extra = [m for m in self.mods if not any(m in w for w in want)]
        for k, v in [(m, "+") for m in missing] + [(m, "-") for m in extra] + [(key, "+"), (key, "-")]:
            self._emit(k, v)
        for k, v in [(m, "+") for m in extra] + [(m, "-") for m in missing]:
            self._emit(k, v)

    def _run(self, actions) -> None:
        for a in _list(actions):
            if isinstance(a, str):
                self._combo(a)
            elif "set_mode" in a:
                self.mode = a["set_mode"]
            else:
                ((verb, key),) = a.items()
                self._emit(key, {"press": "+", "release": "-"}[verb])

    def _find(self, key: str):
        for exact in (True, False):
            for e in self.cfg["keymap"]:
                for combo, actions in e["remap"].items():
                    *mods, k = combo.split("-")
                    want = [MODS.get(m.lower(), (m,)) for m in mods]
                    if k.lower() != key.lower() or not all(set(w) & set(self.mods) for w in want):
                        continue
                    extra = any(not any(m in w for w in want) for m in self.mods)
                    if (extra and (exact or e.get("exact_match"))) or not self._applies(e):
                        continue
                    return actions
        return None

    def _key(self, key: str, value: str) -> None:
        out = next((e["remap"][key] for e in self.cfg["modmap"] if key in e["remap"] and self._applies(e)), key)
        if isinstance(out, dict):
            assert not {"tap", "hold"} & set(out), "tap / hold keys aren't simulated"
            self._run(out.get({"+": "press", "-": "release"}[value], []))
            out = key
        if value == "+":
            self.pressed[key] = out
        else:
            out = self.pressed.pop(key, out)
        actions = self._find(out) if value == "+" and out not in MOD_KEYS else None
        if out in MOD_KEYS:
            if value == "+":
                self.mods.append(out)
            else:
                self.mods.remove(out)
        if actions is None:
            self._emit(out, value)
        else:
            self._run(actions)

    def keys(self, *events: str) -> list[str]:
        """Physical key events ("+Super_L", "-Super_L", "Tab" for both); what came out."""
        self.log = []
        for e in events:
            for v in (e[0],) if e[0] in "+-" else ("+", "-"):
                self._key(e.lstrip("+-"), v)
        return self.log
