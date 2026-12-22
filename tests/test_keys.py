"""Unit tests for Loft's keyboard layer (cli/loft/keys.py): the keymap layers
(Loft's defaults → Nix seed → runtime), per-app rules, Apps to leave alone,
checking and xremap's config — all in a scratch state dir.
"""

from __future__ import annotations

import json
import os
import shutil
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from loft import keys
from xremap_sim import Xremap

BASE = {
    "modmap": [
        {"name": "Esc hold → Mod", "remap": {"Esc": {"tap": "Esc", "hold": "Alt_R"}}},
    ],
    "keymap": [
        {"name": "Cmd shortcuts", "remap": {"Super-c": "C-c"}},
        {"name": "Terminals", "application": {"only": ["kitty", "org.gnome.Ptyxis", "foot"]}, "remap": {"Super-c": "C-Shift-c"}},
        {"name": "Not in Firefox", "application": {"not": "firefox"}, "remap": {"Super-l": "C-l"}},
        {"name": "Only regex", "application": {"only": "/^steam_app_/"}, "remap": {"F1": "F2"}},
    ],
    "virtual_modifiers": ["F20"],
}


class Scratch(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="loft-keys-"))
        self.addCleanup(shutil.rmtree, self.tmp)
        self.state = self.tmp / "state"
        self.seed = self.tmp / "seed.json"
        env = mock.patch.dict(os.environ, {"LOFT_KEYMAP_SEED": str(self.seed)})
        env.start()
        self.addCleanup(env.stop)
        # niri unless a test says otherwise (the caller's desktop doesn't count).
        for k in (keys.WM_KEY_ENV, "XDG_CURRENT_DESKTOP"):
            os.environ.pop(k, None)

    def write_list(self, apps):
        f = keys.config_file(self.state)
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_text(json.dumps({"leaveAlone": apps, "pauseShellShortcuts": True}))

    def config(self) -> dict:
        return json.loads(keys.output_file(self.state).read_text())

    def entry(self, name: str) -> dict:
        return next(e for s in keys.SECTIONS for e in self.config().get(s, []) if e["name"] == name)


class LeaveAlone(Scratch):
    def test_list_is_cleaned(self):
        self.assertEqual(keys.leave_alone(self.state), [])
        self.write_list(["steam_app_1", " ", "foot", "foot", 3])
        self.assertEqual(keys.leave_alone(self.state), ["steam_app_1", "foot"])
        keys.config_file(self.state).write_text("not json")
        self.assertEqual(keys.leave_alone(self.state), [])

    def test_exclude(self):
        out = keys.exclude(BASE, ["foot", "virt-manager", "/regex/"])
        self.assertEqual(out["modmap"][0]["application"], {"not": ["foot", "virt-manager"]})
        km = out["keymap"]
        self.assertEqual(km[0]["application"], {"not": ["foot", "virt-manager"]})
        self.assertEqual(km[1]["application"], {"only": ["kitty", "org.gnome.Ptyxis"]})
        self.assertEqual(km[2]["application"], {"not": ["firefox", "foot", "virt-manager"]})
        self.assertEqual(km[3]["application"], {"only": ["/^steam_app_/"]})
        self.assertEqual(out["virtual_modifiers"], ["F20"])
        # The input is untouched; no apps = the same config.
        self.assertNotIn("application", BASE["keymap"][0])
        self.assertEqual(keys.exclude(BASE, []), BASE)

    def test_set_keeps_the_shells_keys(self):
        f = keys.config_file(self.state)
        f.parent.mkdir(parents=True)
        f.write_text(json.dumps({"leaveAlone": ["foot"], "pauseShellShortcuts": False}))
        keys.set_leave_alone(self.state, "steam", True)
        keys.set_leave_alone(self.state, "foot", False)
        self.assertEqual(json.loads(f.read_text()), {"leaveAlone": ["steam"], "pauseShellShortcuts": False})


