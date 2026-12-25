# Loft

[![Checks](https://github.com/Codys-Wright/loft/actions/workflows/checks.yml/badge.svg?branch=main)](https://github.com/Codys-Wright/loft/actions/workflows/checks.yml)

(Formerly studio-linux.) A desktop for creative work, music production and programming: our own
[Quickshell](https://quickshell.org) shell in a **KDE Plasma** session, with a macOS-inspired Liquid Glass
design language that is fully themeable at runtime. KWin is the compositor and KDE's services stay
(power, lock, displays, shortcuts, Activities); Loft replaces plasmashell with its bar, dock, Spotlight,
Control Center and Settings, and hands the session back to plasmashell cleanly
([docs/KWIN.md](docs/KWIN.md)).

> **Platform: KDE Plasma (KWin) is the only target.** Loft started on
> [niri](https://github.com/niri-wm/niri) and left it in December 2026
> ([#76](https://github.com/Codys-Wright/loft/issues/76)). Settings saved back then are carried over on the first
> start (`cli/loft/migrate.py`).

To use it: Loft's NixOS module (`nixosModules.default`) adds a **"Loft"** login session to SDDM next to
plain "Plasma"; `loft-plasma use loft|plasma` switches a running Plasma session between the two shells.

## Develop

```sh
loft dev live                       # in a "Loft" Plasma session: run this checkout's shell + launcher in place
                                    #   of the installed ones, QML hot reload on save (`loft dev live stop` hands back)
nix run .#safe -- nix run .#dev -- --session NAME   # a headless, nested KDE session for tests (docs/TESTING.md);
                                    #   refused without `safe`, which hides the live desktop from it
                                    #   (`loft dev …` is the same as `loft-dev …`)
LOFT_SESSION=NAME nix run .#loft -- --dev theme apply latte   # recolor that session live (checkout templates/themes)
nix run .#shot -- --session NAME --grid out.png                # screenshot it (--zoom, --output, --mark …)
```

Testing (agents included): `nix run .#safe -- nix run .#dev -- --session NAME` starts an isolated, headless test
session (own bus, runtime dir and state; offscreen, rendered on the GPU, exact size);
`nix run .#shot -- --session NAME --grid` screenshots it with a coordinate grid, and
`nix run .#input -- --session NAME click X Y` / `type` / `drag` / `key super+space` drives it.
See [docs/TESTING.md](docs/TESTING.md) and the `skills/loft-drive` agent skill.

### Upgrading from studio-linux

Everything is named `loft` now: the CLI (`studio` → `loft`), packages (`studio-*` →
`loft-*`, `.#studio` → `.#loft`), `STUDIO_*` → `LOFT_*`, `programs.studio-linux` →
`programs.loft`, the user services `loft-shell` / `loft-launcher`, the SDDM theme `loft`,
layer namespaces `loft:*` and the paths below. On first start (the home-manager activation,
or `loft-session` / `loft-shell` without `LOFT_STATE_DIR`) `loft-migrate` moves
`~/.local/state`, `~/.local/share` and `~/.cache` `studio-linux` → `loft` and leaves a
symlink at each old path; the home-manager module also links `~/.config/studio-linux` →
`loft`. For one release `programs.studio-linux.*` still evaluates (renamed options), the CLI
reads `STUDIO_*` when the `LOFT_*` variable is unset, lock format `studio` is read as
`loft`, and the library's `.studio-library.json` becomes `.loft-library.json` on the next sort.

## Designing live

`loft dev live` runs this checkout's shell and launcher on your own Plasma session;
`nix run .#dev -- --session NAME` runs them in a test session nobody sees. In both:

| You edit | What happens |
|---|---|
| QML (`src/**`) | hot reload on save — a "Reloaded" pill; open panels and the Settings page stay where they were |
| QML with an error | the error (file:line) is pinned on screen, the last good version keeps running; saving the fix reloads |
| a theme (`themes/*`, `loft theme apply`) | recolors everything live |
| launcher theme (`launcher/walker/themes/loft/*`) | next time the launcher opens |
| the CLI (`cli/loft/*`) | live — `loft` runs the checkout |
| Rust (`crates/*`) | `cargo build`; a test session's `target/debug` binaries shadow the packaged ones (restart it once) |
| Nix (`nix/*`, runtime deps) | start it again |

`Mod+Shift+R` (or `qs ipc call shell reload`) forces a reload.

## Themes

A theme is a pack (`manifest.json` + `theme.json`: palette + glass), rendered at runtime into
per-app fragments under `~/.local/state/loft/current/`. Format: [docs/THEME-FORMAT.md](docs/THEME-FORMAT.md).

```sh
loft theme list | current
loft theme apply latte                        # render (cached) → swap `current` → reload shell, kitty, Ghostty, GTK, Qt
loft theme render tokyonight ./out            # just render a pack's files
loft theme new mytheme --from latte           # scaffold in the library's Packs/ (else ~/.local/share/loft/themes)
loft theme browse [words…] | search WORDS | info NAME   # the themes index (loft-themes)
loft theme install NAME                       # from the index: Loft's packs and every importer theme
loft theme install ./pack | pack.tar.zst | https://…/repo.git [--subdir packs/x]
loft theme install cozytile:all               # importers convert upstream themes at install time
loft theme install qylock:pixel-sakura        #   (--list cozytile: / qylock: shows what's available)
loft theme export mytheme -o mytheme.tar.zst
loft theme remove mytheme
loft theme validate ./pack                    # against themes/schema.json
loft theme vibes [theme] [--json] [--dir ~/Pictures/Wallpapers]     # wallpapers + lock designs that fit
```

**Vibes.** A pack carries a collection of wallpapers (`wallpapers/`, `wallpaper.images`) and lock
designs (`locks`), plus curated links to other packs' (`vibes`, and groups in the
[themes index](https://github.com/Codys-Wright/loft-themes)). `loft theme vibes` lists
the theme's own, the curated ones, then every other installed pack's wallpapers and locks (and
loose images) ranked by color closeness (CIEDE2000 between palettes and between image swatches).
Settings → Appearance → Wallpaper / Lock Screen and the wallpaper picker (`wallpaper toggle`) show the same
set; choices, rotation and per-workspace wallpapers are remembered per theme.

**Wallpaper sets.** A wallpaper per display and per desktop, with **Auto** filling the
rest from the theme's vibe set in the same tone and colors (cropped around each image's subject),
and **sets** that assign images by display role (main, left, right, portrait, …) so they fit any
desk; theme packs ship them as `wallpaperSets` ([THEME-FORMAT.md](docs/THEME-FORMAT.md#wallpaper-sets)).
Settings → Appearance → Wallpaper → Displays & Workspaces, or:

```sh
loft wallpaper plan                           # every display + workspace: what it shows and why
loft wallpaper sets | set apply|save|delete NAME | shuffle | auto on|off
```

**Library.** `~/Documents/Loft` (`$LOFT_LIBRARY`; home-manager: `programs.loft.library`)
is one folder for everything: installed packs in `Packs/` (searched first; `install` and `new`
put packs there when the library exists) and your wallpapers in `Wallpapers/Topics/<Topic>/`.
`loft library sort` generates symlink views beside them, regenerated idempotently and never
touching real files or links it didn't make:

```
Wallpapers/Colors/<Red|Orange|Yellow|Green|Teal|Blue|Purple|Pink|Brown|Monochrome>/
Wallpapers/Tones/<Dark|Medium|Light>/
Wallpapers/Themes/<theme>/          # own + curated + the closest images (vibes score ≥ 0.6, top 24)
```

```sh
loft library sort [--json]                       # views + README.md + the index Settings → Appearance → Wallpaper reads
loft library add a.jpg b.png --topic "Studio Ghibli" [--move]
loft library status [--json]
```

Topic images also rank among `theme vibes` matches (and in the wallpaper picker); Settings →
Wallpaper → Library browses by Topic, Color (+ tone) and Theme. Thumbnails are cached in
`<state>/cache/thumbs`.

Point your apps at the rendered fragments once; `apply` keeps them current:

| App | Add to its config |
|---|---|
| kitty | `include ~/.local/state/loft/current/kitty.conf` |
| Ghostty | `config-file = ?~/.local/state/loft/current/ghostty.conf` |
| GTK 3/4 | `@import url("file:///home/you/.local/state/loft/current/gtk.css");` in `~/.config/gtk-{3,4}.0/gtk.css` |
| Spotify | `programs.loft.spotify.enable = true;` (below) |

`LOFT_HOOKS=none|all|shell,wallpapers,kitty,ghostty,gtk,qt,spotify` picks the reload hooks
(each runs only when its files changed; `loft theme apply --reload` runs them all). From a checkout,
`python3 cli/loft …` runs the same CLI (the dev shell has `jsonschema`), and
`nix flake check` runs the schema, unit and golden-render checks, plus the
Rust crates' tests and clippy (all of `nix/checks.nix`). CI runs it on every push to `main`, and
the fast checks and clippy on every PR ([.github/workflows/checks.yml](.github/workflows/checks.yml); the badge above).

### Spotify

Spotify follows the theme through [Spicetify](https://spicetify.app) with
spicetify-themes' **text** theme (the setup [Cozytile](https://github.com/Darkkal44/Cozytile)
uses), patched at runtime instead of at build time, so it can be recolored live:

```nix
programs.loft.spotify = {
  enable = true;                       # package = pkgs.spotify; spicetifyPackage = pkgs.spicetify-cli;
  extensions = [ ./adblock.js ];       # .js files (e.g. spicetify-nix's extension sources)
  # customApps = { marketplace = …; }; # default: the Marketplace
};
```

`loft spotify setup` (a user service at login, and the `spotify` launcher before it starts
Spotify) copies the Nix Spotify into `~/.local/share/loft/spotify/` — the binary and its
`Apps/` for real, the rest as symlinks into the store — rewrites the package's wrapper to run
the copy, and applies Spicetify there with its own config dir. A new Spotify from Nix is
re-copied and re-patched on the next login or launch (never while it runs). The `spotify`
command and desktop entry replace the plain one (same app id and icon).

Each theme gets a scheme: generated from its palette (`spicetify.ini`, scheme `loft`), or the
pack's own (`apps/spicetify.ini`: Cozytile packs bring theirs). `loft theme apply` rewrites
Spotify's `colors.css` and Loft's Spicetify extension swaps the colors in while it plays — no
restart. Settings → Appearance → Spotify: status, Re-apply, **Follow theme** (off keeps the
current colors or a text scheme: TokyoNight, Catppuccin, Gruvbox, RosePine, …).

```sh
loft spotify status [--json]                  # set up? version, pending update, scheme
loft spotify setup [--force] | reapply        # copy + patch when needed | spicetify apply again
loft spotify follow on|off                    # off: keep the current colors (scheme `pinned`)
loft spotify scheme TokyoNight | theme        # a text scheme, or follow the theme again
loft spotify run [-- ARGS]                    # what the launcher runs
loft spotify remove                           # delete the copy (not Spotify's own data)
```

## Lock screen and login screen

`Mod+Ctrl+Q` (Ctrl+Cmd+Q on a Mac) locks: Plasma's locker with Loft's design, a big clock
and a frosted card with the password field. The same design is the login screen, shipped as the
SDDM theme `loft` (`packages.loft-sddm-theme`). A theme pack can replace both with its own
`lock/Main.qml` ([docs/THEME-FORMAT-LOCK.md](docs/THEME-FORMAT-LOCK.md)) or ship several designs;
Settings → Appearance → Lock Screen picks one per theme (any installed pack's) and previews it.

```sh
nix run .#greeter-preview           # the login screen in SDDM's test mode (opens a window)
qs ipc --path <shell> call lock lock
```

When to dim, lock, turn the displays off and sleep is in Settings → Lock & Sleep (`loft idle`); KDE's
locker and PowerDevil carry it out ([docs/KWIN.md](docs/KWIN.md) §4.20). A theme's own design is code
in the process that takes your password, so it locks only once Settings → Lock Screen → **Use themes'
own designs** is on; **Preview** shows it without locking.

Using the login screen on NixOS (the module installs the theme, makes it SDDM's, and lets
active local `wheel` users copy their lock design to it without a password):

```nix
imports = [ loft.nixosModules.default ];
programs.loft.greeter.enable = true;
# programs.loft.greeter.group = "wheel";     # who may sync the login screen
# programs.loft.greeter.followLock = true;   # `loft theme apply` re-syncs it
```

Then show your lock design (and colors) on the login screen:

```sh
loft greeter sync          # = loft theme apply --greeter; `builtin` or a lock: ref picks another
loft greeter status        # what the login screen shows, who synced it
loft greeter reset         # back to the built-in design
loft greeter follow off    # stop re-syncing on every theme apply
LOFT_GREETER_PACK=/var/lib/loft/greeter nix run .#greeter-preview   # preview it (opens a window)
```

## Spotlight: a command bar

`Mod+Space` opens Spotlight (walker + elephant, `loft-launcher`). Plain queries find apps
(fuzzy, plus how often you open them; an empty query lists your recent ones), open windows,
commands, your script commands, answers and the web. Prefixes narrow it; `?` lists them all:

| Type | |
|---|---|
| `firefox`, `foot` | apps and open windows ("switch to") |
| `lock`, `shut down`, `restart`, `log out`, `sleep`, `empty trash` | ask first: the query becomes "Shut Down?" with one row, Enter runs it, Esc cancels. Sleep warns on NVIDIA machines (they may not wake) |
| `dnd`, `caffeine`, `turn off displays` | Do Not Disturb, Keep Awake, displays off |
| `settings wifi`, `wallpaper settings`, `keybinds` | every Settings page and Control Center module |
| `themes`, `quick panel`, `port manager`, `flake updates`, `cleaner`, `system monitor` | Loft's panels and Utilities |
| `maximize`, `fullscreen`, `center`, `overview`, `close window` | window commands, on the active window |
| `5 km to mi`, `72f to c`, `1 GiB in MB`, `15% of 80`, `2^10` | the calculator: Enter copies the answer, Ctrl+Enter just the number |
| `100 usd in eur`, `$20 to ¥` | currencies (rates: below) |
| `3pm PT in Berlin`, `9:30 tokyo to london`, `time in Sydney` | time zones |
| `generate password 32`, `copy wifi ip`, `dark mode` | script commands, with their arguments after the title |
| `=` `!` `/` `:` `.` `$` `>` `+` `;` | calculator, web, files (with image / text / PDF previews), clipboard, emoji, windows, shell command, todo, providers |

### Calculator

Math, units and currencies are libqalculate's (`qalc`, with its own config dir so your qalc
settings stay yours); the query is normalized first ("in", "as", "→" mean "to"; `72f` is °F;
one target unit, no "3 mi + 188 yd"), and anything qalc only half understood ("5 apples") is
dropped instead of shown as unit soup. Time zones are the provider's own: city names from the
tz database, abbreviations (PT, ET, CET, IST, JST, …) and UTC offsets. Currency rates are the
ones qalc has; Settings → Spotlight → *Update currency rates daily* lets it download fresh ones
(once a day, nothing otherwise). `launcher/elephant-calculator`; it replaces elephant's `calc`,
which downloads rates at every start.

### Script commands

Raycast's script commands: executable files with metadata comments, in
`~/.local/share/loft/scripts` (yours) and `launcher/scripts` (built in: Toggle Dark Mode,
Restart Shell, Copy Wi-Fi IP, Flake Update Summary, Generate Password). A user script with a
built-in's file name replaces it.

```bash
#!/usr/bin/env bash
# @raycast.schemaVersion 1
# @raycast.title Generate Password
# @raycast.mode compact            # silent | compact | fullOutput
# @raycast.icon 🔑                 # emoji, icon name or image path
# @raycast.packageName Utilities
# @raycast.argument1 { "type": "text", "placeholder": "length", "optional": true }
# @raycast.needsConfirmation false
# @keyword password, random        # Loft: more names to type
```

Raycast's community scripts work as they are. Type the title; arguments follow it
(`generate password 32`) or Enter/Tab on a script that needs some types the title for you.
`silent` shows a banner only when the script prints something, `compact` its last line,
`fullOutput` every line in Spotlight (Enter copies one). Failures show the last line as a
banner. Ctrl+E edits a script, Ctrl+R shows its folder. Settings → Spotlight lists them with a
switch each (`scripts.disabled` in `spotlight.json`), New Script (a template in your folder)
and Open Folder. `launcher/elephant-commands`.

### !bangs and Quicklinks

| Type | |
|---|---|
| `!` | every DuckDuckGo bang (13,574, from [unduck](https://github.com/T3-Content/unduck)): your quicklinks and favorites first, then the most used |
| `!nixpk`, `!youtube`, `!yout` | fuzzy on the trigger, the name, the domain and the category; one row per site, with its favicon |
| Enter or Tab on a bang | the sub-search: the query becomes `!nixpkgs ` and the row says "Search NixOS Packages". Type, Enter opens the results in your browser. Backspace on the empty term leaves |
| `!yt lofi` | searches right away (a space after an exact trigger is the scope too) |
| `yt` | a quicklink keyword: the top result. Enter scopes to it, `yt lofi` searches directly, `gm` opens Gmail |
| `github.com` | Open https://github.com |
| anything else | the last row searches the default engine |

Ctrl+Enter opens a bang's site; Ctrl+K in a scope creates a quicklink for it. Settings →
Spotlight edits the default engine (Google, DuckDuckGo, Brave, Kagi, Bing, Startpage, Ecosia
or any bang), the favorite bangs and the quicklinks: a keyword, then a `!bang` or your own
URL with `%TERM%` (without it, the link just opens the page). Add one from a bang search,
reorder, test. They live in `<state>/spotlight.json`, seeded from
`launcher/spotlight-defaults.json`, and apply on the next keystroke.

How: elephant providers in Go — `launcher/elephant-bangs`, `elephant-calculator` and
`elephant-commands`, built inside elephant's own derivation as `loft-elephant` (Go plugins
only load into the exact binary they were built with; their Go tests run in that build). The
bangs one ranks the bangs (~3 ms for all of them per keystroke) and answers plain queries
with the quicklinks, URLs and the default engine. Scoping (and the confirmations, script
arguments and `?` help rows) needs walker to let a provider set its query:
`launcher/walker-set-query.patch` (`loft-walker`). The bang list is unduck's `src/bang.ts` at a pinned rev (`loft-bangs` in `nix/packages.nix`: bump `rev` and `hash`
to refresh), converted by `launcher/bangs.py`, which also fixes the NixOS search URLs and adds
`!nixopts`, `!hmopts`, `!noogle` and `!kagi`.

## iPhone

Messages, calls and notifications from an iPhone, over Bluetooth through
[tether](https://github.com/zackb/tether)'s `tetherd`. There is no Mac or Apple ID.

- A **Messages** panel: from Spotlight, the Control Center or a banner's Reply.
- **Island banners** for new messages, with Reply.
- An **incoming-call** live activity with Answer / Decline, and a call timer with Hang Up.
- The phone's **app notifications**, tagged "· iPhone".
- An **iPhone** Control Center tile showing battery and unread messages.

Enable the daemon with `programs.loft.phone.enable = true;`. The system side also needs BlueZ
`Experimental = true` and the hands-free class unit. Pair once with `tether bt pair`, then turn on
Settings → General → Features → iPhone (it's off by default). The pairing guide is in Settings → Phone, and
the details are in [docs/PHONE.md](docs/PHONE.md).

## Dock

Rest the pointer on a running app (or click it, if you prefer: Settings → Desktop & Dock → Dock → Window
previews) and its windows appear above the icon as Liquid Glass cards: click one to focus it on
whatever desktop or display it's on (a hidden one comes back), × to close it, right-click or ⋯
to move it to another desktop or display or hide it. The
pictures are stills from KWin, minimized windows included.

Right-click (or Ctrl-click, or long-press) an app: its windows, recent files, New Window and the
app's actions, Options ▸ (Keep in Dock, Open at Login, Show in Files, Assign To, Move to Desktop /
Display), Hide, Quit (hold Alt: Force Quit). Downloads sits left of the Trash as a stack (fan,
grid or list; drag files out), any folder can be added in Settings → Desktop & Dock → Dock, and recent apps get
their own section. Each display has its own dock: position, and auto-hide never / always / when
windows are open. The helpers behind it are `loft dock …` (JSON for the shell):

```sh
loft dock recents | folder xdg:DOWNLOAD --sort added | trash [--empty]
loft dock autostart list | set ID on|off | run --once KEY
loft dock open ID FILE… | show PATH|ID | apps [ID…]
```

## Clipboard, snippets, shelf, scratchpad

| | |
|---|---|
| `Mod+Shift+V` | clipboard history: search, text/image previews, pins, Enter pastes into the focused app |
| `Mod+Shift+Alt+V` | paste as plain text |
| `Mod+Shift+Period` | snippet picker (edit snippets in Settings → Keyboard & Mouse → Snippets) |
| `Mod+Shift+N` | scratchpad: tabbed, autosaved Markdown notes |
| `Mod+Ctrl+V` (⌃⌘V) | Quick panel: your favorite tools, the latest clipboard entries and snippets, at the pointer (Settings → Desktop & Dock → Quick Panel) |

The shell records the clipboard itself (`wl-paste --watch cliphist store`, into cliphist's
usual db — turn it off in Settings → Clipboard & Files if you already run a recorder).
Pasting and snippets send keys through KWin (`loft-kwin key`, `loft-kwin type`), so they go to whatever window has keyboard
focus (Ctrl+V; Ctrl+Shift+V for terminals, matched by app id). Pins, snippets, the shelf
and notes live under `<state>/` (`clipboard/`, `snippets.json`, `shelf.json`,
`scratchpad.json`). The Shelf slides out when you drag something to the middle of the
right screen edge (Wayland only reports a drag to the surface under the pointer, so a thin
strip there is the sensor) or with `qs ipc … call shelf toggle`. IPC targets: `clipboard`
(toggle, pastePlain, clear, cleanUrl, wipe, settings), `snippets`, `shelf`, `scratchpad`.

## Menu bar: app menu and global menu

Click the focused app's bold name (or Mod+F10) for its app menu: About, New Window and
the `.desktop` file's actions, Move to Workspace / Display, Full Screen, Center,
Hide (minimizes the app's windows until Show All), Close and Quit. The app's own menus (File, Edit, View …) follow it in the bar; menus
take the keyboard (arrows, Enter, Esc, type to select) and hovering across titles
switches between them. Settings → Menu Bar.

The global menu comes from `loft-appmenu` (`crates/loft-appmenu`), which the shell
runs. It owns `com.canonical.AppMenu.Registrar`, so Qt/KDE apps started afterwards move
their menubar into the bar; it never takes the name from another registrar (Plasma's),
and finds menus by introspection then. GTK apps with a GtkApplication menubar show
theirs too (their in-window menubar stays); Electron does under XWayland when
libdbusmenu-glib is loadable. GTK4/libadwaita apps, Firefox and Wayland Electron have
no exported menubar.

```sh
printf '{"cmd":"focus","pid":%s}\n' "$(pidof kate)" | loft-appmenu     # → {"menu":{…}}
```

## Settings KDE carries out

Loft's Settings own these choices; KDE does the work ([docs/KWIN.md](docs/KWIN.md)):

| Settings | Carried out by |
|---|---|
| Displays | KScreen (§4.11) |
| Keyboard & Mouse | `kxkbrc` and KWin's input devices (§4.12) |
| Keyboard & Mouse → Keyboard Shortcuts | kglobalaccel, through a KWin script Loft writes (§4.5) |
| Spaces & Windows → Layout & Motion | KWin's animation speed and effects (§4.21) |
| Spaces & Windows → Window Rules, `loft windows rule` | Loft's KWin bridge, as windows open (§4.17) |
| Lock & Sleep | kscreenlocker and PowerDevil (§4.20) |

**Keyboard Shortcuts** lists Loft's shortcuts and edits them like macOS: click to record, replace on
conflict, turn off, add custom ones (a Loft action or a command), restore one or all. Its **Apps to
Leave Alone** tab pauses Loft's window shortcuts in games / VMs / remote desktops, and turns the
keyboard layer off in them. `loft-config` (`crates/loft-config`) stores them and the window rules
under `<state>/overrides/`; Spaces are documents in the library (`Spaces/`).

**Keyboard layer** (`programs.loft.keyboard.enable`): the macOS-style remaps — Super = ⌘,
Esc / Caps Lock hold = the window-manager key (Meta + the next key), ⌥ word navigation, per-app extras for
terminals, browsers, file managers and editors — are Loft's (`cli/loft/keymap/mac.json`),
run by xremap (`loft-keys.service`). Nix seeds them; `loft keys` changes them at runtime,
and xremap reloads. **Settings → Keyboard & Mouse → Keyboard Remaps** does the same by hand (groups, per-app
rules, own remaps):

```sh
loft keys show                                   # groups, app classes, per-app rules
loft keys app dev.cody.term --like terminals     # an app Loft doesn't know is a terminal
loft keys app REAPER --off cmd --remap Super_L-s=Ctrl-s   # fix one app, keep the rest
loft keys app steam --leave-alone                # no remaps at all in it
loft keys group symbols on                       # a whole group, every app
```

```sh
loft-kwin displays                        # displays, modes, identities, as KWin has them
loft-config binds                         # Loft's shortcuts, with your changes
loft windows rule org.kde.kate open-on-output=right open-maximized=on
loft windows list                         # glass, apps kept opaque, per-app rules
```

What works and what's next: [docs/FEATURES.md](docs/FEATURES.md) and [docs/PLAN.md](docs/PLAN.md). Themes: [loft-themes](https://github.com/Codys-Wright/loft-themes). Credits: [CREDITS.md](CREDITS.md).
