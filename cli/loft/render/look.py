"""Consumer-ready values from resolved facets, shared by the units.

These are the rules `pack.normalize_theme` applied to a v1 theme.json, split
by facet kind so each unit computes only what it reads. Each function takes
the (already resolved: polar values picked, @color refs replaced) data of the
kinds named in its signature, nothing else.
"""

from __future__ import annotations

from .. import color as c
from .. import palette as pal_
from ..pack import ROLES, derive_ansi


def dark(colors: dict) -> bool:
    return colors.get("polarity", "dark") != "light"


def palette(colors: dict) -> dict:
    """The ten roles as lowercase #rrggbb, extra entries (base16 slots …) kept."""
    p_in = colors["palette"]
    p = {role: c.hex6(p_in[role]) for role in ROLES}
    p.update({k: v for k, v in p_in.items() if k not in p})
    return p


def ansi(colors: dict) -> list[str]:
    if colors.get("ansi") is not None:
        return [c.hex6(x) for x in colors["ansi"]]
    return derive_ansi(palette(colors), dark(colors))


def gradient(colors: dict) -> list[str]:
    """The wallpaper fallback: the colors' own gradient, else one from bg toward the accents."""
    p = palette(colors)
    return [c.hex6(x) for x in colors.get("gradient") or []] or [
        p["bg"],
        c.mix(p["bg"], p["accent"], 0.35),
        c.mix(p["bg"], p["accent2"], 0.6),
    ]


def shadow(shape: dict) -> str:
    """The focused window's shadow color: shape.shadow.color, else black at
    the (polar) shadow opacity (#00000066 dark, #0000002e light)."""
    s = shape["shadow"]
    return (s["color"] if s.get("color") else c.with_alpha("#000000", s["opacity"])).lower()


def shadow_inactive(shape: dict) -> str:
    sh = shadow(shape)
    return c.with_alpha(sh, c.parse(sh)[3] * shape["shadow"]["inactive"])


# ── The Transparency and Blur dials ─────────────────────────────────────────
#
# appearance.json `transparency` (resolve.dials; Resolved.transparency, empty
# under Reduce Transparency). `level` is one master dial for every
# translucent thing Loft draws or configures:
#
#     0 Solid ─────────── 0.5 the theme's own values ─────────── 1 Clear
#
# Below 0.5 each value moves linearly from the theme's toward opaque; above
# it toward that consumer's clearest allowed value (CLEAR). The clear half is
# shaped per consumer, by what the alpha covers:
#
#   windows    niri's window opacity fades the WHOLE window, text included,
#              so it gets a floor (0.55 focused, 0.4 the rest) and an
#              ease-in curve (u^1.6): most of the slider's clear half only
#              thins the window a little, and the last stretch is where the
#              text actually starts to fade. The window you type in keeps
#              more body than the others. (Clearer still is an Advanced
#              override away: those sliders go down to 0.3.) Apps that draw
#              their own translucent background, like terminals with Window
#              Rules → "App's own", keep opacity 1 and fully opaque text.
#   terminals  background-opacity only touches the background: the text is
#              drawn opaque on top, so it can go much clearer (0.3), linearly.
#   gtk        native windows' and menus' glass: text sits on it, so the
#              dial covers the legible range only (glass_alpha, floor_alpha).
#   shell      the shell's own glass (Theme.qml) applies the same level to
#              glass.opacity itself, with its own legibility floor
#              (Theme.legibleAlpha + text shadows), so it may reach clear.
#
# `blur` (0 Clear … 1 Frosted) replaces the theme's blur radius: 0 turns
# niri's blur off everywhere (windows stay translucent, just unblurred).
# `glass` is the Liquid Glass slider itself (0 clear … 1 dense), for the
# shell's surfaces and native windows and menus alike.
# `terminals` / `gtk` are absolute overrides (Settings → Appearance →
# Advanced); the window overrides are loft-niri's own (`window-glass`).