class Defaults(Scratch):
    def test_defaults_render_and_check(self):
        cfg = keys.render(keys.resolve(self.state))
        keys.check(cfg)
        names = [e["name"] for e in cfg["keymap"]]
        # The DAW entries (their own mode, or REAPER only), then the groups.
        self.assertEqual(names[2], "App and tab switching")
        self.assertNotIn("Symbols layer (Right Super held)", names, "off by default")
        # Class references are expanded.
        term = next(e for e in cfg["keymap"] if e["name"] == "Cmd shortcuts (terminal)")
        self.assertIn("kitty", term["application"]["only"])
        self.assertFalse(any(a.startswith("@") for e in cfg["keymap"] for v in (e.get("application") or {}).values() for a in v))
        # Loft's fields stay out of xremap's config.
        self.assertFalse(any(k in e for e in cfg["keymap"] + cfg["modmap"] for k in keys.META))

    def test_daws_get_cmd_as_ctrl_for_every_key(self):
        # REAPER stores macOS ⌘ and Linux Ctrl as one modifier, so the whole
        # left Super key becomes Ctrl there (not the cmd group's list), and
        # the groups whose keys are a DAW's own shortcuts stay out of it.
        cfg = keys.render(keys.resolve(self.state))
        keys.check(cfg)
        daw = next(e for e in cfg["modmap"] if e["name"].startswith("DAWs:"))
        self.assertEqual(daw["application"], {"only": ["REAPER"]})
        self.assertEqual(daw["remap"], {"Super_L": "Ctrl_L", "Ctrl_L": "Super_L"})
        by_name = {e["name"]: e for e in cfg["keymap"]}
        for name in ("App and tab switching", "Cmd shortcuts (non-terminal)", "Text navigation and editing"):
            self.assertIn("REAPER", by_name[name]["application"]["not"], name)
        self.seed.write_text(json.dumps({"groups": {"symbols": True}}))
        on = keys.render(keys.resolve(self.state))
        for name in ("Symbols layer (Right Super held)", "Right ⌘ = the system's Super key (Right ⌘ L locks)"):
            e = next(x for x in on["keymap"] if x["name"] == name)
            self.assertIn("REAPER", e["application"]["not"], name)
        parity = next(e for e in cfg["keymap"] if e["name"].startswith("macOS system shortcuts"))
        self.assertIn("REAPER", parity["application"]["not"])
        why = {g["id"]: g["why"] for g in keys.app_view(self.state, "REAPER")["groups"]}
        self.assertIsNone(why["daw-cmd"])
        self.assertIsNotNone(why["mac-parity"])

    def test_write_skips_unchanged_and_drops_the_old_base(self):
        old = keys.xremap_dir(self.state) / "base"
        old.parent.mkdir(parents=True)
        old.write_text("/nix/store/x-xremap-base.json\n")
        r = keys.write_xremap(self.state)
        self.assertTrue(r["changed"])
        self.assertFalse(old.exists())
        before = keys.output_file(self.state).stat().st_mtime_ns
        self.assertFalse(keys.write_xremap(self.state)["changed"])
        self.assertEqual(keys.output_file(self.state).stat().st_mtime_ns, before)


