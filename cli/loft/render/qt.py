"""Unit `qt`: Qt / KDE apps (Dolphin first) in the Golden Gate look.

  kde.colors         a KDE color scheme ("Loft"): the colors for KColorScheme
                     and the app palette (Dolphin's view is KColorScheme::View)
  kvantum.kvconfig   a Kvantum theme ("Loft"): translucent windows (the glass
  kvantum.svg        niri blurs by rule; under KWin Kvantum asks for KWin's
                     blur, `blurring`), opaque views,
                     rounded selection pills, flat toolbar buttons, the
                     theme's accent; every element Kvantum draws for Dolphin
                     is generated here, so nothing falls back to Kvantum's
                     built-in (Enlightenment-grey) default theme
  dolphin.qss        a Qt style sheet the dolphin launcher passes with
                     -stylesheet: Places rows inset like Nautilus's sidebar

  colors    palette, polarity
  material  glass opacity / blur, the Transparency dial and the accessibility
            switches → the neutral material (look.surfaces): windows, menus
  shape     control radius (buttons, pills)

Every surface is neutral (docs/DESIGN-GOLDEN-GATE.md, "Neutral material"); the
accent is in selections, focus rings and the default button. Menus are the
shell's (look.menu, look.MENU): translucent glass Kvantum asks KWin to blur.

Nothing here is global (global mode is qtglobal.py): the `qt` hook (hooks.py) links these files in as the
Kvantum theme `Loft` and the color scheme `Loft`, assigns the Kvantum theme
to the apps listed in ~/.config/loft/qt.json only (kvantum.kvconfig
[Applications]), and writes the style / scheme keys into those apps' own rc
files (dolphinrc [KDE] widgetStyle, [UiSettings] ColorScheme), which KDE apps
read only when no KDE platform theme runs: Plasma sessions keep their own look.
"""

from __future__ import annotations

from pathlib import Path

from .. import color as c
from . import look
from .unit import Source, Unit, template


def inputs(src: Source) -> dict:
    m, sh = src.facet("material"), src.facet("shape")
    colors = {k: src.facet("colors")[k] for k in ("polarity", "palette")}
    tr, a11y = src.res.transparency, src.res.accessibility
    sf = look.surfaces(colors, m, tr, a11y)
    return {
        "name": src.res.name,
        "colors": colors,
        "surfaces": sf,
        # Windows: gtk.css's glass sidebar alpha (Nautilus) through the
        # Transparency dial and its GTK override, so both file managers read
        # alike (Dolphin reads its Kvantum theme at start, like GTK its CSS).
        "windowAlpha": look.window_alpha(m, look.dark(colors), tr, a11y),
        "radius": {"control": sh["radius"]["control"]},
    }


# ── colors ──────────────────────────────────────────────────────────────────


def _kde(col: str) -> str:
    """KDE color scheme syntax: r,g,b (opaque) or r,g,b,a."""
    r, g, b, a = c.parse(col)
    rgb = ",".join(str(round(x * 255)) for x in (r, g, b))
    return rgb if a >= 1 else f"{rgb},{round(a * 255)}"