LEVEL_THEME = 0.5
CLEAR = {"focused": 0.55, "unfocused": 0.4, "terminals": 0.3}
CURVE = {"focused": 1.6, "unfocused": 1.6, "terminals": 1.0}


def dial(theme_value: float, level: float | None, clear: float, curve: float = 1.0) -> float:
    """theme_value moved by the master level (see above); level None = as is."""
    v = float(theme_value)
    if level is None:
        return v
    level = min(1.0, max(0.0, float(level)))
    if level <= LEVEL_THEME:
        u = (LEVEL_THEME - level) / LEVEL_THEME
        out = v + (1.0 - v) * u
    else:
        u = ((level - LEVEL_THEME) / (1 - LEVEL_THEME)) ** curve
        lo = min(clear, v)  # a theme already clearer than the floor keeps its value
        out = v + (lo - v) * u
    return round(out, 3)


# ── The neutral material (docs/DESIGN-GOLDEN-GATE.md, "Neutral material") ───
#
# Glass, windows, menus and controls are neutral whatever the palette: near
# white in a light theme, graphite in a dark one. The palette's accent shows in
# selections, focus and the default button only (terminals, wallpapers and
# editors keep the whole palette). These are the only greys; every toolkit and
# the shell's Theme.menu* read them from surfaces().

NEUTRAL = {
    True: {  # dark
        "tint": "#101010",  # glass: menus, panels, window chrome
        "window": "#1f1f1f",  # the same, opaque
        "view": "#191919",  # file lists, text views
        "raised": "#2b2b2b",  # cards, dialogs, opaque popovers
        "control": "#3d3d3d",
        "field": "#141414",
        "text": "#ffffff",
        "secondary": "#e8e8e8",  # on glass; the brighter, the clearer the glass
        "quiet": "#a3a3a3",  # secondary on an opaque view (column headers)
        "disabled": "#8a8a8a",
    },
    False: {
        "tint": "#ffffff",
        "window": "#f3f3f3",
        "view": "#ffffff",
        "raised": "#fbfbfb",
        "control": "#ffffff",
        "field": "#ffffff",
        "text": "#1a1a1a",
        "secondary": "#333333",
        "quiet": "#6b6b6b",
        "disabled": "#8f8f8f",
    },
}
READABLE = 4.5  # WCAG AA; text on glass, over any wallpaper
UNBLURRED = 0.94  # menus and windows when nothing is blurred behind them


def floor_alpha(tint: str, *texts: str) -> float:
    """The clearest `tint` may get with every text at READABLE over it, for
    any backdrop: black and white are the extremes, and blur only averages."""
    for n in range(0, 101):
        a = n / 100
        if all(c.contrast(t, c.mix(b, tint, a)) >= READABLE for t in texts for b in ("#000000", "#ffffff")):
            return a
    return 1.0


def selection(accent: str) -> tuple[str, str]:
    """(fill, text) of a selected row. White text, as on macOS, on the accent
    darkened just enough for it; a bright accent (yellow, mint) keeps its color
    and takes near-black text instead of turning to mud."""
    if c.contrast(accent, "#ffffff") < 2.4:
        return accent, "#1f1f1f"
    fill = accent
    while c.contrast(fill, "#ffffff") < READABLE:
        fill = c.lighten(fill, -0.01)  # keeps hue and saturation
    return fill, "#ffffff"


def dial_glass(opacity: float, level: float | None) -> float:
    """glass.opacity moved by the Transparency dial (Theme.qml dialGlass)."""
    lv = LEVEL_THEME if level is None else min(1.0, max(0.0, float(level)))
    return opacity + (1 - opacity) * (0.5 - lv) / 0.5 if lv <= 0.5 else opacity * (1 - (lv - 0.5) / 0.5)


