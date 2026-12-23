"""macOS keyboard parity (cli/loft/parity.py, docs/PLAN.md §5): the binds and the
xremap group generated from keymap/parity.json are committed and current, every
remap lands on a KWin shortcut, and — the conflict Option A has to avoid — no key
that xremap sends *apps* (⌥←/→ → Ctrl+←/→ for word navigation, ⌘C → Ctrl+C, …) is
one of Loft's shortcuts, which would swallow it.
"""

from __future__ import annotations

import unittest

from loft import keys, kwinkeys, parity

# xremap outputs that are meant for the shell, not the app: ⌘Q → Alt+F4 (the
# quit guard's bind).
FOR_LOFT = {"Alt-F4"}

XMODS = {"ctrl": "Ctrl", "control": "Ctrl", "c": "Ctrl", "alt": "Alt", "alt_l": "Alt", "m": "Alt", "alt_r": "Alt",
         "shift": "Shift", "super_l": "Super", "super_r": "Super", "super": "Super", "win": "Super"}
XKEYS = {"esc": "escape", "enter": "return", "leftbrace": "bracketleft", "rightbrace": "bracketright", "dot": "period"}


def as_qt(combo: str) -> str | None:
    """An xremap combination as the KWin shortcut it would fire (Qt portable text)."""
    *mods, key = combo.split("-")
    k = key.lower().replace("_", "")
    return kwinkeys.qt_keys("+".join([XMODS[m.lower()] for m in mods] + [XKEYS.get(k, k)]))


def shortcuts() -> dict[str, kwinkeys.Action]:
    actions, _ = kwinkeys.build(parity.SHELL_BINDS.read_text().replace("@IPC@", '"qs" "ipc" "call"'))
    return {a.keys: a for a in actions}


def outputs(action) -> list[str]:
    if isinstance(action, str):
        return [action]
    if isinstance(action, list):
        return [x for a in action for x in outputs(a)]
    return []


class Generated(unittest.TestCase):
    def test_committed_files_are_current(self):
        binds, mac = parity.expected()
        self.assertEqual(parity.SHELL_BINDS.read_text(), binds, "python3 -m loft.parity --write")
        self.assertEqual(parity.MAC_JSON.read_text(), mac, "python3 -m loft.parity --write")

    def test_group_renders_and_checks(self):
        model = {"virtual_modifiers": [], "classes": keys.defaults()["classes"], "apps": {}, "remap": {},
                 "groups": [parity.xremap_group(parity.load())]}
        cfg = keys.render(model)
        keys.check(cfg)
        self.assertTrue(cfg["keymap"][0]["exact_match"], "⌃⇧← (select by word) must not count as ⌃←")

    def test_group_comes_before_the_cmd_groups(self):
        ids = [g["id"] for g in keys.defaults()["groups"]]
        self.assertLess(ids.index(parity.GROUP_ID), ids.index("cmd"))
        self.assertLess(ids.index(parity.GROUP_ID), ids.index("cmd-terminal"))


class Lands(unittest.TestCase):
    def setUp(self):
        self.remap = keys.for_wm_key(parity.xremap_group(parity.load()))["remap"]
        self.shortcuts = shortcuts()

    def test_every_remap_lands_on_a_kwin_shortcut(self):
        for b in parity.load()["binds"]:
            src, _ = parity.xremap_pair(b)
            want = b["kde"] if parity.kwins_own(b) else b.get("kdeKeys") or kwinkeys.qt_keys(b["bind"])
            self.assertEqual(as_qt(self.remap[src]), want, b["id"])
            # ⌃←/→ are KWin's own Switch One Desktop (kwinkeys.KDE_OWNED_IPC).
            if not parity.kwins_own(b) and b["id"] not in ("space-left", "space-right"):
                self.assertIn(want, self.shortcuts, b["id"])

    def test_the_mac_ctrl_arrows(self):
        for src, want in {"Ctrl-Left": "Meta+Ctrl+Left", "Ctrl-Right": "Meta+Ctrl+Right", "Ctrl-Up": "Meta+Ctrl+Up",
                          "Ctrl-Down": "Meta+Ctrl+Down", "Ctrl-Shift-Left": "Meta+Ctrl+Shift+Left",
                          "Ctrl-Shift-Right": "Meta+Ctrl+Shift+Right"}.items():
            self.assertEqual(as_qt(self.remap[src]), want)
        self.assertEqual(self.shortcuts["Meta+Ctrl+Up"].id, "toggle-overview")

    def test_hide_is_not_the_wm_keys_meta_h(self):
        """KWin sees every Super as Meta, and Meta+H is the WM key's focus
        left, so ⌘H / ⌘M are Meta+Ctrl+Alt+H / M."""
        self.assertEqual(self.remap["Super_L-h"], "Ctrl-Alt-Super_L-h")
        self.assertEqual(self.remap["Super_L-m"], "Ctrl-Alt-Super_L-m")
        self.assertEqual((self.shortcuts["Meta+Ctrl+Alt+H"].command or [])[-2:], ["appmenu", "hide"])
        self.assertIn("slotSwitchWindowLeft", self.shortcuts["Meta+H"].js or "")


class WordNavigation(unittest.TestCase):
    """Option A's conflict: KWin sees xremap's output as real keys, so a
    shortcut on a key xremap sends an app would eat it."""

    def test_no_plain_ctrl_arrow_is_a_shortcut(self):
        have = shortcuts()
        for key in ("Left", "Right", "Up", "Down", "Home", "End", "Backspace", "Del"):
            for mods in ("Ctrl", "Ctrl+Shift"):
                self.assertNotIn(f"{mods}+{key}", have)

    def test_nothing_xremap_sends_apps_is_a_shortcut(self):
        have = shortcuts()
        checked = 0
        for g in keys.defaults()["groups"]:
            if g.get("section", "keymap") != "keymap":
                continue
            for action in g["remap"].values():
                for out in outputs(action):
                    mods = {m.lower() for m in out.split("-")[:-1]}
                    # Sent to KWin on purpose: the WM key, Right Super, ⌘ passed through.
                    if out in FOR_LOFT or {"alt_r", "super_r", "super_l"} & mods:
                        continue
                    qt = as_qt(out)
                    if qt is None:
                        continue
                    checked += 1
                    self.assertNotIn(qt, have, f"group {g['id']}: xremap sends apps {out}, but it's a shortcut")
        self.assertGreater(checked, 100)

    def test_option_arrows_still_reach_apps(self):
        groups = {g["id"]: g for g in keys.defaults()["groups"]}
        self.assertEqual(groups["text-editing"]["remap"]["Alt-Left"], "Ctrl-Left")
        self.assertEqual(groups["text-editing"]["remap"]["Alt-Right"], "Ctrl-Right")
        # …and physical ⌥← isn't a key the parity group takes.
        self.assertNotIn("Alt-Left", groups[parity.GROUP_ID]["remap"])


if __name__ == "__main__":
    unittest.main()
