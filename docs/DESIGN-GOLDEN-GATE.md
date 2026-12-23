# Design target: macOS 27 "Golden Gate" Liquid Glass

Loft's UI follows macOS Golden Gate (WWDC June 2026), not Tahoe. Themes still
choose the palette; this is the *shape and material* every theme renders with.
Sources: Apple's Golden Gate announcement coverage (MacRumors, 9to5Mac, June 9
2026) and menu-bar write-ups (publicspace.net). Where Apple gave no numbers, the
values below are ours — tokens, so themes can tune them.

## What changed from Tahoe, and what Loft does

| Golden Gate | Loft |
|---|---|
| **Liquid Glass slider** (Settings › Appearance) — one continuous control from *ultraclear* to *fully tinted*, replacing Clear/Tinted | `Settings.appearance.glass` 0..1 (0 = ultraclear, 1 = fully tinted). Drives fill opacity, tint strength and text-shadow strength of every GlassSurface together. Themes set the default (`glass.opacity` becomes the slider's default). |
| **More uniform refraction, improved contrast**; depth from a **darkened edge and brighter specular highlights** | GlassSurface: a 1 px darker inner rim (edge darken token) + a brighter, wider top specular; contrast-aware text color on glass. No per-surface ad-hoc opacities — everything reads from the glass tokens. |
| **Menu bar has no background** — titles sit on the wallpaper, white/black chosen from the wallpaper's brightness; *Show menu bar background* switch adds a translucent backdrop | Bar default: transparent, text/icons switch light/dark from the wallpaper luminance under the bar (sampled per output, re-sampled on wallpaper change), soft text shadow for legibility. Setting `bar.background` (off by default) restores the glass strip. |
| **Reduce transparency** → flat fills (light grey / near-black) for menu bar, menus, sidebars, Control Center, widgets | `Settings.appearance.reduceTransparency`: GlassSurface renders a flat opaque fill, blur off, everywhere. |
| Menu bar drawn as **one surface**; built-in **overflow arrow** when items don't fit; **⌘-drag** reorders/removes status items | One bar surface per output (already). Overflow » at the right edge when the status row runs out of room. Super-drag (Cmd) on a status item reorders it or drags it off the bar. |
| **Menus use icons selectively** — only on common actions, not every item | Menus (app menu, global menu, extras): icons only on a short list of common actions (New, Open, Save, Share, Copy/Paste, Settings, Quit-like); everything else text-only. |
| **One corner radius for all windows**, less rounded than Tahoe | One `window.radius` token applied to every window via niri (`geometry-corner-radius` + `clip-to-geometry`) and to Loft's own windows. |
| **Active window more distinct** (window shadows, opacity) | niri shadows: stronger/larger on the focused window, faint on inactive ones; Loft windows dim their glass slightly when inactive. |
| **Sidebars edge-to-edge**, no floating/inset, no sidebar shadow; **sidebar icons in color again** | Settings app (and Loft windows with sidebars): flush full-height sidebar, colored rounded-square icon badges (System Settings style). |
| **Uniform toolbars** | One toolbar component (title, controls, search) for Loft windows. |
| **Traffic lights redesigned — Aqua-like Liquid Glass** | Loft's own windows draw glassy red/yellow/green buttons (close / hide / full screen) with a specular dot; the GTK template styles headerbar buttons to match where apps allow. |
| **Control Center**: consistent closing animation; Settings › Control Center switch per item (Wi-Fi, Bluetooth, Battery, Sound, Focus) for showing it in the menu bar | Open and close share one animation curve; every control has "Show in menu bar". |
| Notification Center / Control Center follow the glass slider | Yes — no separate opacity settings. |

## Tokens (theme.json `glass`, `shape`)
- `glass.opacity` → default of the Liquid Glass slider
- `glass.edgeDarken`, `glass.specular` (0..1)
- `shape.windowRadius` (default 12), `shape.panelRadius` (default 18), `shape.controlRadius`
- `bar.adaptiveText` (true), `bar.background` (false)

## Neutral material (the token contract)

Glass, windows, menus and controls are **neutral whatever the palette**: near white
in a light theme, graphite in a dark one, no palette cast. The theme's **accent**
shows in three places only: selection, focus, the default button. The rest of the
palette stays in terminals, wallpapers and editors. `cli/loft/render/look.py`
(`NEUTRAL`, `surfaces()`, `MENU`) is the only source; it renders into theme.json as
`glass.neutral` and `shape.menu`, into Kvantum and into gtk.css. A material facet's
`glass.tint` is still valid but colors no surface any more.

| Shell (`Theme.`) | theme.json | What |
|---|---|---|
| `menuFill` | `glass.neutral.tint`, `floor`, `menuAlpha` | the fill. Alpha: the Liquid Glass slider covers the legible range, 0 = `floor`, 1 = 0.97, raised to `curve` (dark 2.5: clear for most of it; light 0.8: gains body early, or it goes grey over dark windows); opaque `raised` under Reduce transparency; ≥ 0.94 without blur or with Increase contrast |
| `menuBlur` | `glass.blur` | ask the compositor for blur |
| `menuHairline` | `hairline` | the one outline, 1 px: light on dark glass, dark on light glass |
| `menuEdgeTop` | `edgeTop` | the same line along the top, where the light falls: bright on dark glass |
| `menuRim` | `rim` | 1 px just inside it, a little darker |
| `menuSpecular`, `menuSheen` | `specular`, `sheen` | a 1 px highlight along the top, and a soft gradient down from it |
| (native only) | `pane` | a sidebar: a veil over the window's glass |
| `menuShadows` | `shadows` | `[{color, blur, y}]`: soft ambient, then contact |
| `menuText`, `menuSecondary`, `menuDisabled` | `text`, `secondary`, `disabled` | rows; shortcuts, headers and chevrons; unavailable rows |
| `menuSeparator` | `separator` | 1 px, centred in a `menuSeparatorHeight` row |
| `menuSelection`, `menuOnSelection` | `selection`, `onSelection` | the lit row: the accent, darkened just enough for white text; a bright accent keeps its color with near-black text |
| `menuRadius`, `menuPadding`, `menuRowRadius` | `shape.menu.radius`, `pad`, `row_radius` | concentric: row radius = radius − padding |
| `menuRowHeight`, `menuRowInset`, `menuSeparatorInset` | `row_height`, `row_inset`, `separator_inset` | rhythm |

**Legibility.** `floor` is the clearest the tint may be with both text and secondary
text at 4.5:1 over pure black *and* pure white. Blur only averages the backdrop, so
that covers every wallpaper, with blur or without. No dial goes below it, and the
veils controls add on top stay thin enough for their text too (`tests/test_glass.py`
tries every dial position over both).

**One slider.** Settings → Appearance → Liquid Glass drives native apps too: the shell
passes it on as the `glass` dial (`loft appearance glass`, `Transparency.qml`), and
Kvantum, GTK and the KWin title bar are rendered with the same `glass_alpha()`.

**No blur, no glass.** A surface nothing blurs behind is opaque, in the same neutral
color: the KWin title bar of a window with opaque content (Electron, QML apps;
docs/KWIN.md §4.4) and Files' window under KWin.

**Native windows.** The title bar is the window's own glass, traffic lights at the left.
Buttons are capsules, fields 10 px round, lists rounded panes with inset, rounded
selected rows, column headers quiet. Sidebars float in the window as their own pane
(`look.SIDEBAR`: 8 px in, 16 px round); in the shell they stay edge to edge.

**What native toolkits can't do.** Refraction is the shell's only. Qt's menu shadow has
no downward offset, and in a light theme the default Qt button is a tint with an accent
ring: Kvantum has one text color for default and plain buttons, and white on both can't
be read. GTK 3, Chromium and Electron can't ask for blur, and KWin has no rule that adds
it to a popup, so their menus are opaque. GTK 3 lists can't be inset.

**Built in.** `liquid-glass` (dark) and `liquid-glass@light` pair this material with
neutral palettes and one blue accent. Every other theme gets the same material.

## How it is built (foundation)

- **Material** — `src/components/GlassSurface.qml`, all values from `Theme`:
  fill `Theme.fillFor(strength)` (tint × the slider; strength > 1 for windows
  and panels, < 1 for cards inside them), hairline, darkened inner rim
  (`Theme.edgeColor`), top sheen + specular line (`Theme.sheenColor`,
  `specularColor`), `active: false` dims an inactive window's glass,
  `clear: true` is the light frost of the dock and the menu bar background
  (`Theme.clearFillFor`). A nested surface leaves the text shadow to the
  outermost one.
- **Menus** — one surface and one row for all of them. `GlassSurface { menu: true }`
  is the neutral material (`Theme.menu*`: no palette color, text legible without a
  shadow); a surface nested in it is a card, a slight lift with no outline.
  `components/MenuRow.qml` draws every row: checkmark, the few common icons
  (`menuitems.js`), label, shortcut, chevron; `MenuHighlight` is the only place
  the accent shows, and a parent row whose submenu has the selection keeps a grey
  one. `menubar/MenuPanel.qml` is the panel of the bar's, desktop's, dock's,
  window's and tray's (`bar/TrayMenu.qml`) menus; `settings/SettingsSelect.qml` the
  pop-up button. Menus appear at once and
  fade out over `Motion.menuFade` (0 with Reduce Motion).
- **Neutral glass everywhere** — the same `menu: true` is the glass of Control
  Center, the clipboard and quick panels, the OSD, dock name tags, the island's
  glass fill, Scratchpad and, through `WindowChrome`, Settings, System Monitor and
  Utilities. Settings' shared pieces (`SettingsCard`, rows, sidebar, controls) take
  the menu text and selection colors. A window inside KWin's own frame is a plain
  fill, square, with no edge of its own. Spotlight (walker) has the same material in
  `launcher/walker/themes/loft/style.css`.
- **How the neutral glass is drawn** — `GlassMaterial`, one quad and one pass
  (`shaders/glass.frag`), no offscreen texture; the shadow is hollow under the glass
  so it never darkens the blur. A Wayland client can't read what is behind it, so
  nothing refracts for real: in a 12 px band at the edge, outside any text, the fill thins out
  and the blurred backdrop comes through brighter, lit from the upper left. That
  lens goes with Reduce transparency, Increase contrast or blur off.
- **Clearer where it can be** — `Theme.menuFill` keeps text at 4.5:1 over pure white
  or black. Where only wallpaper is behind a surface, `GlassBackdrop` knows how bright
  or dark that gets (`WallpaperTone`'s grid, blurred as KWin blurs it), and the fill
  thins, down to 42 %, until the glass is as bright or dark as it would be over the
  worst one. Text reads as well; a lot more shows through. A window behind it, a video
  wallpaper or no blur is unknown and keeps `menuFill`; one beside it counts for what
  blur pulls in.
- **What the text can spare** — `components/glass.js`: dark glass is lifted toward
  graphite by what is left of 4.5:1 at the current slider, and `cards: true` makes a
  panel just dense enough for secondary text on its cards. Put no brighter veil than
  `cardVeil` (8 %) under secondary text; controls' own fills are
  `GlassBackdrop.veil()`, a mid grey that hardly brightens bright glass.
- **Shaders** — compiled files are committed (the shell runs from a checkout too);
  `nix flake check` (`shaders`) fails when one isn't what its source compiles to.
- **Liquid Glass slider** — `Theme.glass` (0..1) = `Settings.appearance.glass`
  (−1 → the theme's `glass.opacity`); `Theme.glassPreview` shows a value live
  while the slider drags and is saved on release. It sets the fill opacity
  (1:1, so a theme's default looks as before), the tint strength (fades toward
  neutral below the default) and the text shadow (none at/above the default).
  Text on panels and windows is the neutral material's (`Theme.text`, `Theme.subtext`; only the menu bar
  adapts, per screen); instead, below the default an outer surface
  (strength ≥ 1) never gets clearer than its text needs for 3:1 over
  the worst wallpaper among the screens (`Theme.legibleAlpha`: the darkest
  for dark text, the lightest for light text), and the text shadow does the
  rest. A surface can still opt in to adaptive text with `Theme.onGlassFor`.
- **Reduce transparency** — `Theme.reduceTransparency`: `Theme.blur` is off
  everywhere, `fillFor` returns opaque theme colors (`flatFill`), the bar gets
  its (flat) background.
- **Menu bar** — `src/bar/Bar.qml`: transparent; `services/WallpaperTone.qml`
  samples the image each screen shows (cropped like the wallpaper layer, the
  strip under the bar and the whole screen, ffmpeg → 16 columns each), cached
  per image and screen size; the gradient fallback is read from the theme.
  Per-output colors: `Theme.barTextFor(screen)`, `barSubtextFor`,
  `barOnTextFor` (text on a pill of barText), `barShadowFor`,
  `barDarkTextFor`; `Theme.barText` / `barShadow` are first-screen shorthands.
  The bar's whole content gets one soft MultiEffect shadow.
- **Windows** — niri (`niri/base.kdl` + the theme fragment): one
  `geometry-corner-radius` (`shape.windowRadius`) with `clip-to-geometry`;
  shadow `color` / `inactive-color` from `glass.shadow`, and a larger
  shadow on `is-focused=true`.
- **Shell windows** — `components/WindowChrome.qml` (edge-to-edge sidebar,
  search, toolbar, traffic lights, active/inactive), `SidebarItem.qml`,
  `IconBadge.qml` (`Theme.badgeColor(name)`: Apple system colors),
  `TrafficLights.qml`. Settings and System Monitor use the chrome; the
  Scratchpad keeps its tab bar and gets the lights, radius and dimming.
- **GTK / libadwaita** — `templates/render/gtk.css`: neutral surfaces, the accent, the
  window radius, traffic-light window buttons (glyphs on hover, grey in
  backdrop or when the compositor can't act on them).
  `programs.loft.gtk` (default on) imports it from `~/.config/gtk-{3,4}.0/gtk.css`
  and puts the window buttons on the left (settings.ini + GNOME's `button-layout`
  key, which libadwaita reads through the portal).
- **Sidebars (every libadwaita app)** — any `.sidebar-pane` floats in the window,
  inset and rounded (`look.SIDEBAR`), with a faint outline lit from above, rows in the text color with accent icons and a
  soft selection pill (Settings-like apps, Characters, …). GTK's own file
  chooser gets the same rows.
- **Glass sidebars (Nautilus and its file chooser)** — the same `gtk.css` makes
  Files' window (`.nautilus-window`) and the portal file chooser GTK apps get
  (`.nautilus-file-chooser`: xdg-desktop-portal-gnome hands it to Nautilus)
  a tint of the theme's glass, the `.sidebar-pane` a veil on it
  (`gtk_sidebar_glass`, `gtk_pane`, dense enough to read over any wallpaper; opaque when the
  theme turns blur off) and the file view opaque; a niri window rule
  (`templates/render/niri.kdl`, `org.gnome.Nautilus`) blurs behind it. KWin has no such rule, so there the window
  is opaque. Narrow
  windows (collapsed split view) go opaque. Selected files are an accent tint,
  grey in the background, like Finder's; traffic lights sit in the sidebar.
  Glass is per app on purpose: GTK CSS can't match an app id and libadwaita
  gives windows no per-app class, so a generic transparent window would show
  the desktop unblurred in every app niri doesn't blur. A new glass app needs
  its window class in gtk.css and its app id in niri.kdl, together.
- **Dolphin (Qt) glass** — `programs.loft.qt`: the `qt` unit renders a Kvantum
  theme and a KDE color scheme, neutral with the theme's accent; Kvantum paints the window as
  the same glass tint (toolbar, Places panel and status bar sit on it), the
  file view stays opaque, selections are accent pills. niri.kdl blurs
  `org.kde.dolphin`. Unlike Nautilus the toolbar spans the window (Dolphin's
  layout), and there are no traffic lights: Qt apps draw no window buttons on
  niri. Assigned to Dolphin only (Kvantum `[Applications]`, dolphinrc keys),
  never as a global Qt style.
  Places is a floating pane with inset hover / selection pills,
  through `dolphin.qss` (a style sheet the `dolphin` launcher passes; the
  only lever that moves KIO's Places viewport).
- **GTK 4 base theme (optional)** — `programs.loft.gtkBase.{dark,light}`: a full
  libadwaita stylesheet (MacTahoe's `-l` CSS: Tahoe toolbars, pill buttons, Finder
  path bar) imported under the theme's gtk.css. The `gtk` hook links
  `<state>/gtk-base.css` to the one matching the theme's polarity. MacTahoe
  hardcodes its own greys and blue (#2E7CF7) instead of libadwaita's named
  colors, so gtk.css repeats those selectors with the neutral material: opaque windows
  (MacTahoe's blur build makes every `.background` 75% translucent, which
  niri doesn't blur), headerbars, views, opaque popovers / menus / dialogs
  (`gtk_raised`: surface in dark themes, near-white in light ones), and the
  accent on selections, checked / suggested buttons, switches, checks, sliders,
  progress, links, focus rings and rubberbands. Disabled window buttons (niri has
  no minimize) are grey. The same rules cover GTK 3 apps on MacTahoe's GTK 3
  theme.

## Not copied
- The notch, HDR UI highlights, and iOS-style app icon layers.
