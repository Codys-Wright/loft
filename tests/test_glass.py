"""The neutral material (render/look.py surfaces; docs/DESIGN-GOLDEN-GATE.md
"Neutral material"): text on glass keeps WCAG AA over any wallpaper, at every
position of the Transparency slider, and the surfaces have no color of their own.

Run: PYTHONPATH=cli python3 -m unittest tests.test_glass -v
"""

from __future__ import annotations

import contextlib
import io
import itertools
import json
import re
import tempfile
import unittest
from pathlib import Path

from loft import color as c
from loft.cli import main
from loft.render import kdecoration, look, qt

ROOT = Path(__file__).resolve().parent.parent
BASE = {"bg": "#1a1b26", "surface": "#24283b", "overlay": "#414868", "text": "#c0caf5", "subtext": "#a9b1d6",
        "accent": "#7aa2f7", "accent2": "#bb9af7", "urgent": "#f7768e", "ok": "#9ece6a", "warn": "#e0af68"}  # fmt: skip
ACCENTS = ("#7aa2f7", "#0a84ff", "#ffd60a", "#9ff0d0", "#ff5f9e", "#3b2f63", "#ffffff", "#000000")
# The extremes: a blurred wallpaper is always somewhere between.
WALLPAPERS = ("#000000", "#ffffff")
LEVELS = (None, 0.0, 0.25, 0.5, 0.75, 1.0)


def cases():
    for polarity, accent, opacity, level, blurred, more in itertools.product(
        ("dark", "light"), ACCENTS, (0.0, 0.45, 0.9), LEVELS, (True, False), (True, False)
    ):
        colors = {"polarity": polarity, "palette": dict(BASE, accent=accent)}
        material = {"glass": {"opacity": opacity}, "blur": {"enabled": blurred, "noise": 0, "saturation": 1, "xray": False}}
        tr = {} if level is None else {"level": level}
        a11y = {"increaseContrast": True} if more else {}
        yield (polarity, accent, opacity, level, blurred, more), colors, material, tr, a11y


def over(col: str, under: str) -> str:
    return c.mix(under, c.hex6(col), c.parse(col)[3])


def grey(col: str) -> bool:
    r, g, b, _ = c.parse(col)
    return r == g == b


