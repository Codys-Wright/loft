---
name: loft
description: Configure the Loft desktop (KDE Plasma / KWin + Quickshell) and write window rules — send an app to a KDE Activity, desktop or display, open it fullscreen / maximized / at a size — and fix keyboard remaps per app (macOS-style keys via xremap). Use when asked to change Loft settings, its theme or shortcuts, how an app's windows open, or when an app's keyboard shortcuts misbehave, including apps being developed that should always land somewhere specific.
---

# Configuring Loft and writing window rules

Loft is a macOS-style shell in a KDE Plasma session: KWin manages the windows, Loft's
shell (Quickshell) replaces plasmashell. Most of what a user changes is runtime state
that the `loft` CLI and the Settings app edit; a few install-time choices are Nix
options. Spaces are KDE Activities, workspaces are KWin's virtual desktops.

## Rules first

- **Live desktop vs. test session.** Without `--dev`, every `loft …` command
  changes the user's running desktop. That is right when the user asked for
  the change. To try something first, use a test session (end of this file),
  and point commands at it with `LOFT_SESSION=NAME loft --dev …`.
- **`loft-kwin` is a daemon, and the running shell already has one.** Started with no
  arguments, or with a word it doesn't know, it becomes a second daemon and takes the
  windows away from the shell. Use only `loft-kwin state` (reads) and, when the user asked
  for the action, `loft-kwin send JSON`.
- **Never `loft windows reset` without an app id** (it drops every rule and
  the glass settings). `loft theme reset` is just as broad.
- **Don't edit Loft's state by hand**: `$LOFT_STATE_DIR/overrides/*.json`,
  `$LOFT_STATE_DIR/current/*`. Change the source (CLI, Settings, Nix) and let Loft write.
- Window rules act when a window **opens**. After adding one, reopen the app
  or move its open windows (below).

## Where configuration lives

| Layer | Where | Changed with | Takes effect |
|---|---|---|---|
| Install-time (Nix) | `programs.loft.*` in the user's home-manager config (find it: `grep -rn "programs.loft" <their nix config>`) | edit + rebuild (`home-manager switch` / `nixos-rebuild`; on Cody's fleet `just switch` in `~/.flake`) | after the switch |
| Runtime state | `$LOFT_STATE_DIR` (default `~/.local/state/loft`) | `loft …` CLI, Settings app | immediately |
| Shortcuts, window rules, space order | `$LOFT_STATE_DIR/overrides/desktop.json` | Settings, `loft windows …` | immediately |
| Themes / library | `$LOFT_LIBRARY` (default `~/Documents/Loft`) | `loft theme …`, `loft library …` | on apply |
| Displays, pointer, keyboard layout | KDE's own config | Settings → Displays / Keyboard & Mouse, or KDE's System Settings | immediately |

An install from before Loft moved to KDE has `overrides/niri.json`. The first
`loft-config` run copies what still applies into `desktop.json` and leaves the old file
alone; after that nothing reads it.

### The `loft` CLI (runtime)

`loft --help` lists everything; every subcommand has `--help`. The useful ones:

```sh
loft theme list | current | apply NAME | state      # themes; facets: loft colors|material|motion|shape|typography|icons|wallpapers|lock|launcher|sounds …
loft appearance …                                   # Transparency / Blur dials
loft windows list                                   # kept-opaque apps + per-app rules + glass
loft windows rule APP-ID [FIELD=VALUE…]             # per-app window rule (below)
loft open … -- COMMAND                              # start one app somewhere specific (below)
loft keys show | app APP … | group ID on|off        # the keyboard layer (macOS remaps via xremap), per-app fixes
loft wallpaper … · loft dock … · loft doctor perf
```

`loft windows` is `loft-config windows`; `loft-config binds` lists the desktop's
shortcuts. For machine-readable output add `--json` (`loft windows --json list`,
`loft-config --json binds`).

### Nix options (install-time)

`programs.loft` (Loft's home-manager module, `nix/modules/home.nix` in the
Loft repo, plus `spotify.nix`; the NixOS module is `nixosModules.default`):

```nix
programs.loft = {
  enable = true;                        # a "Loft" entry on the login screen (needs the NixOS module too)
  theme = "default";                    # first theme; the user's choice later wins
  features = [ "spaces" "-island" ];    # defaults for Settings → Features
  windowRules."org.kde.kwrite".open-on-activity = "Coding";   # window rules (below)
  workspaceIcons = { music = "󰝚"; scratch = ""; };  # bar icons per desktop name ("" = a dot)
  idle.lockAfter = 300; idle.screenOffAfter = 600;   # null = never
  qt.enable = true;                     # Dolphin etc. in the Loft look
  phone.enable = true;                  # iPhone via tether
  keyboard.enable = true;               # macOS-style remaps (xremap); seed: keyboard.{groups,apps,classes,remap}
  library = "~/Documents/Loft";
};
```

