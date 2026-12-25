# Loft — Plan

> **KDE Plasma (KWin) is the only target** (decided 2026-12-21,
> [#76](https://github.com/Codys-Wright/loft/issues/76)). Loft is the desktop environment: it
> owns the settings and the policy, KWin and the KDE services carry them out.
> [KWIN.md](KWIN.md) says how, feature by feature. Loft started on niri; what was planned
> and built for it is in this file's history.
>
> **Loft** is a desktop for creative work, music production and
> programming: KDE Plasma's KWin + our own Quickshell shell, a macOS-inspired Liquid Glass
> design language, fully themeable at runtime. It's a standalone flake (you
> can `nix run` it) that the NixOS fleet (`~/.flake`, Codys-Wright/nix-config)
> consumes as an input. Themes live in a separate repo, **loft-themes**.
>
> The fleet's [`docs/desktop-design.md`](https://github.com/Codys-Wright/nix-config/blob/main/docs/desktop-design.md)
> holds Cody's personal workflow: workspaces, monitors, per-app placement.

---

## 1. Goal

A desktop we own end to end, macOS-inspired in look and feel, built on KDE Plasma (KWin) and
our own Quickshell shell:

1. **Our own shell.** A Quickshell (QML) shell living in this repo with a menu
   bar, dock, control center, notifications, OSD, a Dynamic Island and an app
   switcher. It replaces plasmashell, and keeps growing
   into the system we need.
2. **Runtime-flexible everything.** NixOS sets the *defaults* (theme, shell
   settings, KWin config). Anything can be changed at runtime without a
   rebuild. A **save-back tool** promotes runtime changes into the repo once
   we decide we like them.
3. **Mac-like design language, fully themeable.** The *components* are
   macOS-inspired in shape and behavior: Liquid Glass surfaces, menu bar,
   dock, Control Center, Dynamic Island. *Themes* are not limited to a mac
   look. A theme can be anything: anime, pixel art, e-ink, Nier. It drives
   every token the components expose, including colors, wallpaper, fonts,
   radii, glass tint/opacity/blur, and optionally a whole lock/greeter
   design.
4. **Runtime theming across the whole desktop**, the way
   [Cozytile](https://github.com/Darkkal44/Cozytile) does it. A theme is one
   switch that recolors the shell, terminals, GTK, launcher, lock screen,
   greeter and wallpaper. We also build our own theme selector.
5. **A theme manager, outside the NixOS build.** Themes are packs you
   *install* at runtime (`loft theme install …`), author yourself, and share
   (a git repo or tarball). The NixOS build ships only the engine and a small
   default set. Adding all 39 qylock themes must never be needed to build a
   machine.
6. **Uses KWin's own blur** (`ext-background-effect`) for the glass surfaces.
7. **A matched launcher:** [walker](https://github.com/abenz1267/walker) with
   our own Spotlight-style layout, styled by the active theme.
8. **A Quickshell login and lock screen** in
   [qylock](https://github.com/Darkkal44/qylock)'s format: one QML design that
   serves as both the SDDM greeter and the lock screen. **All qylock themes
   can be installed** through the theme manager.
9. **macOS keyboard parity.** Cody switches between this desktop and voyager
   (macOS) all day, so the same physical keys must do the same things on both.
10. **Testable without rebooting.** Develop and test everything in a nested,
   headless KDE session ([TESTING.md](TESTING.md)).

### Non-goals (for now)
- No greetd and no second display manager. SDDM stays, with our theme.
- Not a general distro. We serve the use cases in `desktop-design.md`.
- vorssaint-utils is not installed anywhere (see §3).

---

## 1a. Repository boundary and flake

### What lives where

| Loft (this repo, public) | loft-themes (public) | nix-config fleet (`~/.flake`) |
|---|---|---|
| Shell (QML), `loft` CLI (theme engine, manager, importers, save-back), lock/greeter loaders + vendored qylock shim, walker Spotlight layout | Our authored theme packs + `index.json` (packs + `qylock:*` / `cozytile:*` importer entries) | Host and personal layer: monitors/outputs, named workspaces + app rules (`desktop-design.md`), REAPER/Dante rules, xremap keyboard (until shared, see §5), which hosts/users get Loft, *personal* default settings and theme |
| Default shortcuts, window rules and KWin scripts, loaded while Loft's shell runs | | Per-host monitors and hardware |
| Built-in themes: the default + a couple of basics (a build needs only these) | Everything else, installed at runtime | |
| NixOS + home-manager modules | | den aspect `fleet.desktop._.loft` wraps those modules (input declared inline, the dendritic idiom) |

Open boundary question: should the creative-workflow *opinions* (semantic
workspaces music/code/video, workflow profiles such as music mode with fixed
FPS or gaming mode with no effects) become Loft features with
defaults? Or stay personal in the fleet? *Leaning:* the **mechanisms**
(profiles, per-workspace wallpaper, run-or-raise) go in Loft, and the
**specific assignments** stay in the fleet.

### Flake outputs

`nix flake show` lists them. The ones to know: `packages.loft-shell` (QML + quickshell with its
runtime deps), `loft` (the CLI), `loft-kwin` (the bridge to KWin), `loft-config`, `loft-dev` /
`loft-input` / `loft-shot` (test sessions), `loft-sddm-theme`; `nixosModules.default` and
`homeManagerModules.default` (`programs.loft`); `checks` (everything in `nix/checks.nix`).

### Module options sketch (home-manager)

```nix
programs.loft = {
  enable = true;
  theme = "tokyonight";                 # default theme (built-in or a pack path)
  extraThemes = [ ];                    # optional: pin packs into the build if you WANT to
  settings = lib.importJSON ./loft.json;     # consumer defaults (save-back target, §4.1)
  saveTarget = "${config.home.homeDirectory}/.flake/users/cody/_data/loft.json";    # null = no save-back
  dev.source = null;                    # e.g. "~/Development/loft" → live symlinks (cody)
};
```

## 2. Where it started

The fleet ran niri with Noctalia, a build-time Stylix theme and swaylock (October 2026). Loft
replaced the shell first, then moved to KWin (November 2026).

---

## 3. Upstream references: what we take from each

| Project | What it is | License | How we use it |
|---|---|---|---|
| [javiiervm/dotfiles](https://github.com/javiiervm/dotfiles) | Hyprland + Quickshell "Liquid Glass" macOS shell: Dynamic Island, Control Center, dock, launcher, Alt-Tab, lock | No LICENSE file, but **the author has given permission to use the designs as a starting point** | **Our starting point.** Port its components (glass surfaces, island, control center, dock, switcher) into `src/`, credited in `CREDITS.md` with a link to the permission. TODO: record that link. The port needed real rework for the compositor and for theming (below) |
| [Cozytile](https://github.com/Darkkal44/Cozytile) | Qtile/X11 rice with one-key theme switching; themes **Cozy, Sakura, Natura, Everforest, Carbon** | **None** | **The theming pattern** (theme = per-app fragments + one apply script + picker + per-app reload hooks), **and all five themes as installable packs.** A `cozytile` importer in the theme manager fetches each theme's palette, wallpaper and SDDM art from upstream at install time and converts it to our format. Nothing is committed here, so the unlicensed assets never enter this public repo. We do *not* copy its `cp -r ~/Themes/X ~` mechanism, which fights home-manager's read-only symlinks |
| [walker](https://github.com/abenz1267/walker) + elephant | GTK4 launcher frontend + provider backend (apps, calc, files, clipboard, symbols, websearch, …) | GPL-3.0 | Consume from **nixpkgs** (walker 2.17, elephant 2.22) + HM `services.walker` / `services.elephant`. Write our own theme |
| [qylock](https://github.com/Darkkal44/qylock) | 39 themes that each run as **both** an SDDM greeter and a Quickshell `WlSessionLock` lock screen, through an SDDM-API shim | GPL-3.0 | **Vendor the small shim** into our lock/greeter loader. **Every qylock theme is installable** via a `qylock` importer in the theme manager: a sparse checkout of just that theme's directory, since the repo is ~1.2 GB of mostly `bg.mp4`. Never a flake input and never part of a machine build |
| [vorssaint-utils](https://github.com/vorssaint/vorssaint-utils) | Native macOS (Swift) all-in-one menu-bar utility | GPL-3.0+ | **Not installed. A feature checklist for our shell** (§6.4) |

### Porting notes for the javiiervm shell (what the port has to change)
- It is Hyprland-only: 9 files import `Quickshell.Hyprland`
  (`focusedWorkspace`, `dispatch`, `HyprlandFocusGrab`, `GlobalShortcut`), and
  it shells out to `hyprctl` for gaps, sunset and window focus.
  → One compositor service (`services/Compositor.qml` over `KWin.qml`, fed by
  `loft-kwin`), and `IpcHandler` + KDE's global shortcuts instead of
  `GlobalShortcut`.
- Its own Python notification daemon, bash FIFO daemon and fake `swaync-client`
  bins → replace with Quickshell's built-in `Services.Notifications`,
  `Services.Pipewire`, `Services.UPower`, `Services.Mpris` and `SystemTray`.
- Hardcoded `/home/javier` paths and a OneDark `Theme.qml` singleton, plus
  132 raw hex literals → every color must go through our `Theme` singleton
  from day one.
- Its "Liquid Glass" relies on Hyprland layer blur. KWin provides it
  natively (§4.3).

---

## 4. Architecture

### 4.1 The layering model: defaults → runtime overrides → save-back

This is the core of "NixOS sets the defaults, runtime can change anything".
There are three layers, and the later layers win:

```
 1. product defaults          2. consumer defaults             3. runtime overrides
    (Loft repo)                  (fleet: module options/JSON)     (~/.local/state/loft/overrides)
    shell/defaults.json   ⊕      settings = importJSON …    ⊕     shell.json, theme-<name>.json
    built-in themes              theme = "…"                       (settings UI, theme selector, CLI)
           ▲                            ▲                                   │
           │  loft save --upstream      │  loft save (default)              │
           └────────────────────────────┴───────────────────────────────────┘
```

- **Defaults are JSON data, not Nix code**, both in Loft (product
  defaults) and in the consumer (`settings = lib.importJSON ./loft.json`).
  That makes save-back a *data* merge (JSON → JSON plus a `git diff`), never
  Nix code generation.
- **Effective value = product ⊕ consumer ⊕ overrides.** The home-manager
  module writes the first two merged into one store file. The shell reads
  that plus the overrides through `FileView` + `JsonAdapter` with
  `watchChanges`, so a write to an override file applies live. The settings
  UI and the theme selector only ever write to `overrides/`.
- **`loft diff` / `loft save`** (the save-back tool):
  - `loft diff` shows runtime overrides against the effective defaults.
  - `loft save [--shell] [--theme <name>]` merges overrides into
    **`saveTarget`** (the consumer's JSON, e.g. a file in `~/.flake`), then
    clears what it promoted. This is the normal path: *my* preferences go to
    *my* config.
  - `loft save --upstream` writes to a Loft checkout instead, which
    changes the product defaults.
  - `loft save --as-theme <new>` snapshots the tweaked theme as a new
    **pack**. That pack can stay local, be exported, or be PR'd to
    loft-themes.
  - It refuses when the target file has uncommitted changes, and prints the
    `git diff` for review. It never commits on its own.
- **KDE's files** (`kwinrc`, `kxkbrc`, `kscreenlockerrc`, …) are written from Loft's settings
  while its shell runs, never edited by hand (KWIN.md §4, §5).
- **Machines and users without a checkout** (`saveTarget = null`) get the same
  layering and can change things at runtime. There is just nowhere to save
  back to.

### 4.2 Theme system: engine, packs, manager (`loft` theme engine)

**Design language vs theme.** The *design language* (component shapes,
layout, glass treatment, animation) belongs to the shell and is mac-like. A
*theme* is mainly **the color palette and the glass/blur state that every
component reads.** Nothing else is required. A theme can look like anything.

**Theme core** (`theme.json`, the only required file):
- `palette`: base16/24 colors + semantic roles (`bg`, `surface`, `overlay`,
  `text`, `subtext`, `accent`, `accent2`, `urgent`, `ok`, `warn`), and
  `polarity` (dark/light).
- `glass`: `blur` on/off, `xray` on/off, tint color, surface opacity, noise,
  saturation.

**Optional pack extras** (each falls back to the default theme's when absent):
- `wallpaper` (image or video), `fonts`, `radii`, a `lock/` QML design
  (qylock format), `greeter/` art, and per-app overrides
  (`apps/<consumer>.*`) for when generated output isn't good enough.

**Theme pack** = a directory (`manifest.json` with name, author, version,
license, source + the files above). Packs are shared as a git repo, a tarball,
or a subdirectory of either.

**One renderer, runtime-first.** Themes can arrive after the build, so
rendering can't live only in Nix. `loft theme render` is a runtime program,
and the per-consumer templates ship with it in the store:

| Consumer | Generated from the theme | Live reload |
|---|---|---|
| Shell (Quickshell) | `theme.json` as-is | `FileView watchChanges` (instant) |
| kitty | `kitty.conf` (colors, `background_blur`) | `include` + `kill -SIGUSR1` |
| Ghostty | `ghostty.conf` | `config-file = ?…` + `SIGUSR2` (*verified: GTK apprt reloads config on SIGUSR2*) |
| GTK 3/4 | `gtk.css` (`@define-color`), color-scheme | `@import` + `gsettings set … color-scheme` |
| walker | `walker.css` (`@define-color loft_*`) | CSS is re-read on every open (confirmed in source) |
| Qt / KDE apps | `kde.colors`, `kvantum.kvconfig`, `dolphin.qss` | KDE's own change signals (KWIN.md §4.14) |
| Window decorations | `kdecoration.ini` | Loft's KWin decoration (KWIN.md §4.4) |
| Lock / greeter | pack `lock/` or the default design + palette | Read at lock time; greeter, see §4.5 |
| Wallpaper | path | the shell draws it (`src/wallpaper/`) |

Nix calls the *same* renderer at build time for the built-in packs, so
"default theme from Nix" and "installed theme" produce identical output.

**Where themes live:**

| Location | Contents | Written by |
|---|---|---|
| store: `pkgs.loft-themes-builtin` (rendered) | A small built-in set: the default + a couple of light/dark basics | NixOS build (the only themes a build needs) |
| `~/.local/share/loft themes/<name>/` | Installed and user-authored packs | `loft theme install/new/import` |
| `/var/lib/loft/themes/<name>/` | Packs promoted for the **greeter** (sddm must read them) | polkit-allowed helper (§4.5) |
| `~/.local/state/loft/rendered/<name>/<hash>/` | Render cache, keyed by pack content + renderer/template hash | `loft theme apply` |
| `~/.local/state/loft/current` | Symlink to the active rendered theme (swapped atomically) | `loft theme apply` |

**Theme manager CLI** (`loft theme`; the shell's selector is a GUI over the same commands):

```
loft theme list [--available]                    # local packs; --available: index entries not installed
loft theme browse|search [words…] / info <name>  # the themes index (loft-themes)
loft theme install <name>                        # by name, from the index (a pack or an importer theme)
loft theme vibes [<name>] [--json] [--dir DIR]    # wallpapers + lock designs that fit (own, curated, ranked)
loft theme apply <name>                          # render (cached) → swap current → reload hooks
loft theme install <git-url|tarball|path>        # any pack
loft theme install qylock:<theme> | qylock:all # importer: sparse-checkout that theme dir
loft theme install cozytile:<theme> | cozytile:all
loft theme install --list qylock:                # what an importer offers
loft theme new <name> [--from <theme>]           # scaffold a pack to author
loft theme edit <name>                           # live token editing (selector does this too)
loft theme export <name> [-o pack.tar.zst]       # share
loft theme remove <name>
```

**Importers** convert upstream themes into packs at install time. Nothing
third-party is committed here or built into a machine:
- `qylock:<theme>`: brings its lock/greeter QML + assets as the pack's
  `lock/qylock/` (manifest `lock: {format: qylock, path: lock/qylock}`).
  Palette: from the theme's `theme.conf` colors when present, otherwise
  extracted from its background (our own median cut + k-means in Python;
  video frames via ffmpeg), with an editable result. Playing video
  backgrounds needs gstreamer, which the engine module installs (cheap).
  The theme's own fonts go in the pack (inside `lock/qylock/`).
- `cozytile:<name>` (Cozy, Sakura, Natura, Everforest, Carbon): palette from
  its qtile/rofi colors and theme switcher (Carbon: its pywal `e-ink.json`),
  wallpaper, SDDM art → `greeter/`. Cozytile's SDDM themes are themselves
  qylock-format, so `greeter/` could also be declared as the pack's `lock`.

**Index for sharing:** `loft theme` reads one index (`$LOFT_THEME_INDEX`:
a path or URL, `none` = off; cached a day). The default is `index.json` in
our loft-themes repo (§8.3), listing our own packs plus every qylock/cozytile
importer theme, with preview palettes, vibe groups and curated palettes
(§8.2). Anyone can host one. Format and commands: THEME-FORMAT.md, "Themes
index".

**Overrides and save-back** (§4.1): per-token tweaks go to
`overrides/theme-<name>.json`. `loft save --as-theme <new>` writes
a new **pack**. That pack can either stay installed locally, be exported for
sharing, or, with `--builtin`, be copied into this repo's `themes/` so Nix
ships it as a default.

**Stylix's role shrinks** to build-time fonts, cursor and the boot default.
Runtime themes own colors and glass. Set Stylix targets to *off* for anything
the runtime layer drives, so the two don't fight.

### 4.3 Glass: KWin's blur

- The shell asks for blur per surface through `ext-background-effect`
  (`BackgroundEffect.blurRegion`), which KWin implements.
- Windows: kitty `background_blur 1`, Ghostty's own option, Kvantum for Qt apps (KWIN.md
  §4.14). Translucency for every other window has no KWin side yet (#110).
- A per-theme `glass` block decides intensity and can turn blur off entirely.

### 4.4 Shell (`loft-shell`)

**Source:** `src/` in this repo (QML), packaged as `loft-shell`, a
`quickshell` wrapper with every runtime dependency on PATH.

**Runs as** a systemd user service bound to `graphical-session.target`, so
it can be restarted and logs to the journal (`loft-plasma-shell`; it and
plasmashell exclude each other, KWIN.md §5).

**Dev vs installed:** `nix run .#dev` (and the HM option `dev.source`, which
cody sets in the fleet) points Quickshell at the live checkout, so it
hot-reloads on save. Everyone else runs the store copy.

**Structure** (each component reads colors and metrics only from `Theme`):

```
src/
  shell.qml                 # thin: instantiates per-screen windows only
  services/                 # singletons: Compositor (over KWin), Theme,
                            #   Settings (defaults ⊕ overrides), Audio, Network,
                            #   Bluetooth, Power, Media, Notifications, Clipboard
  bar/                      # macOS menu bar: app menu/title, workspaces, tray, clock, status
  dock/                     # magnifying dock, pinned + running apps
  controlcenter/            # Wi-Fi, BT, audio devices/mixer, brightness, focus, night light
  island/                   # Dynamic Island: media, timers, recording, notifications
  switcher/                 # Cmd+Tab app switcher (windows grouped by app-id)
  osd/                      # volume / brightness / mic toasts
  settings/                 # settings app: writes overrides, shows "differs from default"
  theme-selector/
```

### 4.5 Lock screen and greeter (`loft-lock`)

- **One static loader, runtime designs.** NixOS installs a single SDDM theme
  and a single Quickshell lock, both thin *loaders*, plus qylock's vendored
  SDDM-API shim (GPL-3.0, kept in its own directory with its license). The
  loader `Loader`s the active theme's `lock/Main.qml` (a qylock-format
  design) and falls back to our default design (mac-style: big clock, glass
  card over the blurred wallpaper, avatar, password pill) colored by the
  palette. Through the shim, the *same* design runs as the **SDDM greeter**
  and as the **Quickshell lock screen** (`WlSessionLock` + PAM).
  - Installing or switching lock designs never needs a rebuild, and SDDM's
    configured theme name never changes.
  - qylock themes (`loft theme install qylock:…`) drop straight in, because
    they are already in this format.
- **Lock** follows the user's current theme from
  `~/.local/state/loft/current`.
- **Greeter** runs as `sddm` before login, so it reads
  `/var/lib/loft/greeter` (a symlink to a pack under
  `/var/lib/loft/themes/`). `loft theme apply --greeter` (or a
  "use for login screen too" toggle in the selector) copies the pack there
  through a narrow polkit-allowed helper, not Cozytile's blanket `sudo tee`.
  The Nix default theme is used until then. *Multi-user note:* the greeter
  theme is machine-wide, and the lock theme is per user.
- Integration: replace `theme = "MacTahoe-Dark"` in `sddm.nix` (otherwise a
  conflicting definition). Add qt6 multimedia/svg/5compat + gstreamer to the
  greeter's `extraPackages` so video backgrounds work. Drop swaylock and
  route swayidle → `loft-lock`. Don't use qylock's `lock.sh` (it
  `killall -9`s other lockers) or its flake module.

### 4.6 Launcher (walker)

- walker + elephant from nixpkgs via HM `services.walker` /
  `services.elephant` (service mode, `--gapplication-service`). Don't also
  import upstream's flake module, because both define the same units.
- Our theme: a Spotlight look (centered pill, large input, grouped results).
  Its `style.css` `@import`s the active theme's `walker.css`, so it
  recolors with no restart.
- Providers to enable: apps, calc, files, clipboard, symbols, runner,
  websearch, windows, bluetooth, wireplumber.
- Binds: Cmd+Space (Spotlight) and Mod+Space. The shell's own app grid
  (Launchpad) stays optional.

---

## 5. Keyboard: macOS parity (decided: Option A)

The constraint is that **the same physical keys do the same thing on
THEBATTLESHIP and voyager.**

| Physical key | Linux (Loft) | macOS native |
|---|---|---|
| Super (Cmd position) | **Cmd**: app shortcuts via xremap (copy, paste, tabs, …) | Cmd |
| Caps (hold), Esc (hold), Right Alt, Right Ctrl (hold, `right-ctrl-mod`) | **the WM key**: a private xremap key that sends **Meta** + the next key (KWIN.md §4.5) | — (voyager: Caps-hold → Hyper) |
| Left Ctrl | Ctrl (terminal signals, readline) **+ ⌃←/→/↑/↓ aliases below** | Ctrl (terminal, Emacs text nav, Ctrl+←/→ Spaces, Ctrl+↑ Mission Control, Ctrl+↓ App Exposé) |
| Alt | Option (word navigation) | Option |

**Option A (decided 2026-10-31): Caps-hold = WM key on both machines, plus
macOS's own Ctrl aliases on Linux.** Option B (Ctrl as the WM key) was
rejected: Ctrl+letters collide with terminal signals (C, D, R, W, L, Z) and
with Emacs text navigation in every macOS text field (A, E, K, N, P).

- The WM layer stays on Caps-hold. voyager maps Caps-hold → Hyper
  with kanata from nix-darwin and binds its WM on Hyper (fleet repo).
- macOS's own WM-ish shortcuts work on Linux too, Ctrl+letters untouched:

  | macOS | Loft | shortcut |
  |---|---|---|
  | ⌃← / ⌃→ (move a space) | KWin's previous / next desktop, inside the KDE Activity (Loft leaves this key to KDE) | Meta+Ctrl+Left / Right |
  | ⌃↑ Mission Control | KWin's Overview | Meta+Ctrl+Up |
  | ⌃↓ App Exposé | Loft's switcher on the focused app's windows (`switcher windows`: one entry per window, stays open; ←→ / hover, Return / click, Esc; ⌃↓ again closes) | Meta+Ctrl+Down |

**The conflict, and how it is avoided.** xremap sends apps Ctrl+←/→/↑/↓ for
⌥←/→/↑/↓ (word / paragraph navigation) and Ctrl+Home/End for ⌘↑/↓. A global
shortcut on Ctrl+← would swallow word navigation, so **Loft never binds a plain
Ctrl+arrow.** xremap's `mac-parity` group takes the *physical* ⌃+arrow and
re-sends it with Meta added: ⌃← reaches KWin as Meta+Ctrl+Left. xremap never
re-reads its own output, so the Ctrl+Left it sends for ⌥← is not touched. The
group is `exact_match`, so ⌃⇧← (select by word on Linux) and ⌃⌘← stay what
they were. `tests/test_parity.py` checks that no key any xremap group sends
apps is a shortcut of Loft's. Without the keyboard layer (xremap off, or an app
in *Apps to leave alone*) ⌃←/→ are plain Ctrl+arrows for the app: no alias,
nothing broken.

**The bind table is data:** `cli/loft/keymap/parity.json` (flake output
`lib.keyboardParity`). `python3 -m loft.parity --write` generates the
parity block of `shortcuts/shell-binds.kdl.in` and the `mac-parity` xremap
group in `cli/loft/keymap/mac.json` from it; `tests/test_parity.py` fails
when either drifts. Its `$comment` explains the fields. For voyager each entry also has the
`com.apple.symbolichotkeys` id of the native shortcut.

**Left for voyager (fleet repo, nix-darwin):** kanata Caps-hold → Hyper;
the WM (OmniWM or AeroSpace, §8.5) bound on Hyper from Loft's Mod binds
(shell-binds); and making sure the native shortcuts in the table
are on (`system.defaults.CustomUserPreferences."com.apple.symbolichotkeys"`
with the `macHotkey` ids: 79/81 spaces, 32 Mission Control, 33 App Exposé,
64 Spotlight) by reading `inputs.loft.lib.keyboardParity`. The WM layer
itself isn't in the table yet: that comes with the voyager WM choice.

### Shortcut audit (checked 2026-10-31)

Physical keys on a Mac-layout keyboard, Loft's xremap layer on.

| macOS | Linux (Loft) | Status |
|---|---|---|
| ⌘Space Spotlight | Meta+Space → Spotlight | ✓ |
| ⌘Tab / ⌘⇧Tab | Meta+Tab → Loft's app switcher | ✓ |
| ⌘\` | xremap → Alt+grave → KWin's switcher for this app's windows | ✓ |
| ⌘Q quit app | xremap → Alt+F4 → quit guard (hold to quit protected apps) | ✓ |
| ⌘W close window | xremap → Ctrl+W (terminals Ctrl+Shift+W), the app closes the tab / window | ✓ |
| ⌘H hide | was Ctrl+H to the app; now Super+H (Right Super) → `appmenu hide`: the app's windows are minimized, like the menu's Hide | ✓ (filled) |
| ⌘M minimize | was unbound (Mod+M leaked to the app); now Super+M → `appmenu minimize`: the focused window is minimized | ✓ (filled) |
| ⌘⇧3 / 4 / 5 | Super+Shift+3/4/5 → capture screen / area / toolbar | ✓ |
| ⌃⌘Q lock | Mod/Super+Ctrl+Q → lock. Before: xremap's ⌘Q → Alt+F4 also took ⌃⌘Q (extra modifiers match unless exact) and sent Ctrl+Alt+F4 — a VT switch | ✓ (fixed) |
| ⌘⌥Esc force quit | Mod/Super+Alt+Escape → System Monitor → Processes (Quit / Force Quit) | ✓ (filled) |
| ⌘, settings | xremap → Ctrl+comma: the app's own settings, like macOS. Loft Settings: Mod+Comma (Caps+,) | ✓ |
| ⌃⌘F full screen | Mod/Super+Ctrl+F → fullscreen-window (was Ctrl+F to the app: find) | ✓ (filled) |
| ⌃⌘V / ⌃⌘A / ⌃⌘S (Loft's own) | Quick Panel / Arrange / Space Switcher: same fix as ⌃⌘Q, the ⌘→Ctrl groups no longer turn them into Ctrl+V / A / S | ✓ (fixed) |
| ⌃←/→, ⌃↑, ⌃↓ | Spaces, overview, App Exposé (above) | ✓ (new) |

---

## 6. What shipped, and what is open

Per-feature status lives in [FEATURES.md](FEATURES.md), the source of truth. The phases this
section used to hold (dev loop, theme engine, theme manager and importers, vibes, shell,
launcher, lock and greeter, the vorssaint-utils backlog) are done; the notes below are the
design decisions from them that still hold.

**Theme engine**
- The CLI is Python (stdlib + `jsonschema`): JSON, color math and tests are natural there, and Nix
  runs the same program for the built-ins. Templates are `string.Template` files; all logic
  (derived colors, conditional snippets) is in `cli/loft/render/`.
- The render cache is `rendered/<name>/<hash>/`, so `apply` never rewrites the directory `current`
  points into.
- Importers fetch blob-less and sparse at install time: `cozytile:all` downloads ~15 MB, a qylock
  theme only its own directory (0.3–78 MB).

**Lock and greeter**
- One design, two hosts: `src/lock/design/` uses only QtQuick, `Theme` and the glass components,
  and the build copies it into the SDDM theme (`lock/sddm/`, `nix/lock.nix`) with `qs.*` imports
  rewritten. It fails if the shared design ever imports Quickshell. Plasma's locker shows it as a
  shell package (KWIN.md §4.3).
- Frost is rendered in-scene (`FrostedGlass`: a blur of the lock's own wallpaper under a
  `GlassSurface`), since a lock surface is opaque and there is nothing behind it to blur.
- qylock's shim is not vendored; a pack's design gets SDDM's API subset plus a `lock` object
  ([THEME-FORMAT-LOCK.md](THEME-FORMAT-LOCK.md)). One that doesn't compile falls back to the
  built-in one.
- Greeter sync stages the pack as the user and streams it to a polkit-allowed helper as a tar on
  stdin, so root never reads the user's files. The helper only accepts regular files named
  `theme.json`, `greeter.json`, `wallpaper.*`, `lock/…` under a size cap.

**Open**
- Cut over the remaining hosts (#4, [CUTOVER.md](CUTOVER.md)).
- Daily use on the real desktops, checked by hand (#75), and tests for the shell (#78).
- Window opacity, blur and glass rules under KWin (#110).
- voyager's side of the keyboard (§5).

---

## 7. Repo layouts

**Loft**
```
flake.nix                 # flake-parts; outputs in §1a
src/                      # loft-shell QML
  shell.qml  services/  bar/  dock/  controlcenter/  island/  switcher/  osd/  lock/  settings/  theme-selector/
lock/                     # SDDM loader theme (sddm/); the Quickshell lock is src/lock/
cli/                      # `loft` CLI: render, theme manager, importers (qylock, cozytile), diff/save, greeter helper
templates/render/         # per-consumer templates: kitty.conf, ghostty, gtk.css, walker css, kde.colors, Kvantum …
themes/                   # built-in packs only (default + basics)
shortcuts/                # default keyboard shortcuts
crates/                   # loft-kwin (bridge to KWin), loft-config, loft-appmenu, loft-input, loft-sleep
nix/
  packages/  modules/nixos.nix  modules/home.nix  apps.nix  checks.nix
docs/PLAN.md  CREDITS.md  LICENSE
```

**loft-themes**
```
index.json                # generated (`tools/gen-index` = `loft theme index build`): format 2 entries for packs/ + every qylock/cozytile theme
catalog.json              # hand-maintained: repo/branch, importers, per-entry overrides (tags, preview, curated palettes, hidden), vibe groups
packs/<name>/             # v1 (manifest.json + theme.json) or v2 (pack.json) packs; optional preview.{png,jpg,webp}
tools/gen-index
```

**Fleet (`~/.flake`) after integration**
```
modules/desktop/loft/loft.nix              # fleet.desktop._.loft — flake-file input + wraps the modules
users/cody/_data/loft.json                 # cody's consumer defaults (saveTarget)
```

## 8. Open decisions

1. ~~**Keyboard:** Option A or Option B?~~ Decided: A (below).
2. ~~Pack palette mapping for imports~~ — decided, see below.
3. ~~Theme index home~~ — decided, see below.
4. **Shell name** (placeholder: `loft-shell`).
5. **voyager WM:** stay with OmniWM (as `desktop-design.md` plans), or
   AeroSpace, which has a richer config, for the parity layer?

### Decided
- **Keyboard (§5): Option A.** Caps-hold stays the WM key on both
  machines; macOS's own Ctrl aliases work on Linux (⌃←/→ spaces, ⌃↑
  overview, ⌃↓ the app's windows), reaching KWin as Meta+Ctrl+arrow through
  xremap so plain Ctrl+arrows (⌥←/→ word navigation) stay the apps'.
  Ctrl+letters untouched. The bind table is `cli/loft/keymap/parity.json`
  (`lib.keyboardParity`); voyager's side lives in the fleet repo.
- **Theme index home (§8.3, #5):** the separate public **loft-themes** repo
  (`Codys-Wright/loft-themes`) holds `index.json` (generated), `catalog.json`
  (curated data) and our shareable packs; Loft reads it by URL
  (`$LOFT_THEME_INDEX`, default its raw GitHub URL) and nothing in it is a
  build input. Loft carries the format, the reader and the generator
  (`loft theme index build`), so they're tested with the CLI.
- **Palette mapping for imports (§8.2, #5): extract, then curate the ones we
  use.** Importers derive every palette automatically: the theme's own config
  colors first (Cozytile: qtile/rofi/pywal; qylock: `theme.conf`), the rest
  extracted from its background with our own median cut + k-means
  (`palette.py`, not matugen/wallust), video frames via ffmpeg, roles the
  upstream lacks filled and contrast-checked. Nothing requires hand-mapping.
  Where a derived palette is wrong for a theme we use, a curated mapping
  (any roles, and/or polarity) goes in loft-themes' `catalog.json` →
  `index.json` `curated`, and is laid over the derived one at install time;
  the result stays an ordinary pack, editable afterwards.
- Themes are mainly **palette + glass/blur state**. The design language
  (Liquid Glass, mac-like components) is fixed, and themes need not be
  mac-like.
- javiiervm/dotfiles is our **starting point** (author permission; credit in
  `CREDITS.md`, link TODO).
- qylock and Cozytile themes are **all** available, but only through the
  runtime theme manager, never as a build dependency. qylock: vendor the shim
  only, no flake input.