def slider(material: dict, tr: dict | None = None) -> float:
    """Where the Liquid Glass slider stands, 0 clear … 1 dense (Theme.glass):
    the user's own value (`glass`), else the theme's moved by the dial."""
    tr = tr or {}
    return float(tr["glass"]) if "glass" in tr else dial_glass(float(material["glass"]["opacity"]), _level(tr))


# How the slider rises from `floor` to dense (rendered as `curve`). Dark glass
# stays clear for most of it; light glass gains body early, or it goes grey
# over dark windows.
CURVE_GLASS = {True: 2.5, False: 0.8}


def glass_alpha(slider_: float, floor: float, dark_: bool) -> float:
    """The fill of menus and windows. The slider covers the legible range:
    0 = `floor`, 1 = 0.97 (Theme.menuFill)."""
    return floor + (0.97 - floor) * slider_ ** CURVE_GLASS[dark_]


def surfaces(colors: dict, material: dict, tr: dict | None = None, a11y: dict | None = None) -> dict:
    """Every color of the neutral material, as #rrggbb or #rrggbbaa."""
    d = dark(colors)
    n = dict(NEUTRAL[d])
    more, g = bool((a11y or {}).get("increaseContrast")), material["glass"]
    if more:
        n.update({"text": "#ffffff", "secondary": "#e6e6e6", "quiet": "#d0d0d0", "disabled": "#9a9a9a"} if d else {"text": "#000000", "secondary": "#333333", "quiet": "#444444", "disabled": "#7a7a7a"})
    blurred, at = blur(material, tr)["on"], slider(material, tr)
    solid = bool((a11y or {}).get("reduceTransparency")) or at >= 1
    ink = "#ffffff" if d else "#000000"
    floor = floor_alpha(n["tint"], n["text"], n["secondary"])
    alpha = max(glass_alpha(at, floor, d), 0.0 if blurred else UNBLURRED, 0.94 if more else 0.0)
    accent = palette(colors)["accent"]
    fill, on = selection(accent)
    edge, spec = float(g.get("edgeDarken", 0.35 if d else 0.18)), float(g.get("specular", 0.5 if d else 0.75))
    return {
        **n,
        "accent": accent,
        "floor": floor,
        "curve": CURVE_GLASS[d],
        "menuAlpha": 1.0 if solid else round(alpha, 3),
        "separator": c.with_alpha(ink, 0.4 if more else 0.13 if d else 0.11),
        # One hairline, light on dark glass and dark on light glass.
        "hairline": c.with_alpha(ink, 0.6 if more else 0.15 if d else 0.13),
        # The same line along the top, where glass catches the light: bright on
        # dark glass; light glass has its highlight just inside (`specular`).
        "edgeTop": c.with_alpha(ink, 0.6 if more else 0.15 if solid and d else min(1.0, spec * 0.84) if d else 0.13),
        # Depth, glass only: a darker rim inside the hairline, a bright line
        # and a soft sheen at the top.
        "rim": c.with_alpha("#000000", 0 if solid else edge * (0.5 if d else 0.17)),
        "specular": c.with_alpha("#ffffff", 0 if solid else min(1.0, spec * (0.1 if d else 1.2))),
        "sheen": c.with_alpha("#ffffff", 0 if solid else spec * (0.09 if d else 0.4)),
        # A sidebar: its own pane floating in the window, a veil over the glass.
        # Dark: mid grey, lighter than dark glass but never brighter than glass
        # over a white wallpaper, where text has no contrast to spare.
        "pane": c.with_alpha("#4a4a4a", 0.26) if d else c.with_alpha("#ffffff", 0.42),
        # Soft ambient first, then the contact shadow.
        "shadows": [
            {"color": c.with_alpha("#000000", 0.42 if d else 0.2), "blur": 36, "y": 12},
            {"color": c.with_alpha("#000000", 0.2 if d else 0.08), "blur": 4, "y": 1},
        ],
        "selection": fill,
        "onSelection": on,
    }


def _level(tr: dict | None) -> float | None:
    return (tr or {}).get("level")