class Layers(Scratch):
    def test_seed_then_runtime(self):
        self.seed.write_text(json.dumps({
            "groups": {"symbols": True, "browser": False},
            "classes": {"daws": {"name": "DAWs", "apps": ["REAPER"]}},
            "apps": {"REAPER": {"off": ["cmd"], "remap": {"Super_L-s": "Ctrl-s", "Super_L-z": "Ctrl-z"}}},
            "extraGroups": [{"id": "daw", "name": "DAW keys", "application": {"only": ["@daws"]}, "remap": {"Super_L-r": "r"}}],
        }))
        keys.edit(self.state, lambda l: l.update({"groups": {"symbols": False}, "apps": {"REAPER": {"remap": {"Super_L-z": None}}}}))
        m = keys.resolve(self.state)
        on = {g["id"]: g.get("on", True) for g in m["groups"]}
        self.assertFalse(on["symbols"], "runtime wins over the seed")
        self.assertFalse(on["browser"])
        self.assertEqual(m["apps"]["REAPER"]["remap"], {"Super_L-s": "Ctrl-s"}, "null drops a seeded remap")
        self.assertEqual(m["apps"]["REAPER"]["off"], ["cmd"], "fields the runtime doesn't set stay")
        self.assertEqual(self.entry("DAW keys")["application"], {"only": ["REAPER"]})
        self.assertIn("REAPER", self.entry("Cmd shortcuts (non-terminal)")["application"]["not"])

    def test_app_like_off_and_own_remaps(self):
        def mutate(l):
            l["apps"] = {"dev.cody.term": {"like": ["terminals"]}, "com.foo.Bar": {"off": ["text-editing"], "remap": {"Super_L-k": "Ctrl-k"}}}
            l["remap"] = {"Super_L-F1": "F1"}

        keys.edit(self.state, mutate)
        km = self.config()["keymap"]
        # Per-app remaps first (xremap takes the first match), then every-app ones.
        self.assertEqual(km[0], {"name": "com.foo.Bar (loft keys app)", "application": {"only": ["com.foo.Bar"]}, "remap": {"Super_L-k": "Ctrl-k"}})
        self.assertEqual(km[1]["remap"], {"Super_L-F1": "F1"})
        self.assertIn("dev.cody.term", self.entry("Cmd shortcuts (terminal)")["application"]["only"])
        self.assertIn("dev.cody.term", self.entry("Cmd shortcuts (non-terminal)")["application"]["not"])
        self.assertIn("com.foo.Bar", self.entry("Text navigation and editing")["application"]["not"])
        v = keys.app_view(self.state, "com.foo.Bar")
        why = {g["id"]: g["why"] for g in v["groups"]}
        self.assertEqual(why["text-editing"], "off for this app")
        self.assertIsNone(why["cmd"])
        self.assertEqual(keys.app_view(self.state, "dev.cody.term")["classes"], ["terminals"])

    def test_leave_alone_beats_everything(self):
        keys.edit(self.state, lambda l: l.update({"apps": {"steam": {"remap": {"F1": "F2"}}}}))
        self.write_list(["steam"])
        keys.write_xremap(self.state)
        self.assertEqual(self.config()["keymap"][0]["application"], {"only": []})
        self.assertIn("steam", self.entry("App and tab switching")["application"]["not"])
        self.assertTrue(all(not g["applies"] for g in keys.app_view(self.state, "steam")["groups"]))

    def test_bad_edits_are_not_saved(self):
        for bad in (
            {"apps": {"x": {"remap": {"Super_L-k": "Ctrl-Bogus"}}}},
            {"apps": {"x": {"remap": {"Hyper-k": "k"}}}},
            {"apps": {"x": {"like": ["nope"]}}},
            {"apps": {"x": {"off": ["nope"]}}},
        ):
            with self.assertRaises(SystemExit):
                keys.edit(self.state, lambda l, bad=bad: l.update(bad))
            self.assertFalse(keys.runtime_file(self.state).exists())
        keys.edit(self.state, lambda l: l.update({"apps": {"x": {"remap": {"Super_L-k": ["Ctrl-k", "Esc"], "Alt_R-BTN_LEFT": "BTN_RIGHT"}}}}))

    def test_only_groups(self):
        cfg = keys.render(keys.resolve(self.state), only_groups=["dual-role"])
        self.assertEqual([e["name"] for e in cfg["modmap"]], ["Esc / Caps Lock: tap = Escape, hold = window-manager key"])
        self.assertEqual(cfg["keymap"], [])