def roles(i: dict) -> dict[str, str]:
    """Everything the templates and the SVG use, as #rrggbb[aa]: the neutral
    material (look.surfaces) with the palette's accent and status colors."""
    p, n = look.palette(i["colors"]), i["surfaces"]
    dark, wa = look.dark(i["colors"]), i["windowAlpha"]
    ink = "#ffffff" if dark else "#000000"
    white = dark and n["onSelection"] == "#ffffff"  # text on a solid accent

    return {
        **{k: p[k] for k in ("accent", "accent2", "urgent", "ok", "warn")},
        "bg": n["window"],
        "surface": n["raised"],
        "overlay": n["control"] if dark else "#dcdcdc",
        "text": n["text"],
        "subtext": n["secondary"],
        "disabled": n["disabled"],
        "quiet": n["quiet"],
        "view": n["view"],
        "view_alt": n["view"],  # no stripes: they end square beside round rows
        "raised": n["raised"],
        "control": n["control"],
        "glass": look.window_fill(n, wa)[0],
        "glass_inactive": look.window_fill(n, wa)[1],
        # Controls are a thin veil over the glass, not a block of color.
        "button": look.veil(dark, 0.1) if dark else c.with_alpha("#ffffff", 0.82),
        "button_hover": look.veil(dark, 0.13) if dark else c.with_alpha("#ffffff", 0.96),
        "button_press": look.veil(dark, 0.17 if dark else 0.09),
        "button_disabled": look.veil(dark, 0.05) if dark else c.with_alpha("#ffffff", 0.35),
        "hover": look.veil(dark, 0.07 if dark else 0.05),
        "press": look.veil(dark, 0.13 if dark else 0.09),
        "hairline": n["hairline"],
        "separator": n["separator"],
        # Controls' own outline: fainter than a menu's, they sit on glass.
        "edge": c.with_alpha(ink, c.parse(n["hairline"])[3] * (0.5 if dark else 0.75)),
        # The light along a control's top edge.
        "edge_top": c.with_alpha("#ffffff", 0.24) if dark else c.with_alpha("#ffffff", 0.95),
        "default": c.with_alpha(n["selection"], 0.94) if white else c.with_alpha(p["accent"], 0.34),
        "default_edge": c.with_alpha("#ffffff", 0.12) if white else c.with_alpha(p["accent"], 0.9),
        "default_top": c.with_alpha("#ffffff", 0.4) if white else c.with_alpha(p["accent"], 0.9),
        "pane": n["pane"],  # a sidebar floating in the window
        # Holds secondary text, which has nothing to spare at the floor: a grey
        # between the glass over black and over white moves both inward.
        "group": c.with_alpha("#4a4a4a", 0.2) if dark else c.with_alpha("#b0b0b0", 0.13),
        "field": look.menu(n)["field"],
        "focus": c.with_alpha(p["accent"], 0.8),
        # Selected rows: solid, as in Finder; grey when the window is behind.
        "selection": n["selection"],
        "on_selection": n["onSelection"],
        "selection_inactive": look.veil(dark, 0.14 if dark else 0.1),
        "on_accent": n["onSelection"],
        "scroll": c.with_alpha(ink, 0.34 if dark else 0.28),
        "scroll_hover": c.with_alpha(ink, 0.55 if dark else 0.48),
        "groove": c.with_alpha(ink, 0.14 if dark else 0.11),
        "dark": "true" if dark else "false",
        **{f"menu_{k}": v for k, v in look.menu(n).items() if k != "alpha"},
    }


def variables(i: dict) -> dict[str, str]:
    r = roles(i)
    v = {"name": i["name"], "polarity": i["colors"].get("polarity", "dark")}
    v.update({k: x for k, x in r.items()})
    v.update({f"kde_{k}": _kde(x) for k, x in r.items() if k != "dark"})
    v["ctl"] = str(_ctl(i))
    v["btn"] = str(BUTTON)
    v["pill"], v["field_round"] = str(_pill(i)), str(min(2 * FIELD, _pill(i)))
    v["pane"] = str(PANE)
    v["menu_pad"] = str(MENU_PAD)
    v["menu_side"] = str(MENU_SIDE)
    v["menu_row_frame"] = str(MENU_ROW)
    v["menu_row_side"] = str(MENU_INSET + MENU_PILL)
    v["menu_row_inset"] = str(look.MENU["row_inset"] - MENU_PILL)
    v["menu_separator_height"] = str(look.MENU["separator_height"])
    v["menu_shadow_depth"] = str(MENU_SHADOW)
    # KWin's blur behind a menu, rounded like it (Kvantum's maximum is 10).
    v["menu_blur_radius"] = str(min(10, MENU_RADIUS))
    # Dolphin's Places pane (dolphin.qss; Qt style sheets take rgba()).
    v["places_inset"] = "6"
    v["pane_radius"] = str(look.SIDEBAR["radius"])
    v.update({f"css_{k}": c.rgba(r[k], round(c.parse(r[k])[3], 3)) for k in ("pane", "edge", "edge_top")})
    return v


def _ctl(i: dict) -> int:
    """Control radius → the frame size of buttons, fields and pills (Kvantum
    draws a rounded corner inside the frame), 4..8 px."""
    return int(max(4, min(8, round(float(i["radius"]["control"])))))