Read the module for the full list and descriptions. Runtime choices (Settings,
CLI) override Nix defaults where both exist.

**Workspace icons** (the bar's per-desktop cells, Spaces off): a named desktop
shows an icon guessed from its name (`src/services/wsicons.js`:
music, code, notes, comms, gaming …). To set one: Settings → Menu Bar →
Workspace Icons → Change (Nerd Font glyph or emoji; Reset returns to the
default), or by default for every machine with `programs.loft.workspaceIcons`.
Settings choices live in `$LOFT_STATE_DIR/overrides/shell.json` →
`menubar.workspaceIconMap` (lowercase name → icon) and win over Nix;
`menubar.workspaceIcons: false` turns them off (plain dots).

## Window rules

### 1. Find the app id

```sh
loft-kwin state | jq -r '.windows[] | "\(.app_id)\t\(.title)\t ws=\(.workspace_id)"'
```

- Wayland apps: the `app_id` the toolkit sets (GTK: the GtkApplication id;
  Qt: `QGuiApplication::setDesktopFileName`; most others: the app/desktop id).
  **When developing an app, give it a stable, unique app id** (e.g.
  `dev.cody.myapp`) so a rule can target it and nothing else.
- X11 apps (through Xwayland): the app id comes from the WM_CLASS.

### 2. Find the target

```sh
loft-kwin state | jq -r '.workspaces[] | "\(.output)\tdesktop=\(.idx)\tname=\(.name)"'
loft-kwin state | jq '.outputs'
```

Activities go by name (Settings → Spaces lists them). For a display prefer a **role**
(`main`, `left`, `right`, `left-2`, `portrait`, `display-2` …), resolved on the live
layout, so the rule follows the display when connectors change. A connector (`DP-4`) or
`"Make Model Serial"` works too.

### 3. Write the rule — `loft windows rule`

```sh
loft windows rule dev.cody.myapp open-on-activity=Coding open-on-desktop=2
loft windows rule org.kde.kwrite open-on-output=right open-fullscreen=true follow=false
loft windows rule agents match-app-id='^com\.mitchellh\.ghostty$' match-title='^claude' open-on-activity=Coding open-size=1200x800
loft windows rule dev.cody.myapp open-on-desktop=    # FIELD= drops one field
loft windows rule dev.cody.myapp                     # show the rule
loft windows reset dev.cody.myapp                    # drop the whole rule
```

It is saved in `desktop.json` (`window-rules`) and shows up in Settings → Window Rules.
It matches the app id **exactly** unless `match-app-id` is set. Loft's KWin script applies
it as windows open, and when an app sets its title late. Nothing is written to KDE's
`kwinrulesrc`, and the rules stop when Loft's shell stops (docs/KWIN.md §4.17).

| Field | Values |
|---|---|
| `open-on-activity` | a KDE Activity by name (case, spaces, `-` ignored) |
| `open-on-desktop` | desktop number (1 = first) or name |
| `open-on-workspace` | a desktop by name, from older rules; `open-on-desktop` wins |
| `open-on-output` | display role, connector or "Make Model Serial" |
| `open-maximized` / `open-fullscreen` | true/false |
| `open-size` | `1200x800` or `60%x80%` (of the display) |
| `open-position` | `center` · `left` / `right` (that half) · `X,Y` |
| `keep-above` | true/false |
| `follow` | true: switch to it when it opens · false (default): it lands there, you stay |
| `glass` | `opaque` (never faded) · `custom` (its own `opacity`) · `native` (the app draws its own see-through background) |
| `opacity` / `opacity-unfocused` | 0–1, with `glass=custom` |
| `block-out-from` | `screencast` or `screen-capture`: hidden from screenshots and recordings (KWin has one switch, so both mean both) |
| `match-app-id` | regex replacing the exact key match (the key is then just the rule's name) |
| `match-title` / `exclude-title` / `exclude-app-id` | regexes |

Booleans also accept on/off/yes/no.

**See-through windows** are off until the user turns them on: `loft windows glass on`
(Settings → Window Rules → Translucent Windows). `loft windows opaque add APP-ID` keeps an app
out of it; `glass=custom` fades one app even with the switch off. KWin fades the whole window,
text included, and blurs only behind apps that ask for it, so what is behind shows through
sharp. Full screen windows stay opaque, and Reduce Transparency turns all of it off
(docs/KWIN.md §4.23).

**Saved, but without effect on KWin:** `blur` and `square-corners`. Tell the user this
instead of promising blur behind a window.

**Gone:** `open-floating` and `default-column-width`. KWin windows always float; use
`open-size` and `open-position`. Old files and Nix configs that still have them load
without an error.

**Declarative / every machine:** the same records under `programs.loft.windowRules`:

```nix
programs.loft.windowRules."org.kde.kwrite" = {
  open-on-activity = "Coding"; open-on-desktop = 2;
  open-on-output = "right"; open-fullscreen = true;
};
```

They go to `~/.config/loft/window-rules.json`, merged under the runtime rules, field by field.

A property Loft lacks (minimum size, no title bar, …) is a job for KDE's own window
rules: System Settings → Window Management → Window Rules.

### 4. One launch, not every window of an app — `loft open`

Agent terminals and dev sessions share an app id (every one is a ghostty / kitty /
konsole), so a rule can't tell them apart. Start them with `loft open`: the windows
of **that process tree** go where you say, the rest of the app's windows open as usual.

```sh
loft open --activity Coding --desktop 2 --monitor right --size 1200x800 -- konsole
loft open --activity Coding --monitor main --fullscreen --follow -- ghostty -e claude
```

It places every new window of the process (and its children) for `--ttl` seconds (30),
`--count N` to stop earlier; `--app-id REGEX` (default: ends in the command's name)
catches an app that hands its window to an instance already running. It fails with
the reason (and starts nothing) when Loft's shell isn't running or the Activity /
desktop / display doesn't exist. MCP: the `open` tool.

### 5. Windows that are already open

Use the MCP tools (`move_window_to_workspace`, `move_window_to_monitor`), or the window
menu for a person (right-click the title bar). A rule doesn't move them.

## Keyboard: when an app's keys misbehave

Loft's keyboard layer remaps keys macOS-style before apps see them: Super = ⌘
(⌘C → Ctrl+C, in terminals ⌘C → Ctrl+Shift+C), Esc / Caps Lock hold = the
window-manager key (Meta), ⌥/⌘ + arrows for word / line navigation, extras for
browsers, file managers and editors. Loft owns the keymap
(`cli/loft/keymap/mac.json`), xremap runs it (`loft-keys.service`, on with
`programs.loft.keyboard.enable`). Remaps are per **app id**, so a
misbehaving app is nearly always "Loft guesses the wrong kind of app" or "one
group fights the app's own shortcuts".

```sh
loft keys app APP-ID            # which groups reach the app (✓) and why not (·) — start here
loft keys show                  # every group (on/off), the app classes, per-app rules
```

The same is in Settings → Keyboard Remaps (for a person; the dock's Window Rules ▸
Keyboard Remaps… opens it on an app). Fix the one app, not the whole layer:

| Symptom | Fix |
|---|---|
| a terminal Loft doesn't know: ⌘C sends Ctrl+C (kills the job), ⌘V doesn't paste | `loft keys app APP --like terminals` (same for `browsers`, `fileManagers`, `codeEditors`, `jetbrains`) |
| one group clashes with the app (e.g. ⌥← / ⌘← navigation in a DAW or game) | `loft keys app APP --off text-editing` (`--on` undoes) |
| the app needs one key sent differently | `loft keys app APP --remap Super_L-k=Ctrl-k` (`--unmap Super_L-k` drops it); a per-app remap wins over every group |
| the app should get raw keys (game, VM, remote desktop) | `loft keys app APP --leave-alone` (also pauses Loft's window shortcuts there; `--no-leave-alone` undoes) |
| a group should change everywhere | `loft keys group ID on\|off\|default` |

Key names are xremap's: evdev names without `KEY_` (`a`, `Esc`, `CapsLock`,
`LeftBrace`, `F13`, `BTN_LEFT`), modifiers `Shift`, `Ctrl`/`C`, `Alt`/`M`,
`Super`/`Win`, optionally `_L`/`_R`, joined with `-` (`Super_L-Shift-t`). A
comma-separated TO is a sequence. Every change is checked before it's saved
(an unknown key or class is refused with the reason) and xremap reloads by
itself; the change is live, no restart. It applies to the focused app as soon
as xremap sees the focus, so test by switching to the app and pressing the key.

Runtime changes live in `$LOFT_STATE_DIR/overrides/keymap.json` (don't edit
it or `xremap/config.json` by hand). For a fix every machine should get, use
the Nix seed instead (`programs.loft.keyboard.apps."APP".like = [ "terminals" ];`,
`.groups`, `.classes`, `.remap`, `.extraGroups`); runtime still wins over it.
The desktop's own shortcuts (Meta+…) aren't remaps: Loft registers them with KDE. See
them with `loft-config binds`, change them in Settings → Keyboard Shortcuts.

## `loft mcp` — the desktop as MCP tools for an agent

`loft mcp` is a Model Context Protocol server on stdin/stdout (JSON-RPC 2.0,
one message per line, protocol `2025-06-18`). An agent that runs elsewhere
(Hermes) reaches it over SSH: a forced-command launcher on the desktop machine
exports the user's session environment (`systemctl --user show-environment`:
`WAYLAND_DISPLAY`, `DISPLAY`, `XDG_RUNTIME_DIR`, `DBUS_SESSION_BUS_ADDRESS`) and execs
`loft mcp`. Without `WAYLAND_DISPLAY`, or when Loft's shell isn't running, the desktop
tools answer `isError` with the reason. Logs (one line per call) go to stderr.
`loft mcp --list-tools` prints the list.

| Tool | Does |
|---|---|
| `list_windows` (`app_id`?) · `focused_window` | id, app_id, title, workspace, output, focused, size, `rect` |
| `list_workspaces` · `list_outputs` | workspaces per output (idx, name, active, window count); displays (connector, identity, logical position, size and scale) |
| `focus_window` · `close_window` · `center_window` | by window id (close = the app's close request, not a kill) |
| `move_window_to_workspace` (`workspace` index or name, `focus`?) · `move_window_to_monitor` | |
| `fullscreen_window` · `maximize_window` | toggle |
| `focus_workspace` · `focus_output` · `toggle_overview` (`state` toggle/open/close) | |
| `launch` (`command` argv) · `spotlight_open` | start a program in the session; open Spotlight |
| `open` (`command`, `activity`, `desktop`, `monitor`, `placement` fullscreen/maximized, `size`, `position`, `keep_above`, `follow`, `app_id`, `count`, `ttl`, `cwd`) | `loft open` (§4): start it and place that process tree's windows |
| `screenshot_output` (`output`?, `max_width`) · `screenshot_window` (`id`, `max_width`) | PNG image content (default ≤ 1920 px wide) + JSON with the logical region; a window is captured by KWin with its title bar, on screen or not |
| `loft_windows_list` · `loft_windows_rule` (`app_id`, `fields`) | `loft windows …` (fields as in the table above; `null` drops one) |
| `loft_theme_list` · `loft_theme_apply` (`name`, `mode`?) | `loft theme …` |
| `loft_appearance_get` · `loft_appearance_set` (transparency, blur, terminals, gtk) | `loft appearance …` |
| `loft_keys_show` · `loft_keys_app` (`app_id`, `like`/`unlike`/`off`/`on` lists, `remap` {from: to\|null}, `leave_alone`, `reset`) · `loft_keys_group` (`id`, `state`) | `loft keys …` (the keyboard layer; `loft_keys_app` with only `app_id` explains what reaches the app) |
| `shell_ipc_list` · `shell_ipc_call` (`target`, `function`, `args`) | the shell's Quickshell IPC (island, controlcenter, settings, mixer, monitor, wallpaper, timers …), only what `SHELL_ALLOW` in `cli/loft/mcptools.py` lists; arguments are checked against `quickshell ipc show` |

Not exposed on purpose: power, log out, lock, killing processes, the phone,
the clipboard, capture / recording / camera, live audio routing, and `enter`
in the bar menus. To add a shell function, add it to `SHELL_ALLOW` (the unit
test checks it exists in `src/`).

Testing: `tests/test_mcp.py` runs in `nix flake check` (framing, validation,
a fake `loft-kwin`). Against a test session, never the live desktop:
`python3 tests/mcp_session.py NAME -- $(nix build --no-link --print-out-paths .#loft)/bin/loft`
runs `LOFT_SESSION=NAME loft --dev mcp` and exercises the tools.

## Trying it in a test session

```sh
nix run .#safe -- nix run .#dev -- --session NAME "$PWD" &   # in a Loft checkout: headless KWin, isolated state
until [ -f "$XDG_RUNTIME_DIR/loft-dev-NAME/session.env" ]; do sleep 0.2; done; sleep 10
nix run .#safe -- bash                                        # the rest in here: it can't reach the live desktop
LOFT_SESSION=NAME loft --dev windows rule org.kde.kwrite open-maximized=true
loft-input -s NAME spawn kwrite
loft-shot -s NAME --max 1200 --out /tmp/NAME.png      # look at where it opened
nix run .#dev -- --stop NAME
```

The `loft-drive` skill covers screenshots and input in test sessions.