def terminal_opacity(material: dict, tr: dict | None = None) -> float:
    """Terminals need more body than shell glass: 0.85 with blur, else opaque;
    then the dials (an absolute `terminals` override wins over the level)."""
    t = material["terminals"].get("opacity")
    base = float(t) if t is not None else (0.85 if material["blur"]["enabled"] else 1.0)
    tr = tr or {}
    if "terminals" in tr:
        return round(float(tr["terminals"]), 3)
    return dial(base, _level(tr), CLEAR["terminals"], CURVE["terminals"])


def windows(material: dict, tr: dict | None = None) -> dict:
    """theme.json `windows`: app windows' translucency, read by loft-niri
    (crates/loft-niri/src/window_rules.rs), which writes the niri rules. No
    translucent windows without blur (glassless themes, Reduce Transparency).
    The master level scales the opacities; loft-niri's own `window-glass`
    values (Advanced, Window Rules) still win over these."""
    w, on = material["windows"], bool(material["blur"]["enabled"])
    lv = _level(tr)
    return {
        "translucent": bool(w["translucent"]) and on,
        "opacity": {k: dial(w["opacity"][k], lv, CLEAR[k], CURVE[k]) for k in ("focused", "unfocused")},
        "blur": bool(w["blur"]) and on,
    }


# Theme blur strength ↔ niri's passes/offset. niri samples `passes` times,
# each `offset` further out (it clamps passes to 1..31, offset to 0..100); the
# product default (passes 3, offset 4) sits at 0.5, the dial's top (passes 4,
# offset 7) is a heavy frost, its bottom (1, ~1) barely softens.
def blur_strength(passes: int, offset: float) -> float:
    """Where a theme's passes/offset sit on the 0..1 Blur dial."""
    return round(min(1.0, max(0.05, (float(offset) - 1) / 6)), 3)


def blur(material: dict, tr: dict | None = None) -> dict:
    """niri's global blur: {on, strength, passes, offset, noise, saturation}.
    `on` false = niri's `off` (also for blur windows ask for); strength 0 is
    the Blur dial's Clear. Noise and saturation fade toward neutral as the
    dial goes below the theme's own strength (a light blur with a heavy
    grain looks dirty)."""
    b = material["blur"]
    passes, offset = int(b.get("passes", 3)), float(b.get("offset", 4))
    noise, sat = float(b["noise"]), float(b["saturation"])
    s0 = blur_strength(passes, offset)
    out = {"on": bool(b["enabled"]), "strength": s0, "passes": passes, "offset": offset, "noise": noise, "saturation": sat, "xray": bool(b["xray"])}
    s = (tr or {}).get("blur")
    if not out["on"]:
        return dict(out, strength=0.0)
    if s is None:
        return out
    s = min(1.0, max(0.0, float(s)))
    if s <= 0:
        return dict(out, on=False, strength=0.0)
    k = min(1.0, s / s0)
    return {
        **out,
        "on": True,
        "strength": round(s, 3),
        "passes": 1 + int(3 * s + 0.5),
        "offset": round(1 + 6 * s, 2),
        "noise": round(noise * k, 4),
        "saturation": round(1 + (sat - 1) * k, 3),
    }


def gtk_glass_alpha(material: dict, dark_: bool, tr: dict | None = None) -> float:
    """The alpha of a native window's glass (Kvantum's window, GTK's glass
    sidebars): the menus' (glass_alpha), or the absolute `gtk` override. Never
    clearer than its text can stand, whatever is behind."""
    n, tr = NEUTRAL[dark_], tr or {}
    floor = floor_alpha(n["tint"], n["text"], n["secondary"])
    a = float(tr["gtk"]) if "gtk" in tr else glass_alpha(slider(material, tr), floor, dark_)
    return round(max(floor, a), 3)