class DawSystemShortcuts(Scratch):
    """⌘ is Ctrl in REAPER, except for the shortcuts macOS keeps for itself:
    physical keys in, what the compositor gets out, on the generated config."""

    HOLD = ["+Ctrl_L", "+Super_L", "-Ctrl_L"]  # ⌘ down, then the switcher key turns it into Super

    def each(self, app="REAPER"):
        for wm in keys.WM_KEYS:
            cfg = keys.render(keys.resolve(self.state), leave=keys.leave_alone(self.state), wm=wm)
            keys.check(cfg)
            # xremap hands the Esc tap / hold key's tap on as Esc: press that.
            cfg["modmap"] = [e for e in cfg["modmap"] if "Esc" not in e["remap"]]
            with self.subTest(wm=wm):
                yield wm, Xremap(cfg, app)

    def assertUp(self, x):
        self.assertEqual((x.down, x.mods, x.pressed, x.mode), (set(), [], {}, "default"))

    def test_switchers_hold_super_until_cmd_is_let_go(self):
        for key in ("Tab", "grave"):
            for _, x in self.each():
                self.assertEqual(x.keys("+Super_L", key), [*self.HOLD, f"+{key}", f"-{key}"])
                self.assertEqual(x.down, {"Super_L"})
                # More steps, backwards too: Super never goes up in between.
                self.assertEqual(x.keys(key, "+Shift_L", key, "-Shift_L"), [f"+{key}", f"-{key}", "+Shift_L", f"+{key}", f"-{key}", "-Shift_L"])
                self.assertEqual(x.keys("-Super_L"), ["-Super_L"])
                self.assertUp(x)

    def test_switchers_backwards_first(self):
        for key in ("Tab", "grave"):
            for _, x in self.each():
                self.assertEqual(x.keys("+Super_L", "+Shift_L", key), ["+Ctrl_L", "+Shift_L", "+Super_L", "-Ctrl_L", f"+{key}", f"-{key}"])
                self.assertEqual(x.keys("-Shift_L", "-Super_L"), ["-Shift_L", "-Super_L"])
                self.assertUp(x)

    def test_quick_tap_lets_go_of_super_before_tab(self):
        for _, x in self.each():
            self.assertEqual(x.keys("+Super_L", "+Tab", "-Super_L", "-Tab"), [*self.HOLD, "+Tab", "-Super_L", "-Tab"])
            self.assertUp(x)

    def test_focus_moves_while_cmd_is_held(self):
        # Also to an app that is left alone, where every other remap is off.
        self.write_list(["steam_app_1"])
        for app in ("firefox", "kitty", "steam_app_1", ""):
            for _, x in self.each():
                x.keys("+Super_L", "Tab")
                x.app = app
                self.assertEqual(x.keys("Tab", "-Super_L"), ["+Tab", "-Tab", "-Super_L"], app)
                self.assertUp(x)
            for _, x in self.each():  # no switcher: ⌘ was pressed as Ctrl
                x.keys("+Super_L")
                x.app = app
                self.assertEqual(x.keys("-Super_L"), ["-Ctrl_L"], app)
                self.assertUp(x)
            for _, x in self.each(app):  # and into REAPER
                x.keys("+Super_L")
                x.app = "REAPER"
                self.assertEqual(x.keys("Tab", "-Super_L"), ["+Tab", "-Tab", "-Super_L"], app)
                self.assertUp(x)

    def test_cmd_is_ctrl_again_for_the_next_shortcut(self):
        for _, x in self.each():
            x.keys("+Super_L", "Tab", "Esc")
            self.assertEqual(x.down, {"Super_L"})
            self.assertEqual(x.keys("s"), ["+Ctrl_L", "-Super_L", "+s", "-s"])
            self.assertEqual(x.keys("s", "-Super_L"), ["+s", "-s", "-Ctrl_L"])
            self.assertUp(x)

    def test_one_shot_shortcuts(self):
        hide = {keys.WM_RALT: {"Super_R"}, keys.WM_META: {"Ctrl_L", "Alt_L", "Super_L"}}
        for wm, x in self.each():
            for mods, key, want in (
                ([], "Space", {"Super_L"}),
                (["Alt_L"], "Esc", {"Super_L", "Alt_L"}),
                ([], "h", hide[wm]),
                (["Shift_L"], "3", {"Super_R", "Shift_L"}),
                (["Shift_L"], "4", {"Super_R", "Shift_L"}),
                (["Shift_L"], "5", {"Super_R", "Shift_L"}),
                (["Ctrl_L"], "q", {"Super_L", "Ctrl_L"}),  # ⌃⌘Q: both keys swapped, the same chord
            ):
                x.keys("+Super_L", *(f"+{m}" for m in mods))
                before, held = set(x.down), set()
                for e in x.keys(key):
                    if e == f"+{key}":
                        held = set(before)
                    (before.add if e[0] == "+" else before.discard)(e[1:])
                self.assertEqual(held, want, key)
                self.assertIn("Ctrl_L", x.down, "⌘ is Ctrl again")
                x.keys(*(f"-{m}" for m in mods), "-Super_L")
                self.assertUp(x)

    def test_every_other_cmd_shortcut_stays_ctrl(self):
        system = {("Tab", ""), ("Tab", "Shift_L"), ("grave", ""), ("grave", "Shift_L"), ("Space", ""), ("Esc", "Alt_L"), ("h", "")}
        system |= {(d, "Shift_L") for d in "345"}
        for _, x in self.each():
            for key in keys.WM_PASS_KEYS:
                for mod in ("", "Shift_L", "Alt_L"):
                    if (key, mod) in system:
                        continue
                    x.keys("+Super_L", *([f"+{mod}"] if mod else []))
                    self.assertEqual(x.keys(key), [f"+{key}", f"-{key}"], (mod, key))
                    self.assertEqual(x.down, {"Ctrl_L", mod} - {""})
                    x.keys("-Super_L", *([f"-{mod}"] if mod else []))
            self.assertUp(x)

    def test_same_targets_as_in_other_apps(self):
        for wm in keys.WM_KEYS:
            cfg = keys.render(keys.resolve(self.state), wm=wm)
            parity = next(e for e in cfg["keymap"] if e["name"].startswith("macOS system shortcuts"))["remap"]
            daw = next(e for e in cfg["keymap"] if e["name"].startswith("DAWs:"))["remap"]
            for daw_key, key in (("Ctrl_L-Space", "Super_L-Space"), ("Ctrl_L-Alt-Esc", "Super_L-Alt-Esc"), ("Ctrl_L-h", "Super_L-h")):
                self.assertEqual(daw[daw_key], parity[key], (wm, key))

    def test_goes_with_the_daw_group(self):
        # Without the swap a physical Control is Ctrl, so none of this may apply.
        def names(cfg):
            return [e["name"] for e in cfg["modmap"] + cfg["keymap"] if "DAWs:" in e["name"] or e.get("mode")]

        self.assertEqual(len(names(keys.render(keys.resolve(self.state)))), 4)
        self.seed.write_text(json.dumps({"groups": {"daw-cmd": False}}))
        self.assertEqual(names(keys.render(keys.resolve(self.state))), [])
        self.seed.write_text(json.dumps({"apps": {"REAPER": {"off": ["daw-cmd"]}}}))
        for _, x in self.each():
            self.assertEqual(x.keys("+Ctrl_L", "Tab", "-Ctrl_L"), ["+Ctrl_L", "+Tab", "-Tab", "-Ctrl_L"])
            self.assertUp(x)

    def test_press_and_release_keys_are_checked(self):
        for bad in ({"press": "Nope"}, {"release": "Ctrl-a"}):
            with self.assertRaises(keys.KeysError):
                keys.check({"keymap": [{"name": "x", "remap": {"a": [bad]}}]})


