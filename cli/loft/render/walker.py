"""Unit `walker`: walker.css, the colors Spotlight's walker theme imports
(colors.css → <state>/current/walker.css; walker re-reads it on every open,
so there is no hook).

  colors    the palette
  material  the glass: `loft_menu_*` are the menus' neutral colors (look.menu),
            with the Liquid Glass slider and the accessibility settings;
            the older names keep the theme's opacity and stroke
  launcher  `glass`: the launcher sheet's glass strength relative to the
            material (opacity × glass, at most 0.92)
"""

from __future__ import annotations

from pathlib import Path

from .. import color as c
from . import look
from .unit import Source, Unit, template


def inputs(src: Source) -> dict:
    m, colors = src.facet("material"), src.facet("colors")
    g = m["glass"]
    return {
        "surfaces": look.surfaces(colors, m, src.res.transparency, src.res.accessibility),
        "name": src.res.name,
        "colors": {k: src.facet("colors")[k] for k in ("polarity", "palette")},
        "glass": {k: g[k] for k in ("opacity", "border", "borderOpacity")},
        "launcher": {"glass": src.facet("launcher")["glass"]},
    }


def render(i: dict, template_dir: Path) -> dict:
    v = look.palette_vars(i["name"], i["colors"])
    p = look.palette(i["colors"])
    g = i["glass"]
    tint, opacity = look.NEUTRAL[look.dark(i["colors"])]["tint"], float(g["opacity"])
    v["launcher_glass"] = c.rgba(tint, min(opacity * float(i["launcher"]["glass"]), 0.92))
    v["glass_stroke"] = c.rgba(c.hex6(g["border"]), float(g["borderOpacity"]))
    v["launcher_selection"] = c.rgba(p["text"], 0.12)
    v.update({f"menu_{k}": x if k == "alpha" else look.css(x) for k, x in look.menu(i["surfaces"]).items()})
    return {"walker.css": template(template_dir, "walker.css", v)}


UNIT = Unit(
    name="walker",
    reads=("colors", "material", "launcher"),
    files=("walker.css",),
    inputs=inputs,
    render=render,
    hook=None,
    module=__file__,
    templates=("walker.css",),
)