# Larger controls round more than their frame allows: Kvantum's
# `frame.expansion` draws the `expand-*` parts, half of it in radius.
BUTTON = 6  # the frame of buttons and fields: what surrounds their text
PILL = 16  # radius the `expand-*` button parts are drawn for (scaled to fit)
FIELD = 10  # radius of text fields
PANE = 8  # frame of lists and text views: how far their rows sit inside
PANE_RADIUS = 11


def _pill(i: dict) -> int:
    """Buttons are capsules, as macOS's, up to 44 px tall; a theme with small
    control radii (shape) keeps its own."""
    r = float(i["radius"]["control"])
    return 44 if r >= 7 else max(2, round(2 * r))


# ── the Kvantum SVG ─────────────────────────────────────────────────────────
#
# Kvantum draws a widget from SVG elements found by id: an interior `E-STATE`
# and, when the section has a frame, eight frame parts `E-STATE-top`, `-left`,
# `-topleft`, … (sizes = frame.top/left/… in the kvconfig, here = the radius,
# so a corner part is exactly the rounded corner). States: normal, focused
# (hover), pressed, toggled (checked / selected), disabled, plus `-inactive`
# variants for a window in the background. An element that isn't there falls
# back to Kvantum's built-in theme, so every section Dolphin uses has its
# elements here.


def corner(part: str, f: float, r: float, inset: float = 0, width: float | None = None, off: float = 0, fx: float | None = None, out: float = 0) -> str:
    """One corner of a rounded rectangle, r in radius, inside a part fx wide
    and f tall (fx default f; the outer sides `off` further out: a menu's
    shadow; `out` more on the left / right: a row's inset). From `inset` inside
    the edge to the part's inner corner, or a band `width` thick.

    r may exceed f (up to about 1.4 f): a part can't be larger than the frame,
    and a menu's frame is its rows' padding. The curve then meets the edges at
    fx and f but passes where the circle of radius r does on the diagonal,
    close to the continuous corners macOS draws."""
    fx = f if fx is None else fx
    ox = off + out
    flip = ("right" in part, "bottom" in part)

    def at(x: float, y: float) -> str:
        px, py = (fx - x if flip[0] else ox + x), (f - y if flip[1] else off + y)
        return f"{c.num(round(px, 3))},{c.num(round(py, 3))}"

    def curve(i: float, back: bool = False) -> str:
        diagonal = r - (r - i) / 2**0.5  # where the circle crosses it

        def k(end: float) -> float:
            return i + (end - i) * 0.44772 if r <= end else (8 * diagonal - 4 * i - end) / 3

        p = [(i, f), (i, k(f)), (k(fx), i), (fx, i)]
        p = p[::-1] if back else p
        return f"{at(*p[0])} C{at(*p[1])} {at(*p[2])} {at(*p[3])}"

    if width is None:
        return f"M{curve(inset)} L{at(fx, f)} Z"
    return f"M{curve(inset)} L{curve(inset + width, back=True)} Z"


