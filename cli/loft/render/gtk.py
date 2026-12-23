"""Unit `gtk`: gtk.css, imported by ~/.config/gtk-{3,4}.0/gtk.css.

  colors    libadwaita named colors, Loft's palette, color-scheme
  material  the neutral material (look.surfaces: every surface, menus), glass
            sidebars (over the compositor's blur, opaque without; their alpha
            through the Transparency dial), specular
  shape     the window radius

Menus (GTK 3 menus, GTK 4 popover menus, and through them Chromium /
Electron context menus) follow the shell's MenuPanel (look.menu).

Hook: gsettings color-scheme and the polarity's GTK base stylesheet (the
CSS itself applies to new windows).
"""

from __future__ import annotations

from pathlib import Path

from .. import color as c
from ..openwin import session
from . import look
from .unit import Source, Unit, template


def inputs(src: Source) -> dict:
    m = src.facet("material")
    colors = {k: src.facet("colors")[k] for k in ("polarity", "palette")}
    tr, a11y = src.res.transparency, src.res.accessibility
    return {
        "name": src.res.name,
        "colors": colors,
        "surfaces": look.surfaces(colors, m, tr, a11y),
        # Files' glass (Nautilus) needs a blur behind it, which only niri gives
        # it (a window rule); KWin has no such rule, so there it is opaque.
        "sidebarAlpha": 1.0 if session() == "kwin" else look.window_alpha(m, look.dark(colors), tr, a11y),
        "specular": m["glass"]["specular"],
        "windowRadius": src.facet("shape")["radius"]["window"],
    }


def variables(i: dict) -> dict[str, str]:
    v = look.palette_vars(i["name"], i["colors"])
    p = look.palette(i["colors"])
    dark = look.dark(i["colors"])
    n, alpha = i["surfaces"], i["sidebarAlpha"]
    ink = "#ffffff" if dark else "#000000"
    # The neutral material (look.surfaces); `n_*` so the palette's own names
    # stay what they are for custom CSS (@loft_*).
    v.update(
        {
            "n_window": n["window"],
            "n_view": n["view"],
            "n_raised": n["raised"],
            "n_control": n["control"],
            "n_text": n["text"],
            "n_secondary": n["secondary"],
            "n_disabled": n["disabled"],
            "n_border": c.mix(n["window"], ink, 0.14),
            "n_chrome": c.mix(n["window"], n["raised"], 0.5),  # header bars
            "n_selection": n["selection"],
            "n_on_selection": n["onSelection"],
            "n_quiet": n["quiet"],
            # A control's outline: the light along its top, a faint line round it.
            "n_edge_top": c.rgba("#ffffff", 0.2 if dark else 0.6),
            "n_edge": c.rgba(ink, 0.06),
            "n_button": look.css(look.veil(dark, 0.1 if dark else 0.06)),
            "n_button_hover": look.css(look.veil(dark, 0.13 if dark else 0.09)),
            "n_button_press": look.css(look.veil(dark, 0.17 if dark else 0.14)),
            "n_scroll": c.rgba(ink, 0.34 if dark else 0.28),
            "n_scroll_hover": c.rgba(ink, 0.55 if dark else 0.48),
        }
    )
    v.update(
        {
            "window_radius": c.num(i["windowRadius"]),
            # Traffic lights (close / minimize / zoom), Aqua colors: fixed
            # across themes so they read the same everywhere.
            "traffic_close": "#ff5f57",
            "traffic_minimize": "#febc2e",
            "traffic_zoom": "#28c840",
            "traffic_inactive": c.rgba(ink, 0.22),
            "traffic_glyph": "rgba(0, 0, 0, 0.55)",
            "specular": c.rgba("#ffffff", min(1.0, float(i["specular"]) * (0.35 if dark else 0.7))),
            # Glass sidebars in GTK apps (Nautilus): the theme's glass tint over
            # the blur niri draws behind the window; opaque without blur. The
            # alpha (look.gtk_glass_alpha) is dense enough that sidebar text
            # reads over any wallpaper at the theme's level, then the dial's.
            "gtk_sidebar_glass": c.rgba(n["tint"], alpha) if alpha < 1 else n["window"],
            "gtk_pane": look.css(n["pane"]),
            "pane_margin": str(look.SIDEBAR["margin"]),
            "pane_radius": str(look.SIDEBAR["radius"]),
            "gtk_sidebar_hover": look.css(look.veil(dark, 0.07)),
            "gtk_sidebar_selected": look.css(look.veil(dark, 0.13 if dark else 0.1)),
            "gtk_hairline": look.css(n["separator"]),
            # Selected files / items: solid, as in Finder.
            "gtk_selection": n["selection"],
            "gtk_selection_hover": c.lighten(n["selection"], 0.03),
            # Raised surfaces (popovers, menus, dialogs, cards).
            "gtk_raised": n["raised"],
        }
    )
    # Menus (context, menu bar, popover menus; Chromium reads them too): the
    # shell's MenuPanel, look.menu. GTK CSS takes rgba(), not #rrggbbaa.
    mn = look.menu(n)
    v.update({f"menu_{k}": (x if k == "alpha" else look.css(x)) for k, x in mn.items()})
    v.update({f"menu_{k}": str(x) for k, x in look.MENU.items()})
    # GTK 3 menu items: the row height less their 3 px top and bottom padding.
    v["menu_row_inner"] = str(look.MENU["row_height"] - 6)
    return v


def render(i: dict, template_dir: Path) -> dict:
    return {"gtk.css": template(template_dir, "gtk.css", variables(i))}


UNIT = Unit(
    name="gtk",
    reads=("colors", "material", "shape"),
    files=("gtk.css",),
    inputs=inputs,
    render=render,
    hook="gtk",
    module=__file__,
    templates=("gtk.css",),
)