class Glass(unittest.TestCase):
    def readable(self, text: str, on: str, msg):
        self.assertGreaterEqual(c.contrast(text, on), look.READABLE, (msg, text, on))

    def test_text_over_any_wallpaper(self):
        for case, colors, material, tr, a11y in cases():
            sf = look.surfaces(colors, material, tr, a11y)
            m = look.menu(sf)
            r = qt.roles({"colors": colors, "surfaces": sf, "windowAlpha": look.window_alpha(material, colors["polarity"] == "dark", tr, a11y)})
            for wall in WALLPAPERS:
                panel, window = over(m["fill"], wall), over(r["glass"], wall)
                for t in (m["text"], m["subtext"]):
                    self.readable(t, panel, (case, "menu", wall))
                    self.readable(t, m["solid"], (case, "opaque menu"))
                for t in (r["text"], r["subtext"]):
                    self.readable(t, window, (case, "window", wall))
                for veil in ("button", "button_hover", "button_press", "field", "hover", "press", "selection_inactive"):
                    self.readable(r["text"], over(r[veil], window), (case, veil, wall))
                pane = over(r["pane"], window)  # a sidebar
                for t in (r["text"], r["subtext"]):
                    self.readable(t, pane, (case, "pane", wall))
                for t in (r["text"], r["subtext"]):  # labels in a group box
                    self.readable(t, over(r["group"], window), (case, "group", wall))
                for strength in (0.07, 0.1, 0.13, 0.17 if case[0] == "dark" else 0.14):  # gtk.css, in Nautilus's sidebar
                    self.readable(r["text"], over(look.veil(case[0] == "dark", strength), pane), (case, "gtk", strength, wall))
                for veil in ("hover", "press", "selection_inactive"):
                    self.readable(r["text"], over(r[veil], pane), (case, veil, "pane", wall))
            self.readable(m["hover_fg"], m["hover"], (case, "selection"))

    def test_surfaces_are_neutral(self):
        for case, colors, material, tr, a11y in cases():
            sf = look.surfaces(colors, material, tr, a11y)
            for k, v in sf.items():
                if k not in ("accent", "selection", "onSelection", "floor", "curve", "menuAlpha", "shadows"):
                    self.assertTrue(grey(v), (case, k, v))

    def test_slider_moves_the_glass(self):
        for polarity in ("dark", "light"):
            got = [look.gtk_glass_alpha({"glass": {"opacity": 0.45}}, polarity == "dark", {"level": x / 10}) for x in range(11)]
            self.assertEqual(got, sorted(got, reverse=True))
            self.assertEqual(len(set(got)), 11, "no dead stretch")

    def test_the_slider_drives_native_apps(self):
        # `glass` (the Liquid Glass slider) wins over the theme and the dial.
        for polarity in ("dark", "light"):
            m, d = {"glass": {"opacity": 0.45}}, polarity == "dark"
            got = [look.gtk_glass_alpha(m, d, {"glass": x / 10, "level": 1.0}) for x in range(11)]
            self.assertEqual(got, sorted(got))
            self.assertEqual((got[0], got[-1]), (look.floor_alpha(look.NEUTRAL[d]["tint"], look.NEUTRAL[d]["text"], look.NEUTRAL[d]["secondary"]), 0.97))

    def test_the_title_bar_is_the_window(self):
        for case, colors, material, tr, a11y in cases():
            sf = look.surfaces(colors, material, tr, a11y)
            wa = look.window_alpha(material, colors["polarity"] == "dark", tr, a11y)
            v = kdecoration.variables({"name": "x", "dark": colors["polarity"] == "dark", "surfaces": sf, "windowAlpha": wa})
            r = qt.roles({"colors": colors, "surfaces": sf, "windowAlpha": wa})
            self.assertEqual((v["bar"], v["bar_inactive"]), (r["glass"], r["glass_inactive"]), case)
            for t in (v["text"], v["text_inactive"]):
                self.assertEqual(len(v["bar_opaque"]), 7)
                self.readable(t, v["bar_opaque"], (case, "opaque title"))
            for wall in WALLPAPERS:
                self.readable(v["text"], over(v["bar"], wall), (case, "title"))
                self.readable(v["text_inactive"], over(v["bar_inactive"], wall), (case, "title in the background"))

    def test_solid(self):
        _, colors, material, _, _ = next(cases())
        for a11y, m in (({"reduceTransparency": True}, material), ({}, {**material, "glass": {"opacity": 1.0}})):
            sf = look.surfaces(colors, m, {}, a11y)
            self.assertEqual(sf["menuAlpha"], 1.0)
            self.assertEqual(look.menu(sf)["fill"], sf["raised"])
        for a11y in ({"reduceTransparency": True}, {"increaseContrast": True}):
            self.assertEqual(look.window_alpha(material, True, {}, a11y), 1.0)
        off = {**material, "blur": {**material["blur"], "enabled": False}}
        self.assertEqual(look.window_alpha(off, True), 1.0)
        self.assertGreaterEqual(look.surfaces(colors, off)["menuAlpha"], look.UNBLURRED)

    def test_the_shell_uses_the_same_curve(self):
        # Theme.menuFill is look.glass_alpha in QML; both must move together.
        qml = (ROOT / "src" / "services" / "Theme.qml").read_text()
        line = re.search(r"property color menuFill:.*", qml).group()
        self.assertIn("neutral.floor + (0.97 - neutral.floor) * Math.pow(glass, neutral.curve ?? 2)", line)
        self.assertIn(f"blur ? 0 : {look.UNBLURRED}", line)
        self.assertAlmostEqual(look.glass_alpha(1.0, 0.8, True), 0.97)

    def test_the_liquid_glass_theme(self):
        for ref, polarity in (("liquid-glass", "dark"), ("liquid-glass@light", "light")):
            with tempfile.TemporaryDirectory() as d, contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(main(["theme", "render", ref, d + "/out"]), 0)
                t = json.loads((Path(d) / "out" / "theme.json").read_text())
            self.assertEqual(t["polarity"], polarity)
            for k in ("bg", "surface", "overlay", "text", "subtext"):
                self.assertTrue(grey(t["palette"][k]), (ref, k))
            self.readable(t["palette"]["text"], t["palette"]["bg"], ref)
            self.assertTrue(t["glass"]["blur"])


if __name__ == "__main__":
    unittest.main()