class WmKey(Scratch):
    """The window-manager key: Right Alt for niri, Meta (via a virtual
    modifier) for Plasma (keys.py module docstring, docs/KWIN.md §4.5)."""

    def render(self, wm, **kw):
        cfg = keys.render(keys.resolve(self.state), wm=wm, **kw)
        keys.check(cfg)
        return cfg

    def test_niri_is_the_groups_as_written(self):
        cfg = self.render(keys.WM_RALT)
        self.assertEqual(cfg, keys.render(keys.resolve(self.state)), "ralt is the default")
        self.assertEqual(cfg.get("virtual_modifiers", []), [])
        self.assertEqual(cfg["modmap"][0]["remap"]["CapsLock"]["hold"], "Alt_R")
        self.assertNotIn(keys.WM_ENTRY_NAME, [e["name"] for e in cfg["keymap"]])
        self.seed.write_text(json.dumps({"groups": {"symbols": True}}))
        on = keys.render(keys.resolve(self.state))
        for name in ("Symbols layer (Right Super held)", "Right ⌘ = the system's Super key (Right ⌘ L locks)"):
            e = next(x for x in on["keymap"] if x["name"] == name)
            self.assertIn("REAPER", e["application"]["not"], name)
        parity = next(e for e in cfg["keymap"] if e["name"].startswith("macOS system shortcuts"))
        self.assertEqual(parity["remap"]["Ctrl-Up"], "Ctrl-Alt_R-Up")

    def test_plasma_holds_a_virtual_modifier_that_sends_meta(self):
        self.seed.write_text(json.dumps({"groups": {"right-ctrl-mod": True, "symbols": True}}))
        cfg = self.render(keys.WM_META)
        self.assertEqual(cfg["virtual_modifiers"], [keys.WM_VMOD])
        holds = {k: v["hold"] for e in cfg["modmap"] for k, v in e["remap"].items() if "hold" in v}
        self.assertEqual(holds, {"Esc": "F24", "CapsLock": "F24", "Ctrl_R": "F24"})
        taps = {k: v["tap"] for e in cfg["modmap"] for k, v in e["remap"].items() if "tap" in v}
        self.assertEqual(taps, {"Esc": "Esc", "CapsLock": "Esc", "Ctrl_R": "Ctrl_R"})
        # First, before per-app and every other entry, so nothing else takes the key.
        first = cfg["keymap"][0]
        self.assertEqual(first["name"], keys.WM_ENTRY_NAME)
        self.assertNotIn("exact_match", first, "held Shift / Ctrl / Alt stay held")
        for k in ("t", "Left", "Space", "Tab", "Enter", "Backspace", "1", "slash", "F5", "Home", "PageDown", "Esc"):
            self.assertEqual(first["remap"][f"F24-{k}"], f"Super_L-{k}")
        self.seed.write_text(json.dumps({"groups": {"symbols": True}}))
        on = keys.render(keys.resolve(self.state))
        for name in ("Symbols layer (Right Super held)", "Right ⌘ = the system's Super key (Right ⌘ L locks)"):
            e = next(x for x in on["keymap"] if x["name"] == name)
            self.assertIn("REAPER", e["application"]["not"], name)
        parity = next(e for e in cfg["keymap"] if e["name"].startswith("macOS system shortcuts"))
        self.assertEqual(parity["remap"]["Ctrl-Up"], "Ctrl-Super_L-Up")
        self.assertEqual(parity["remap"]["Ctrl-Super_L-q"], "Ctrl-Super_L-q")
        self.assertFalse(any("Alt_R" in json.dumps(e) for e in cfg["keymap"] + cfg["modmap"]))
        # ⌘ and Right ⌘ (symbols) are untouched.
        plain = keys.render(keys.resolve(self.state))
        for name in ("Cmd shortcuts (non-terminal)", "Symbols layer (Right Super held)", "Text navigation and editing"):
            self.assertEqual(next(e for e in cfg["keymap"] if e["name"] == name), next(e for e in plain["keymap"] if e["name"] == name))

    def test_right_cmd_is_plain_super_and_locks(self):
        """Right ⌘ is no macOS ⌘: no ⌘→Ctrl group maps it, and Right ⌘ L is
        ⌃⌘Q (Loft's Lock Screen: niri's Super+Ctrl+Q, KWin's Meta+Ctrl+Q),
        exactly, on both window-manager keys."""
        for wm in (keys.WM_RALT, keys.WM_META):
            cfg = self.render(wm)
            entries = [e for e in cfg["keymap"] if any(k.startswith("Super_R-") for k in e["remap"])]
            self.assertEqual([e["name"] for e in entries], ["Right ⌘ = the system's Super key (Right ⌘ L locks)"], wm)
            self.assertEqual(entries[0]["remap"], {"Super_R-l": "Ctrl-Super_L-q"})
            self.assertTrue(entries[0]["exact_match"])
        # The symbols layer, when on, comes first and keeps Right ⌘ L as its symbol.
        self.seed.write_text(json.dumps({"groups": {"symbols": True}}))
        names = [e["name"] for e in self.render(keys.WM_META)["keymap"]]
        self.assertLess(names.index("Symbols layer (Right Super held)"), names.index("Right ⌘ = the system's Super key (Right ⌘ L locks)"))

    def test_plasma_without_a_hold_adds_nothing(self):
        self.seed.write_text(json.dumps({"groups": {"dual-role": False}}))
        cfg = self.render(keys.WM_META)
        self.assertEqual(cfg.get("virtual_modifiers", []), [])
        self.assertNotIn(keys.WM_ENTRY_NAME, [e["name"] for e in cfg["keymap"]])
        # Just the dual-role keys (a nested session's xremap) bring the entry along.
        cfg = self.render(keys.WM_META, only_groups=["dual-role"])
        self.assertEqual([e["name"] for e in cfg["keymap"]], [keys.WM_ENTRY_NAME])

    def test_leave_alone_covers_the_wm_key(self):
        self.write_list(["steam"])
        cfg = self.render(keys.WM_META, leave=["steam"])
        self.assertIn("steam", cfg["keymap"][0]["application"]["not"])

    def test_which_key(self):
        self.assertEqual(keys.wm_key(self.state), keys.WM_RALT)
        with mock.patch.dict(os.environ, {"XDG_CURRENT_DESKTOP": "KDE"}):
            self.assertEqual(keys.wm_key(self.state), keys.WM_META)
            # What the last write recorded beats the desktop…
            keys.write_xremap(self.state, keys.WM_RALT)
            self.assertEqual(keys.wm_key(self.state), keys.WM_RALT)
        self.assertEqual(keys.wm_key_file(self.state).read_text(), "ralt\n")
        # …the units' $LOFT_WM_KEY beats the record, and --wm-key beats both.
        with mock.patch.dict(os.environ, {keys.WM_KEY_ENV: "meta"}):
            self.assertEqual(keys.wm_key(self.state), keys.WM_META)
            self.assertEqual(keys.wm_key(self.state, "ralt"), keys.WM_RALT)
            r = keys.write_xremap(self.state)
        self.assertEqual(r["wmKey"], keys.WM_META)
        self.assertTrue(r["changed"])
        self.assertEqual(self.config()["keymap"][0]["name"], keys.WM_ENTRY_NAME)
        # A runtime edit (Settings, a terminal) keeps the session's key.
        keys.edit(self.state, lambda l: l.update({"remap": {"Super_L-F1": "F1"}}))
        self.assertEqual(self.config()["virtual_modifiers"], [keys.WM_VMOD])
        with mock.patch.dict(os.environ, {keys.WM_KEY_ENV: "hyper"}), self.assertRaises(SystemExit):
            keys.wm_key(self.state)

    def test_virtual_modifiers_are_checked(self):
        cfg = self.render(keys.WM_META)
        cfg["keymap"][0]["remap"]["F23-a"] = "b"
        with self.assertRaises(SystemExit):
            keys.check(cfg)
        cfg["virtual_modifiers"] = ["Shift_L"]
        with self.assertRaises(SystemExit):
            keys.check(cfg)


if __name__ == "__main__":
    unittest.main()