class Svg:
    def __init__(self) -> None:
        self.parts: list[str] = []
        self.defs: list[str] = []
        self.y = 0.0  # each element gets its own row, so nothing overlaps

    def _row(self, h: float) -> float:
        y = self.y
        self.y += h + 4
        return y

    @staticmethod
    def _paint(col: str | None) -> str:
        if not col:
            return 'fill="none"'
        r, g, b, a = c.parse(col)
        hx = c.hex6(col)
        return f'fill="{hx}"' + (f' fill-opacity="{c.num(a)}"' if a < 1 else "")

    def rect(self, id_: str, w: float, h: float, fill: str | None) -> None:
        y = self._row(h)
        self.parts.append(f'<rect id="{id_}" x="0" y="{c.num(y)}" width="{c.num(w)}" height="{c.num(h)}" {self._paint(fill)}/>')

    def gradient(self, id_: str, y0: float, y1: float, top: str, bottom: str) -> str:
        """A vertical fade in the using element's own coordinates; its paint."""

        def stop(at: int, col: str) -> str:
            return f'<stop offset="{at}" stop-color="{c.hex6(col)}" stop-opacity="{c.num(round(c.parse(col)[3], 4))}"/>'

        self.defs.append(f'<linearGradient id="{id_}" gradientUnits="userSpaceOnUse" x1="0" y1="{c.num(y0)}" x2="0" y2="{c.num(y1)}">{stop(0, top)}{stop(1, bottom)}</linearGradient>')
        return f'fill="url(#{id_})"'

    def framed(self, el: str, f: int, fill: str | None, stroke: str | None = None, sw: float = 1.0, interior: bool = True, r: float | None = None, inset: int = 0, fx: int | None = None, top: str | None = None) -> None:
        """A rounded rectangle cut into Kvantum's nine parts: frame size f
        (fx wide at the left and right, default f + inset), corner radius r
        (default f), an optional hairline sw thick inside the edge (`top`: its
        color along the top, fading into `stroke` round the corners). `inset`
        leaves that much of the left and right frame empty: a pill narrower
        than its row.

        The hairline is a filled shape, never an SVG stroke. Kvantum scales a
        part's bounding box (QSvgRenderer::boundsOnElement) onto its place,
        and QtSvg's box includes a stroke's width past the path's ends: a
        10 px edge became 11 px, so its fill was drawn short of the corners,
        a gap that grew with the widget. Every part's box must be exactly its
        frame size (tests/qt_corners.py)."""
        r = f if r is None else r
        fx = f + inset if fx is None else fx
        cx = fx - inset
        y = self._row(3 * f + 20)
        paint, line = self._paint(fill), self._paint(stroke)
        lit = self.gradient(f"{el}-edge", 0, f, top, stroke) if top and stroke else line
        w, o = c.num(sw), c.num(f - sw)  # hairline; its start on the bottom / right
        out = []
        # Corners: the filled corner and its hairline.
        for part, (px, py) in {"topleft": (0, y), "topright": (fx + 10, y), "bottomleft": (0, y + f + 10), "bottomright": (fx + 10, y + f + 10)}.items():
            t = f'transform="translate({c.num(px)},{c.num(py)})"'
            inner = f'<rect x="0" y="0" width="{fx}" height="{f}" fill="none"/>'  # keeps the bounds fx×f
            inner += f'<path d="{corner(part, f, r, fx=cx, out=inset)}" {paint}/>' if fill else ""
            inner += f'<path d="{corner(part, f, r, 0, sw, fx=cx, out=inset)}" {lit if "top" in part else line}/>' if stroke else ""
            out.append(f'<g id="{el}-{part}" {t}>{inner}</g>')
        # Edges: f thick, stretched by Kvantum along their length.
        edges = {
            "top": (2 * fx + 20, y, 10, f, 'x="0" width="10"', f'x="0" y="0" width="10" height="{w}"'),
            "bottom": (2 * fx + 20, y + f + 10, 10, f, 'x="0" width="10"', f'x="0" y="{o}" width="10" height="{w}"'),
            "left": (2 * fx + 40, y, fx, 10, f'x="{inset}" width="{cx}"', f'x="{inset}" y="0" width="{w}" height="10"'),
            "right": (3 * fx + 50, y, fx, 10, f'x="0" width="{cx}"', f'x="{c.num(cx - sw)}" y="0" width="{w}" height="10"'),
        }
        for part, (px, py, pw, ph, span, sp) in edges.items():
            t = f'transform="translate({c.num(px)},{c.num(py)})"'
            inner = f'<rect x="0" y="0" width="{pw}" height="{ph}" fill="none"/>' if inset else ""
            inner += f'<rect {span} y="0" height="{ph}" {paint}/>'
            inner += f'<rect {sp} {self._paint(top) if top and part == "top" else line}/>' if stroke else ""
            out.append(f'<g id="{el}-{part}" {t}>{inner}</g>')
        if interior:
            out.append(f'<rect id="{el}" x="{4 * fx + 60}" y="{c.num(y)}" width="10" height="10" {paint}/>')
        self.parts += out

    def shape(self, id_: str, w: float, h: float, body: str) -> None:
        """A free-standing element (indicator, arrow): body in its own w×h box."""
        y = self._row(h)
        self.parts.append(
            f'<g id="{id_}" transform="translate(0,{c.num(y)})"><rect x="0" y="0" width="{c.num(w)}" height="{c.num(h)}" fill="none"/>{body}</g>'
        )

    def text(self) -> str:
        w = 400
        return (
            f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{c.num(self.y + 4)}" viewBox="0 0 {w} {c.num(self.y + 4)}">\n'
            + (f"<defs>{''.join(self.defs)}</defs>\n" if self.defs else "")
            + "\n".join(self.parts)
            + "\n</svg>\n"
        )