def window_alpha(material: dict, dark_: bool, tr: dict | None = None, a11y: dict | None = None) -> float:
    """A native window's glass (Kvantum's window, GTK's glass sidebars): the
    sidebar alpha, opaque without blur, under Reduce transparency and with
    Increase contrast."""
    a11y = a11y or {}
    if not blur(material, tr)["on"] or a11y.get("reduceTransparency") or a11y.get("increaseContrast"):
        return 1.0
    return gtk_glass_alpha(material, dark_, tr)


def window_fill(sf: dict, alpha: float) -> tuple[str, str]:
    """(focused, in the background): a native window's fill, for Kvantum and
    for the title bar over it. A window behind is a little denser."""
    if alpha >= 1:
        return sf["window"], sf["window"]
    return c.with_alpha(sf["tint"], alpha), c.with_alpha(sf["tint"], min(1.0, alpha + 0.04))


def transparency(material: dict, tr: dict | None, a11y: dict | None, dark_: bool) -> dict:
    """theme.json `transparency`: the dials and what they produced, for the
    shell (Theme.qml applies `level` to its own glass) and Settings."""
    tr = tr or {}
    bl = blur(material, tr)
    return {
        "level": tr.get("level"),
        "glass": tr.get("glass"),
        "blur": tr.get("blur"),
        "terminals": tr.get("terminals"),
        "gtk": tr.get("gtk"),
        "reduced": bool((a11y or {}).get("reduceTransparency")),
        "effective": {
            "level": tr.get("level", LEVEL_THEME),
            "glass": round(slider(material, tr), 3),
            "blur": bl["strength"],
            "blurOn": bl["on"],
            "terminals": terminal_opacity(material, tr),
            "gtk": gtk_glass_alpha(material, dark_, tr),
        },
        "theme": {
            "glass": round(slider(material), 3),
            "blur": blur_strength(material["blur"].get("passes", 3), material["blur"].get("offset", 4)) if material["blur"]["enabled"] else 0.0,
            "terminals": terminal_opacity(material),
            "gtk": gtk_glass_alpha(material, dark_),
            "windows": windows(material)["opacity"],
        },
    }


def glass(colors: dict, material: dict, shape: dict, tr: dict | None = None, a11y: dict | None = None) -> dict:
    """The v1 `glass` block of theme.json (key order kept), then the neutral
    material (surfaces), which the shell's Theme.menu* reads. `tint` is the
    neutral one: the facet's own `glass.tint` no longer colors any surface."""
    sf = surfaces(colors, material, tr, a11y)
    m, g = material, material["glass"]
    return {
        "blur": bool(m["blur"]["enabled"]),
        "xray": bool(m["blur"]["xray"]),
        "tint": sf["tint"],
        "opacity": float(g["opacity"]),
        "border": c.hex6(g["border"]),
        "borderOpacity": float(g["borderOpacity"]),
        "radius": shape["radius"]["surface"],
        "noise": float(m["blur"]["noise"]),
        "saturation": float(m["blur"]["saturation"]),
        "terminalOpacity": terminal_opacity(m, tr),
        "shadow": shadow(shape),
        "edgeDarken": float(g["edgeDarken"]),
        "specular": float(g["specular"]),
        "neutral": sf,
    }


def fonts(typography: dict) -> dict:
    """v1 `fonts`: null families are the shell's / the terminal's own."""
    t = typography
    return {"ui": t["ui"]["family"] or "sans-serif", "mono": t["mono"]["family"] or "monospace", "size": t["mono"]["size"]}


# ── Menus ───────────────────────────────────────────────────────────────────
#
# One set of measures for the shell's menus (theme.json shape.menu →
# Theme.menu*), GTK 3 menus and GTK 4 popover menus (gtk.css), Chromium /
# Electron context menus (which take their colors from GTK's `menu` CSS nodes)
# and Qt menus (Kvantum, which can't do `pad` under `radius`: qt.py).
MENU = {
    "radius": 14,
    "pad": 6,  # the rows' inset from the edge
    "row_radius": 8,  # concentric: radius - pad
    "row_height": 28,
    "row_inset": 11,  # text from the row's edge
    "separator_inset": 11,
    "separator_height": 11,  # the separator row, a 1 px line in its middle
}


