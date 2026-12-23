"""Unit `kdecoration`: kdecoration.ini, the appearance of Loft's KWin
decoration (dev.loft.decoration, kdecoration/).

The decoration is macOS Tahoe's title bar (kdecoration/tahoe.h): its beads,
outline and shadow come in a light and a dark set (`Appearance`, from the
colors' polarity), and the traffic lights are fixed colors, as on macOS. The
bar itself is the window's own glass: the same tint and alpha Kvantum fills
windows with (qt.py), so the two read as one surface, with KWin's blur behind
both. The frame's highlight is brightest along the top. (The plugin also reads
[Metrics] CornerRadius / TitleBarHeight / FontSize; docs/KWIN.md §4.4.)

  colors    polarity
  material  glass, the dials and accessibility → tint and alpha

The plugin reads `<state>/current/kdecoration.ini` and watches it (and the
`current` link), so no hook: a theme change repaints open windows at once.
Without the file it is Tahoe dark.
"""

from __future__ import annotations

from pathlib import Path

from .. import color as c
from . import look
from .unit import Source, Unit, template


# KDE's QML (Kirigami) apps: they load Kvantum for their controls, but their
# window is opaque. Window classes (Wayland app ids). A missing one shows an
# unblurred, still readable bar; add it here.
OPAQUE_WINDOWS = tuple(
    f"org.kde.{a}"
    for a in (
        "alligator angelfish arianna audiotube discover elisa filelight francis haruna isoimagewriter itinerary kalk "
        "kasts kclock koko kontrast krecorder kweather merkuro.calendar merkuro.contact merkuro.mail neochat "
        "plasma-systemmonitor plasmatube spectacle tokodon"
    ).split()
)


def inputs(src: Source) -> dict:
    m, tr, a11y = src.facet("material"), src.res.transparency, src.res.accessibility
    colors = {k: src.facet("colors")[k] for k in ("polarity", "palette")}
    dark = look.dark(colors)
    sf = look.surfaces(colors, m, tr, a11y)
    return {
        "name": src.res.name,
        "dark": dark,
        "surfaces": {k: sf[k] for k in ("tint", "window", "text", "secondary", "hairline", "edgeTop")},
        "windowAlpha": look.window_alpha(m, dark, tr, a11y),
    }


def variables(i: dict) -> dict[str, str]:
    n, dark = i["surfaces"], i["dark"]
    fill = look.window_fill(n, i["windowAlpha"])
    # KWin draws a dark outline outside the frame, so light glass has a white
    # line inside it.
    top, edge = (n["edgeTop"], n["hairline"]) if dark else ("#fffffff2", "#ffffff66")
    return {
        "name": i["name"],
        "appearance": "dark" if dark else "light",
        "bar": fill[0],
        "bar_inactive": fill[1],
        "bar_opaque": n["window"],
        "opaque_windows": ",".join(OPAQUE_WINDOWS),
        "text": n["text"],
        "text_inactive": n["secondary"],
        "edge_top": top,
        "edge": edge,
        "edge_top_inactive": c.with_alpha(top, c.parse(top)[3] * 0.6),
        "edge_inactive": c.with_alpha(edge, c.parse(edge)[3] * 0.6),
    }


def render(i: dict, template_dir: Path) -> dict:
    return {"kdecoration.ini": template(template_dir, "kdecoration.ini", variables(i))}


UNIT = Unit(
    name="kdecoration",
    reads=("colors", "material"),
    files=("kdecoration.ini",),
    inputs=inputs,
    render=render,
    hook=None,
    module=__file__,
    templates=("kdecoration.ini",),
)