# Kvantum's menus. Their margin is frame + menu_shadow_depth: the shadow
# outside, the padding inside. The corner pieces are that size too, so the
# corner has to fit in the frame. Up and down that is the rows' padding. To the
# sides `spread_menuitems` runs the rows to the panel's edge, whatever the
# frame, so the corner gets its whole width there and the row's own parts hold
# the pill's inset.
MENU_SHADOW = 22
MENU_RADIUS = 14
MENU_PAD = 10  # over the first and under the last row
MENU_SIDE = MENU_RADIUS
MENU_INSET = 6  # the pill's, from the panel's edge
MENU_ROW = 6  # a row's frame, above and below its text
MENU_PILL = 8  # the pill's corner


def _menu_shadow(s: Svg, el: str, r: dict) -> None:
    """Kvantum's `el-{top,…,bottomright}`: what it draws around a menu that has
    a shadow, in the whole margin, *instead of* the `menu-normal-*` frame. So
    these parts hold the menu's own edge too: the soft shadow outside it, its
    round corner, the hairline (bright along the top), darker rim and sheen.

    The `el-hint-*` parts tell Kvantum how much of the margin is shadow
    (hint / part), so KWin's blur stops at the menu's edge."""
    d, f, fx = MENU_SHADOW, MENU_PAD, MENU_SIDE
    m, mx = d + f, d + fx
    for part, (w, h) in {"left": (d, 10), "right": (d, 10), "top": (10, d), "bottom": (10, d)}.items():
        s.shape(f"{el}-hint-{part}", w, h, "")
    soft, contact = c.parse(r["menu_shadow"])[3], c.parse(r["menu_shadow_contact"])[3]

    def stops(start: float) -> str:
        """Fading like a blurred edge: the ambient one over the whole depth,
        the contact one over 3 px."""
        out = []
        for n in range(0, 13):
            t = n / 12
            a = 0.5 * soft * (1 - t) ** 2.4 + 0.6 * contact * max(0.0, 1 - t * d / 3.5) ** 2
            out.append(f'<stop offset="{c.num(round(start + (1 - start) * t, 4))}" stop-color="#000000" stop-opacity="{c.num(round(a, 4))}"/>')
        return "".join(out)

    def rect(x: float, y: float, w: float, h: float, paint: str) -> str:
        return f'<rect x="{c.num(x)}" y="{c.num(y)}" width="{c.num(w)}" height="{c.num(h)}" {paint}/>'

    def shade(id_: str, x1: float, y1: float, x2: float, y2: float) -> str:
        s.defs.append(f'<linearGradient id="{id_}" gradientUnits="userSpaceOnUse" x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}">{stops(0)}</linearGradient>')
        return f'fill="url(#{id_})"'

    sheen = s.gradient(f"{el}-sheen", d, m, r["menu_sheen"], c.with_alpha(r["menu_sheen"], 0))
    lit = s.gradient(f"{el}-edge", d, m, r["menu_border_top"], r["menu_border"])
    fill, line, line_top, rim, spec = (_p(r[k]) for k in ("menu_fill", "menu_border", "menu_border_top", "menu_rim", "menu_specular"))
    g = {k: shade(f"{el}-g-{k}", *v) for k, v in {"top": (0, d, 0, 0), "bottom": (0, f, 0, m), "left": (d, 0, 0, 0), "right": (fx, 0, mx, 0)}.items()}
    s.shape(f"{el}-top", 10, m, rect(0, 0, 10, d, g["top"]) + rect(0, d, 10, f, fill) + rect(0, d, 10, f, sheen) + rect(0, d, 10, 1, line_top) + rect(0, d + 1, 10, 1, spec))
    s.shape(f"{el}-bottom", 10, m, rect(0, f, 10, d, g["bottom"]) + rect(0, 0, 10, f, fill) + rect(0, f - 1, 10, 1, line) + rect(0, f - 2, 10, 1, rim))
    s.shape(f"{el}-left", mx, 10, rect(0, 0, d, 10, g["left"]) + rect(d, 0, fx, 10, fill) + rect(d, 0, 1, 10, line) + rect(d + 1, 0, 1, 10, rim))
    s.shape(f"{el}-right", mx, 10, rect(fx, 0, d, 10, g["right"]) + rect(0, 0, fx, 10, fill) + rect(fx - 1, 0, 1, 10, line) + rect(fx - 2, 0, 1, 10, rim))

    R = MENU_RADIUS
    for part in ("topleft", "topright", "bottomleft", "bottomright"):
        # Round the corner's own centre; past the part's end (f < R) it meets
        # the side parts' straight fade.
        top, right = "top" in part, "right" in part
        cx, cy = (0 if right else mx), (d + R if top else f - R)
        s.defs.append(f'<radialGradient id="{el}-g-{part}" gradientUnits="userSpaceOnUse" cx="{cx}" cy="{cy}" r="{R + d}" fx="{cx}" fy="{cy}">{stops(R / (R + d))}</radialGradient>')

        def edge(inset: float = 0, width: float | None = None) -> str:
            return corner(part, f, R, inset, width, d, fx)

        s.shape(
            f"{el}-{part}", mx, m,
            # The shadow everywhere but under the glass (a hole: even-odd).
            f'<path fill-rule="evenodd" d="M0,0 H{mx} V{m} H0 Z {edge()}" fill="url(#{el}-g-{part})"/>'
            f'<path d="{edge()}" {fill}/>'
            + (f'<path d="{edge()}" {sheen}/>' if top else "")
            + f'<path d="{edge(0, 1)}" {lit if top else line}/><path d="{edge(1, 1)}" {spec if top else rim}/>',
        )