# A sidebar pane: inset in the window, concentric with its corners.
SIDEBAR = {"margin": 8, "radius": 16}


def menu(sf: dict) -> dict[str, str]:
    """A menu's colors from the neutral material (surfaces). `fill` is for a
    toolkit whose menus the compositor blurs (Kvantum under KWin); `solid` is
    the opaque raised surface, for toolkits that can't ask for blur (GTK,
    Chromium, which also reads a separator's color without its alpha)."""
    solid = sf["raised"]
    return {
        "alpha": c.num(sf["menuAlpha"]),
        "fill": c.with_alpha(sf["tint"], sf["menuAlpha"]) if sf["menuAlpha"] < 1 else solid,
        "solid": solid,
        "border": sf["hairline"],
        "border_top": sf["edgeTop"],
        "rim": sf["rim"],
        "specular": sf["specular"],
        "sheen": sf["sheen"],
        "text": sf["text"],
        "subtext": sf["secondary"],
        "disabled": sf["disabled"],
        "hover": sf["selection"],
        "hover_fg": sf["onSelection"],
        "field": c.with_alpha("#000000", 0.24) if sf["text"] == "#ffffff" else c.with_alpha("#ffffff", 0.9),  # a text field on it
        "separator": sf["separator"],
        "separator_solid": c.mix(solid, c.hex6(sf["separator"]), c.parse(sf["separator"])[3]),
        "shadow": sf["shadows"][0]["color"],
        "shadow_contact": sf["shadows"][1]["color"],
    }


def veil(dark_: bool, strength: float) -> str:
    """A control's fill on glass: `strength` of black on light glass. On dark
    glass a mid grey, twice as dense: over dark backdrops it lightens as much
    as white at `strength`, but it can't push glass that is already bright (a
    white wallpaper, slider at clear) past what white text can stand on."""
    return c.with_alpha("#8a8a8a", 2 * strength) if dark_ else c.with_alpha("#000000", strength)


def css(col: str) -> str:
    """GTK CSS takes rgba(), not #rrggbbaa."""
    a = c.parse(col)[3]
    return c.rgba(col, round(a, 3)) if a < 1 else c.hex6(col)


def palette_vars(name: str, colors: dict) -> dict[str, str]:
    """Template variables every palette consumer shares."""
    p = palette(colors)
    d = dark(colors)
    v: dict[str, str] = {
        "name": name,
        "polarity": colors.get("polarity", "dark"),
        "color_scheme": "prefer-dark" if d else "prefer-light",
    }
    v.update({role: p[role] for role in ROLES})
    v.update({f"color{i}": col for i, col in enumerate(ansi(colors))})
    # Foregrounds that stay readable on the colored roles.
    for role in ("accent", "accent2", "urgent", "ok", "warn"):
        v[f"on_{role}"] = c.readable_on(p[role], p["bg"], p["text"])
    v.update(
        {
            "cursor": p["text"],
            "cursor_text": p["bg"],
            "selection_bg": p["overlay"],
            "selection_fg": p["text"],
            # Raised surfaces step from bg toward the text side.
            "bg_alt": c.mix(p["bg"], p["surface"], 0.5),
            "surface_alt": c.mix(p["surface"], p["overlay"], 0.5),
            "dim": c.mix(p["subtext"], p["bg"], 0.35),
        }
    )
    return v


def terminal_font(typography: dict) -> tuple[str, str] | None:
    """(family, size) when the theme takes over the terminal font (applyTo.terminals)."""
    if not typography["applyTo"]["terminals"]:
        return None
    f = fonts(typography)
    return f["mono"], c.num(f["size"])


ensure_contrast = pal_.ensure_contrast