def _p(col: str) -> str:
    r, g, b, a = c.parse(col)
    return f'fill="{c.hex6(col)}"' + (f' fill-opacity="{c.num(a)}"' if a < 1 else "")


def _s(col: str, w: float) -> str:
    r, g, b, a = c.parse(col)
    return f'fill="none" stroke="{c.hex6(col)}" stroke-width="{c.num(w)}" stroke-linecap="round" stroke-linejoin="round"' + (
        f' stroke-opacity="{c.num(a)}"' if a < 1 else ""
    )


def svg(i: dict) -> str:
    r = roles(i)
    f = _ctl(i)
    s = Svg()

    # The window: glass (sidebar, toolbar, status bar show it; views are opaque).
    s.rect("window-normal", 10, 10, r["glass"])
    s.rect("window-normal-inactive", 10, 10, r["glass_inactive"])

    # Push buttons, combo boxes: a soft raised capsule (`expand-*`), light
    # catching its top edge. The plain parts are for where Kvantum doesn't
    # expand a frame (color buttons, buttons in cells).
    def control(el: str, small: int, big: int, fill: str | None, stroke: str | None = None, sw: float = 1, top: str | None = None) -> None:
        s.framed(el, small, fill, stroke, sw, top=top)
        s.framed(f"expand-{el}", big, fill, stroke, sw, top=top)

    lit = r["edge_top"]
    control("button-normal", BUTTON, PILL, r["button"], r["edge"], top=lit)
    control("button-focused", BUTTON, PILL, r["button_hover"], r["edge"], top=lit)
    control("button-pressed", BUTTON, PILL, r["button_press"], r["edge"])
    control("button-toggled", BUTTON, PILL, r["button_press"], r["edge"])
    control("button-disabled", BUTTON, PILL, r["button_disabled"])
    # The default button (Open, Save), drawn over its state. Kvantum has no
    # text color for it: dark glass's white text reads on the solid accent;
    # light glass's dark text doesn't, so there it is a tint with a ring.
    # Kvantum also puts an indicator in its corner; without one here that is
    # the built-in theme's grey triangle.
    control("button-default", BUTTON, PILL, r["default"], r["default_edge"], top=r["default_top"])
    s.shape("button-default-indicator", 2, 2, "")

    # Toolbar / flat tool buttons: invisible until hovered, then a capsule.
    control("tbutton-normal", BUTTON, PILL, None)
    control("tbutton-focused", BUTTON, PILL, r["hover"])
    control("tbutton-pressed", BUTTON, PILL, r["press"])
    control("tbutton-toggled", BUTTON, PILL, r["press"])
    control("tbutton-disabled", BUTTON, PILL, None)

    # Text fields (location bar, search, rename): a recessed field.
    control("lineedit-normal", BUTTON, FIELD, r["field"], r["edge"])
    control("lineedit-focused", BUTTON, FIELD, r["field"], r["focus"], 2)
    control("lineedit-disabled", BUTTON, FIELD, r["button_disabled"])

    # Items in views (files, Places rows): rounded selection pills.
    s.framed("itemview-focused", f, r["hover"])
    s.framed("itemview-pressed", f, r["selection"])
    s.framed("itemview-toggled", f, r["selection"])
    s.framed("itemview-toggled-inactive", f, r["selection_inactive"])
    s.framed("itemview-pressed-inactive", f, r["selection_inactive"])

    # Menus: the shell's MenuPanel (look.menu): its glass with the hairline,
    # rounded like it, a soft shadow (which also makes Kvantum draw the menu
    # translucent, so the corners are round), the accent pill per row and a
    # 1 px separator line.
    s.framed("menu-normal", MENU_PAD, r["menu_fill"], r["menu_border"], r=MENU_RADIUS, fx=MENU_SIDE)
    for st in ("focused", "pressed", "toggled"):
        s.framed(f"menuitem-{st}", MENU_ROW, r["menu_hover"], r=MENU_PILL, inset=MENU_INSET, fx=MENU_INSET + MENU_PILL)
    # A separator row: Kvantum stretches `<MenuItem indicator>-separator` over
    # the whole row (menu_separator_height), so the line sits in the middle.
    sh = look.MENU["separator_height"]
    SEP_IN = 8  # percent of the row: the element stretches with it
    s.shape("arrow-separator", 100, sh, f'<rect x="{SEP_IN}" y="{(sh - 1) // 2}" width="{100 - 2 * SEP_IN}" height="1" {_p(r["menu_separator"])}/>')
    _menu_shadow(s, "menu-shadow", r)
    # Tooltips: an opaque raised surface.
    s.framed("menubaritem-focused", f, r["hover"])
    s.framed("menubaritem-pressed", f, r["press"])
    s.framed("menubaritem-toggled", f, r["press"])
    s.framed("tooltip-normal", f, r["raised"], r["hairline"])

    # Tabs: a segmented look, the current tab a raised pill.
    control("tab-normal", BUTTON, PILL, None)
    control("tab-focused", BUTTON, PILL, r["hover"])
    control("tab-toggled", BUTTON, PILL, r["button_hover"], r["edge"], top=lit)
    s.framed("tabframe-normal", f, None, r["hairline"])

    # Frames, group boxes, details-view header.
    # Lists and text views: the view's color round them, so their rows are
    # inset and no corner is square (the view itself fills the inside).
    s.framed("common-normal", PANE, r["view"], r["edge"], interior=False, r=PANE_RADIUS)
    s.framed("group-normal", PANE, r["group"], r["edge"], r=PANE_RADIUS)
    s.framed("header-normal", 2, None)
    s.framed("header-focused", 2, r["hover"])
    s.framed("header-pressed", 2, r["press"])
    s.framed("header-toggled", 2, None)
    # A short faint line between columns; the rest of the height is empty.
    s.shape("header-separator", 1, 20, f'<rect x="0" y="6" width="1" height="8" {_p(c.with_alpha(r["text"], 0.14))}/>')
    s.rect("splitter-normal", 1, 10, r["hairline"])
    s.rect("splitter-focused", 1, 10, c.with_alpha(r["accent"], 0.6))
    s.shape("splitter-grip-normal", 2, 2, "")
    s.shape("focus", 2, 2, "")
    # A dialog's resize corner: nothing, not the built-in grey triangle.
    s.shape("sizegrip-normal", 2, 2, "")

    # Scroll bars: thin pills, no groove, no arrows (transient in the kvconfig).
    sf = 4
    s.framed("scrollbarslider-normal", sf, r["scroll"])
    s.framed("scrollbarslider-focused", sf, r["scroll_hover"])
    s.framed("scrollbarslider-pressed", sf, r["scroll_hover"])
    s.framed("scrollbarslider-disabled", sf, None)
    s.shape("grip-normal", 2, 2, "")
    s.shape("grip-focused", 2, 2, "")
    s.shape("grip-pressed", 2, 2, "")
    # The groove element is shared with sliders (zoom slider): thin track,
    # accent up to the handle.
    s.framed("slider-normal", 2, r["groove"])
    s.framed("slider-focused", 2, r["groove"])
    s.framed("slider-disabled", 2, c.with_alpha(r["groove"], 0.5))
    s.framed("slider-toggled", 2, r["accent"])
    s.framed("slider-toggled-focused", 2, r["accent"])
    knob = "#ffffff"
    for st in ("normal", "focused", "pressed", "disabled"):
        fill = knob if st != "disabled" else r["disabled"]
        s.shape(f"slidercursor-{st}", 16, 16, f'<circle cx="8" cy="8" r="6.5" {_p(fill)}/><circle cx="8" cy="8" r="6.5" {_s(c.with_alpha("#000000", 0.2), 1)}/>')

    # Progress bars (also the Places panel's capacity bars).
    s.framed("progress-normal", 2, r["groove"])
    s.framed("progress-pattern-normal", 2, r["accent"])
    s.framed("progress-pattern-focused", 2, r["accent"])

    # Check boxes and radio buttons: macOS-like, the accent when on.
    box = 16
    check = f'<path d="M4.5,8.3 L7,10.8 L11.6,5.4" {_s(r["on_accent"], 1.8)}/>'
    dash = f'<path d="M4.5,8 H11.5" {_s(r["on_accent"], 1.8)}/>'
    off = f'<rect x="0.5" y="0.5" width="15" height="15" rx="4" {_p(r["field"])}/><rect x="0.5" y="0.5" width="15" height="15" rx="4" {_s(c.with_alpha(r["text"], 0.3), 1)}/>'
    on = f'<rect x="0" y="0" width="16" height="16" rx="4" {_p(r["accent"])}/>'
    for st in ("normal", "focused", "pressed", "disabled"):
        s.shape(f"checkbox-{st}", box, box, off)
        s.shape(f"checkbox-checked-{st}", box, box, on + check)
        s.shape(f"checkbox-tristate-{st}", box, box, on + dash)
        roff = f'<circle cx="8" cy="8" r="7.5" {_p(r["field"])}/><circle cx="8" cy="8" r="7.5" {_s(c.with_alpha(r["text"], 0.3), 1)}/>'
        ron = f'<circle cx="8" cy="8" r="8" {_p(r["accent"])}/><circle cx="8" cy="8" r="3" {_p(r["on_accent"])}/>'
        s.shape(f"radio-{st}", box, box, roff)
        s.shape(f"radio-checked-{st}", box, box, ron)

    # Arrows (combo boxes, spin boxes, tree expanders, menus): chevrons.
    chev = {
        "down": "M3,6 L8,11 L13,6",
        "up": "M3,10 L8,5 L13,10",
        "left": "M10,3 L5,8 L10,13",
        "right": "M6,3 L11,8 L6,13",
    }
    for d, path in chev.items():
        for st, col in (("normal", r["subtext"]), ("focused", r["text"]), ("pressed", r["text"]), ("toggled", r["text"]), ("disabled", r["disabled"])):
            s.shape(f"arrow-{d}-{st}", 16, 16, f'<path d="{path}" {_s(col, 1.6)}/>')
    for st, col in (("normal", r["subtext"]), ("focused", r["text"]), ("pressed", r["text"]), ("disabled", r["disabled"])):
        s.shape(f"arrow-plus-{st}", 16, 16, f'<path d="M3,8 H13 M8,3 V13" {_s(col, 1.6)}/>')
        s.shape(f"arrow-minus-{st}", 16, 16, f'<path d="M3,8 H13" {_s(col, 1.6)}/>')
    # Tree expander and menu submenu indicators reuse the arrows; the
    # tool button's menu arrow is a small down chevron.
    return s.text()


def render(i: dict, template_dir: Path) -> dict:
    v = variables(i)
    return {
        "kde.colors": template(template_dir, "kde.colors", v),
        "kvantum.kvconfig": template(template_dir, "kvantum.kvconfig", v),
        "kvantum.svg": svg(i),
        "dolphin.qss": template(template_dir, "dolphin.qss", v),
    }


UNIT = Unit(
    name="qt",
    reads=("colors", "material", "shape"),
    files=("kde.colors", "kvantum.kvconfig", "kvantum.svg", "dolphin.qss"),
    inputs=inputs,
    render=render,
    hook="qt",
    module=__file__,
    templates=("kde.colors", "kvantum.kvconfig", "dolphin.qss"),
)
