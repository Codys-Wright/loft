# Testing the desktop: sessions you can see and drive

Loft ships three tools for testing the desktop by looking at it and using it,
whether you're an agent or a person.

> **Test in KDE sessions** (`--compositor kwin`, [below](#kde-sessions---compositor-kwin)): Loft
> runs on KDE Plasma only since 2026-11-18. Without the flag `loft-dev` still starts the legacy niri
> session; the niri-specific parts here (niri keybinds, `--window` / `--layer` shots) apply to it only.

| Tool | What it does |
|---|---|
| `loft-dev --session NAME` (or `loft dev …`) | starts an isolated test session: the whole desktop (niri + the shell from a checkout) on an offscreen output |
| `loft-shot --session NAME …` | screenshots it — whole session, an output, a region, a window — with zoom, a coordinate grid and crosshair marks |
| `loft-input --session NAME …` | drives it with a virtual mouse and keyboard: move, click, drag, scroll, type, key combos, niri keybinds |

All three are in the dev shell's flake: `nix run .#dev -- …`, `nix run .#shot -- …`,
`nix run .#input -- …`. Inside a session (its terminals, scripts it spawns) `loft-input`
and `loft-shot` are on PATH and pick that session by themselves.

## Rules

- **Never drive the live desktop unless the person explicitly asked you to.** `loft-input`
  refuses to without `--live`. Screenshots of the live desktop (`loft-shot --live`) are
  read-only and harmless.
- **Use your own session name** (e.g. your task: `dock`, `extras-2`). A session only ever
  replaces *itself*; two agents with different names never touch each other's session.
- **Kill only what you started.** Stop your session with `loft-dev --stop NAME`. Never
  `pkill`/`pkill -f` by pattern: it has killed the calling shell before, and it can hit
  other agents' sessions or the live desktop.
- A test session shares `$HOME` with the real desktop. Apps you start in it see the real
  config and files, and so do the shell's settings that live outside the session's state dir.
  Prefer throwaway files in your scratch dir. For GTK apps that restore their last session,
  pass flags that skip it (e.g. `gnome-text-editor --standalone FILE`). Don't open the user's
  documents. The Utilities window's Cleaner and Media Tools recents list and delete in `$HOME`:
  start the session with `LOFT_TEST_HOME=<scratch tree>` exported and they use that instead
  (the Cleaner shows a "Test home" banner, and its schedule skips systemctl).
- The **system** D-Bus is shared. Control Center tiles for Ethernet, Bluetooth and Power Mode
  act on the real machine, so don't toggle them. The session bus, the runtime dir and audio are
  private (see below).

## Sessions

```sh
loft-dev --session NAME [--size 1600x1000] [CHECKOUT]     # start (blocks; run it in the background)
loft-dev --list                                            # sessions, mode, size, display
loft-dev --stop NAME                                       # stop yours
```

A named session is, by default:

- **headless**: niri runs fullscreen inside a headless wlroots compositor (sway) whose single
  output is exactly `--size` (default 1600x1000). **It renders on the GPU by default**: the
  host uses gles2 on a render node (`LOFT_DEV_RENDER_NODE`, default the first
  `/dev/dri/renderD*`) and niri and the shell use that GPU's EGL. It never appears on a
  monitor, causes no modesets on the host, and works while the desktop is locked. Its
  screenshots always have the same size.
  - `--software` renders on the CPU instead (pixman host, Mesa llvmpipe), capped so an idle
    session costs little: `LP_NUM_THREADS=4` (unless you set it) and 30 frames per second
    (`LOFT_DEV_FPS`). Without the caps llvmpipe starts one thread per core and repaints at
    60 Hz: about 4.5 cores per idle session on a 32-core machine, enough to freeze the
    desktop of whoever owns the machine.
  - With no usable render node (none in `/dev/dri`, not openable by you), or if the host or
    niri fails to start on the GPU, `loft-dev` says so and starts the same session with
    `--software` by itself. `--gpu` turns that off: the GPU or an error.
  - Idle CPU of one session (1600x1000, default theme, 30–60 s after start, 40 s windows, RTX
    4080 on a 32-core machine, cores busy summed over the session's processes):

    | session | cores |
    |---|---|
    | niri, software, uncapped (the old default) | 4.4 – 4.7 (niri 3.3, shell 1.0) |
    | niri, GPU (the default) | 0.3 |
    | niri, `--software` (4 threads, 30 fps) | 2.2 |
    | niri, `--software`, `LOFT_DEV_FPS=10` | 1.2 |
    | niri, `--outputs` with two outputs (software; old / new) | 0.27 / 0.38 |
    | `--compositor kwin --shell loft` (in the sway host) | 0.17 (1.4 while starting) |
- **isolated**:
  - its own D-Bus session bus, with service activation off, so the launcher (walker), the
    notification server and the global-menu registrar never meet the live desktop's;
  - its own `XDG_RUNTIME_DIR` (`$XDG_RUNTIME_DIR/loft-dev-NAME/run`), so the Wayland and
    IPC sockets, elephant and the clipboard cache are separate;
  - its own cliphist db and state dir (theme, niri overrides);
  - its own launcher caches (`XDG_CACHE_HOME` for elephant/walker: files index, history,
    favicons) and script-commands folder, and Spotlight's Lock / Log Out / Restart / Shut
    Down / Sleep / Empty Trash are only logged to `<state>/launcher-dryrun.log`, never run.
  - the shell's Eject (Drives.qml) only logs its `udisksctl unmount / lock / power-off` and
    `eject` calls to `<state>/eject-dryrun.log`. To give it drives to list, put an `lsblk`
    shim that prints a fixed `lsblk -J` tree in `<state>/bin` (it's first on the session's
    PATH; create the dir before starting the session), then `quickshell ipc … call drives refresh`.
- **silent**: no audio server, so dragging the volume slider can't change the real volume.
  `--share-audio` links the host's PipeWire in, but only do that when the test is about audio.
- **no screen capture with `--software` or `--outputs`**: niri runs on a software renderer
  there, so it offers dmabuf only at v3, and Quickshell's ScreencopyView would end the shell
  with a protocol error (it always asks for v4 feedback). The switcher and the dock preview
  check first (`loft dock capture`) and show icons. Default (GPU) sessions have niri-loft's
  toplevel export and dmabuf v5, so window thumbnails work. To test the stock-niri crop fallback without a GPU, start the shell
  with `LOFT_DEV_PREVIEW_STILL=<a loft-shot PNG of the session>` in its environment: that
  still stands in for the display capture.

### Several monitors: `--outputs`

```sh
loft-dev --session spaces --outputs 1440x2560,5120x1440,2560x1440 "$PWD"   # left to right
loft-dev --session walls --outputs 5120x1440+1440+0,1440x2560+0+0          # with positions
```

niri's nested (winit) backend only ever has one output, so `--outputs` runs niri on
**virtual outputs** instead: its own headless backend (made usable at runtime by
`nix/dev/niri-headless-outputs.patch`, the `loft-niri-headless` package), with no host
compositor at all. Each entry becomes `headless-1`, `headless-2`, … in that order, placed left
to right unless `+X+Y` gives a position. Their identities are `niri headless 1`, … (so roles
and `open-on-output` by identity work). Frames are paced at `LOFT_DEV_FPS` (default 30; the
backend's `NIRI_HEADLESS_FPS`), clients render with shm (Mesa llvmpipe, `LP_NUM_THREADS=4`),
and screenshots work as usual (`loft-shot --output headless-2`).

`--outputs` is always software-rendered: niri's virtual outputs have no GPU path (its
headless backend has no render-node selection and no dmabuf). For several monitors on the
GPU use `--compositor kwin --output-count N` (below). `--gpu --outputs` is refused.

- niri here (and in nested sessions) is `niri-loft`, with per-workspace wallpaper surfaces on
  (`niri/workspace-wallpapers.kdl` included, `LOFT_NIRI_WORKSPACE_LAYERS=1` for the shell).
  `--stock-wallpapers` runs without them (stock niri when nested; the rule left out with
  `--outputs`), so the shell swaps one wallpaper per screen as on a stock niri.
  `quickshell ipc --path <checkout>/src call wswallpapers stats` reports the surfaces and decoded
  image MB; `LOFT_WS_WALLPAPERS_ALL=1` in loft-dev's environment maps every workspace (the naive
  cost, for comparison).
- Unplug and replug a monitor: `niri msg output headless-3 off` / `… on` (niri's real hotplug
  path: its workspaces move to the first monitor and come back).
- `RUST_LOG=niri=info,niri::ipc_action=debug,niri::headless_frame=debug` in loft-dev's
  environment logs every IPC action and every rendered frame per output, with timestamps
  (how SPACES.md §3.1's frame measurements were made).
- There's no input device: drive it with `loft-input` as usual. Mod is `mod-key` (the
  session isn't nested), `bind` knows that.

### KDE sessions: `--compositor kwin`

```sh
loft-dev --session k1 --compositor kwin "$PWD"                  # Loft's shell on KWin
loft-dev --session k2 --compositor kwin --shell plasma          # stock plasmashell, to compare
loft-dev --session k3 --compositor kwin --size 1280x800 --output-count 2
loft-dev --session k5 --compositor kwin --power                 # + KWin's locker and PowerDevil (stub system bus)
loft-dev --stop k1
# another KWin, e.g. the patched one (docs/KWIN.md §4.6): a kwin_wayland or a package dir
LOFT_DEV_KWIN=$(nix build .#loft-kwin-patched --print-out-paths) \
  loft-dev --session k4 --compositor kwin --shell plasma
```

A whole KDE session nested in the headless host: the system's KWin 6
(`kwin_wayland --exit-with-session`), `kactivitymanagerd` and `kded6`, then the shell. `--shell
loft` (default) is the checkout's shell (`loft-shell` with `LOFT_SHELL_SRC=<checkout>/src`,
so QML hot-reloads, `LOFT_DEV=1`, state in the session dir) plus the checkout's launcher.
`--shell plasma` is stock plasmashell in the same harness.

What differs from niri sessions:

- **Always GPU-rendered**, no `--software` and no fallback: with the pixman host KWin quits
  ("requires compositing"). Without a usable render node it stops with an error. Still
  headless: no monitor, no modeset. This is the way to test several monitors on the GPU
  (`--output-count N`).
- **Scratch `$HOME`.** KDE writes config on start (`kwinrc`, `…-appletsrc`,
  `kglobalshortcutsrc`, an Akonadi DB), so `HOME` and `XDG_{CONFIG,DATA,CACHE,STATE}_HOME`
  point into `<session dir>/home`. It's fresh on every start (about 90 MB, on the runtime
  tmpfs); `--keep-home` keeps it. Defaults still come from `/etc/xdg`, so it looks like the
  machine's Plasma. Bluedevil's kded module is off (it would start obexd against the real
  bluez).
- **A private bus with service activation** (KDE needs it), so portals, gvfs, at-spi,
  ksecretd … start on demand. Everything runs in **one user unit, `loft-dev-kwin-NAME`**;
  `loft-dev --stop NAME` stops it all, and the unit's `ExecStopPost` unmounts the document
  portal's and gvfs's FUSE mounts under `<session dir>/run`. Only KWin talks to the host;
  the bus has KWin's socket, so activated services land in KWin, not on the host.
- `session.env` has `LOFT_DEV_COMPOSITOR=kwin`, `WAYLAND_DISPLAY` = KWin's socket (for
  clients, `loft --dev`), `LOFT_DEV_HOST_DISPLAY` = the host (input and screenshots go
  there), `DISPLAY` (KWin's Xwayland), the scratch `HOME`/XDG dirs, the bus, and
  `LOFT_DEV_OUTPUT_RECTS` (`WL-0=0,0,1600x1000+WL-1=…`). It sources in a shell
  (`set -a; . session.env`) to run KDE tools against the session (`qdbus org.kde.KWin …`,
  `kscreen-doctor -o`).
- **A private PipeWire** with no devices (a null sink and a silent source) runs in the
  session, for KWin's screencasts (`loft-kwin record`) and the shell's audio; never the
  user's. Log: `<session dir>/pipewire.log` (KWIN.md §6).
- `--output-count N`: N KWin outputs (`WL-0`, `WL-1`, …) of `--size`, side by side.
- `--kwin-scale S`: fractional scaling (1.25, 1.5 …). The host output is scaled and KWin
  follows it (kscreen-doctor still reports 1); `--size` stays device pixels, so the
  session is `--size / S` logical. loft-shot's image is then larger than the output: the
  top-left `--size` pixels are the session.
- `--kwin-env NAME=VALUE` (repeatable): extra environment for the whole session, e.g. a
  plugin build first on `QT_PLUGIN_PATH` (the first match wins), or `LOFT_STATE_DIR` for
  KWin's plugins to read the session's theme.

Driving it:

- `loft-shot --session NAME` works as usual, with `--output WL-0`, `--region`, `--crop`,
  `--grid`. `--window` / `--layer` need niri and say so.
- `loft-input` clicks, types, drags and scrolls into KWin (it's a window on the host).
  `key` combos reach KWin itself, so **global shortcuts fire with `key`** (`key super+w` opens
  Overview). `bind COMPONENT/NAME` runs a kglobalaccel shortcut by name on the session's bus
  (`bind kwin/Overview`, `bind "kwin/Window Close"`); `bind --list` lists them. A combo given
  to `bind` points you to `key`.
- `spawn CMD` starts CMD with the session's environment as a transient unit bound to the
  session's (so `--stop` takes it down too).
- `info` lists the outputs only (KWin reports no windows here).
- The host has no input devices of its own, and a virtual device appearing per loft-input
  run made KWin lose `wl_pointer.enter` (it then drops clicks). loft-dev holds a pointer and
  keyboard on the host for the session's lifetime (unit `loft-dev-kwin-NAME-input`), which
  fixes it.

Run it in the background and wait for `session.env`:

```sh
nohup loft-dev --session dock "$PWD" > /tmp/dock-session.log 2>&1 &
echo $! > /tmp/dock-session.pid           # yours to kill, if --stop isn't enough
until [ -f "$XDG_RUNTIME_DIR/loft-dev-dock/session.env" ]; do sleep 0.2; done     # ~2-5 s
loft-input --session dock info            # outputs, windows, layer surfaces
```

The shell needs a second or two after that to draw its bar. Take a screenshot to check.

Other modes:

- `--on-host`: a window on the desktop you're running in, instead of headless. On niri a named
  session floats at `--size`. Note that niri ignores window actions while the screen is locked,
  and a window on a workspace nobody looks at only gets about one frame callback a second.
  Use it only when a person wants to watch.
- `loft-dev` without `--session` is the developer's own `dev` session: a window, fullscreen
  on the rightmost monitor (niri or KDE), on the shared bus and runtime dir. Don't use it for
  agent tests.
- `loft --dev …` (theme apply, etc.) targets `$LOFT_SESSION`, so for a named session run
  `LOFT_SESSION=dock nix run .#loft -- --dev theme apply latte`.

Hot reload works as in the dev session: QML saves reload the shell, KDL saves reload niri.

## Looking: loft-shot

Every image maps to **global logical coordinates**, the same numbers `loft-input` clicks.
stderr says how, for example
`loft-shot: 0,0 1600x1000 → 1254x772 px; global = (0, 0) + (px - (54, 22) rulers) / 0.75`.

```sh
loft-shot -s dock --max 1200 --grid --out shot.png         # overview with a coordinate grid
loft-shot -s dock --zoom 1300,0,300,32 --grid               # crop + upscale (bar's right end)
loft-shot -s dock --mark 1497,15 --zoom 1350,0,250,30       # check a click target before clicking
loft-shot -s dock --window "Loft Settings"                  # a window, by id / app id / title
loft-shot -s dock --region 600,250,630,80                   # any rectangle X,Y,W,H
loft-shot -s dock --output winit                            # one output
loft-shot -s dock --layer loft:bar                          # the output a layer surface is on
```

- `--grid [N]` draws lines every N logical px (auto when N is omitted), with the coordinates
  on rulers outside the picture so the labels never cover anything. Read a target's x off the
  top ruler and its y off the left ruler.
- `--mark X,Y` (repeatable) draws a crosshair labelled `X,Y`. Use it to confirm a planned
  click before you click.
- `--max N` caps the longer side (use about 1200–1600 for image input), `--scale F` resizes,
  `--crop X,Y,W,H` crops relative to the target, `--delay MS` waits first, `--cursor` includes
  the pointer, `--json` prints `{path, region, width, height, px_per_unit, origin_px, grid}`.
- Window geometry: niri 26.04 reports positions only for **floating** windows. For a tiled
  window, `--window` has niri render the window alone (`--window-render`, automatic in test
  sessions), so coordinates in that image are window-local. To click into a tiled window, read
  its position off a `--grid` screenshot of the whole session.
- niri reports no geometry for layer surfaces (bar, dock, panels), so `--layer` captures their
  output. Zoom into the part you need with `--zoom`.

## Driving: loft-input

```sh
loft-input -s dock info                            # what's where (windows with global rects)
loft-input -s dock click 1497 15                   # left click at X Y   (click [left|right|middle|back|forward] [X Y] [--double])
loft-input -s dock click right 120 171             # context menu
loft-input -s dock move 800 500                    # --output NAME: relative to that output
loft-input -s dock down left 1245 387              # press and hold … (up [BUTTON] [X Y])
loft-input -s dock drag 330 72 1100 400 --duration 600     # real press–move–release (--steps, --hold, --button)
loft-input -s dock scroll down 5 --at 800 550      # wheel notches; --smooth: touchpad pixels
loft-input -s dock type "hello, wörld → ok"        # any unicode; \n = Return in scripts
loft-input -s dock key ctrl+a Escape super+space # combos: ctrl shift alt super mod, plus key names
loft-input -s dock keydown shift … keyup shift     # held keys (within one script)
loft-input -s dock bind mod+space                  # run a niri keybind (see below)
loft-input -s dock spawn foot                      # start a program inside the session
loft-input -s dock wait 500
```

**Scripts** run many steps on one connection, fast and in order, and can take screenshots in
between:

```sh
loft-input -s dock script <<'EOF'
bind mod+space             # Spotlight
wait 700
type kitty
key Return
wait 2500
shot --max 1200 --grid --out /tmp/after.png
EOF
```

A script has one command per line, the same syntax as the command line, with `#` comments and
shell-style quotes. `shot ARGS…` runs `loft-shot` on the same session.

### Virtual keys change the app's keymap

The virtual keyboard uploads its own keymap, and niri hands the focused app the keymap of the
keyboard it last used. After one `key` / `type` into foot, foot no longer turns wheel notches
into arrow keys in full-screen programs (less, vim): the wheel does nothing there until you
open a new foot. To test scrolling (e.g. scrolling capture's Auto) in `foot less FILE`, don't
send keys to that foot. Go back to the top with `scroll up N` instead of `key g`.

### niri keybinds: use `bind`, not `key`

niri never sees virtual-keyboard keys. smithay hands them straight to the focused app's
`wl_keyboard`, bypassing the compositor's input handling (`smithay
src/wayland/virtual_keyboard/virtual_keyboard_handle.rs`). So `key mod+space` reaches the
focused app, and no niri bind fires: not Spotlight, not the overview, not focus/move actions.
`wtype` has the same limitation.

`loft-input bind COMBO` works around this. It looks the combo up in the session's own niri
config (all includes, the last definition wins, Mod resolved through `mod-key` /
`mod-key-nested`) and runs the bound action through niri IPC (`niri msg action …`). Spawned
commands run inside that niri, with the session's environment.

```sh
loft-input -s dock bind --list              # Mod = ISO_Level3_Shift, then every bind
loft-input -s dock bind --dry-run mod+a     # Mod+A → niri msg action spawn -- quickshell ipc … controlcenter toggle
```

`key` prints a hint when you send a combo that is really a niri bind. The **virtual pointer**
does go through niri's normal input path: clicks, drags (including dragging a window by its
header bar, which starts niri's interactive move), wheel and pointer binds all behave like a
real mouse. Mod+drag needs Mod held on a *real* keyboard, so it can't be done virtually. Drag
by the header bar instead.

### The live desktop (only when asked)

`loft-input --live …` drives `$WAYLAND_DISPLAY` with the same protocols. It reaches the focused
window and whatever is under the pointer, while the person may be using it. For example, to
open the person's Control Center after they asked you to:
`loft-input --live info` → `loft-shot --live --output DP-4 --zoom … --mark …` →
`loft-input --live click X Y`.

As a last resort, `--uinput --live --yes-live` creates kernel input devices (needs the
`uinput` group). niri binds fire, but every event goes to the whole seat, so whatever has
focus on the real desktop gets it. Nested and headless sessions can't receive uinput at all.
This mode is untested by design.

### A checkout as your real desktop: `loft dev live`

To use a branch for real (your niri, windows, state, settings and theme), let the checkout
take over from the installed Loft instead of running it in a window:

```sh
loft dev live            # from the checkout (= nix run .#live): installed shell + launcher stop,
                         #   the checkout's run with hot reload (QML, niri fragments, themes)
loft dev live status
loft dev live stop       # hand back to the installed Loft
```

While it runs, `$XDG_RUNTIME_DIR/loft-live/active` exists and the installed `loft-shell` /
`loft-launcher` units refuse to start, so a home-manager switch or a crash restart can't
bring them back underneath (`programs.loft`). The live shell's unit removes it when it stops,
including when the session ends, so a reboot or a new login is always the installed Loft. Logs: `journalctl --user -fu loft-live-shell`.

The compositor can't be swapped under a running session. `loft dev live --niri` builds the
checkout's `niri-loft` into `~/.local/state/loft/dev/niri`. If the session's niri is the
`niri-loft-live` package (`programs.niri.package`), the next login runs that build, as long
as it accepts the config. `loft dev live stop --niri` (or removing the link from a TTY) goes
back to the installed niri at the next login.

**In Plasma** (a session from the "Loft" login entry), `loft dev live` is the same idea:
it detects KDE (`XDG_CURRENT_DESKTOP` has `KDE`, or `loft-plasma check loft`), stops
`loft-plasma-shell` / `loft-plasma-launcher` instead (they carry the same
`ConditionPathExists=!%t/loft-live/active`), runs the checkout's shell and launcher as
`loft-live-shell` / `loft-live-launcher`, and skips everything niri (no fragments, no
`--niri`). `stop` starts the installed Plasma units again (their `ExecCondition` still
decides). The marker records the desktop, so `stop` from a TTY does the right thing.

**Trying its Plasma path in isolation:** run it inside a `--compositor kwin` session:

```sh
loft-dev --session lv --compositor kwin --shell plasma &
until [ -f "$XDG_RUNTIME_DIR/loft-dev-lv/session.env" ]; do sleep 0.2; done
env -u NIRI_SOCKET bash -c 'set -a; . "$XDG_RUNTIME_DIR/loft-dev-lv/session.env"; set +a; loft-live start'
```

Inside a loft-dev KDE session loft-live takes the Plasma path against that session: its
units are `loft-live-shell-lv` / `loft-live-launcher-lv`, bound to the session's unit, the
marker lives in the session's runtime dir, and no installed unit is touched.

Agents: this changes the person's desktop. Only start it when asked.

## Automated scenarios: tests/e2e/run

```sh
tests/e2e/run                            # every scenario; --list names them, -j N at once
tests/e2e/run settings                   # one, or a path to a .sh file
E2E_ROOT=../other-checkout tests/e2e/run # another branch: its QML, loft-kwin and shortcuts
E2E_DEV=/nix/store/…-loft-dev/bin/loft-dev tests/e2e/run # skip the build: only QML changed
tests/e2e/selftest                       # the private-bus guard, against a dummy bus
```

Each scenario gets its own headless KWin session (`loft-dev --compositor kwin`), waited for
with a timeout (`E2E_READY_TIMEOUT`, 90 s) and always torn down. It fails when a command
fails or when the session's log has QML errors (`E2E_ALLOW=REGEX` skips known ones). The logs,
and a `failure.png` when it failed, land in `~/.cache/loft-e2e/` (`E2E_OUT`). Commands run in
the session refuse to start without its private D-Bus.

To add a test, put a few lines in `tests/e2e/scenarios/NAME.sh`:

```sh
press super+space                              # Loft's shortcut, through KWin
wait_until 15 window_open '^walker'            # regex on a line of `windows`, layer surfaces too
press Escape
wait_until 10 window_closed '^walker'
assert_eq false "$(ipc motion status | jq .reduce)"   # shell IPC: TARGET FUNCTION [ARG...]
```

Also `hold KEY [TAP...]` / `release`, `keys LINE...` (a timed sequence on one keyboard),
`app NAME` / `active NAME` (a terminal, and who has the focus), `switcher_open`, `type_text`,
`click X Y`, `shot FILE`, `children_cpu` / `at_most MAX N` (what the shell's helpers cost),
`assert COMMAND` and `in_session COMMAND` (never call `loft-kwin`,
`qdbus` or `gdbus` without it: they would reach the live desktop). All are in
`tests/e2e/lib.sh`; `tests/e2e/examples/hold-release.sh` is a short hold and release.

A line `# session: OPTIONS` passes `loft-dev` options to that scenario's session, e.g.
`--output-count 2` or `--kwin-env NAME=VALUE` (`@ART@` is the scenario's artifact dir).

A line `# known-failing: REASON` keeps a scenario that fails today: it runs and is reported,
but doesn't fail the run. Remove it when the run says it passes. A session that doesn't start
or a QML error still fails.

**What the shortcut scenarios exercise.** The harness loads Loft's shortcuts as
`loft-plasma-shell.service` does (`loft keys kwin render`, the KWin script, `claim`), so a key
goes through KWin's kglobalaccel, `loft-kwin` and the shell. Two things are stand-ins:

- The private bus has no systemd. The harness watches it for the script's `StartUnit` calls
  and runs the action itself.
- Virtual keys have no kernel device, so nothing here tests reading the real keyboard's
  modifiers. `hold`, `release` and `keys` write the held key's evdev code to the file
  `LOFT_DEV_HELD_KEYS` names, for a `loft-kwin` that reads it in test sessions. One that
  doesn't leaves the switcher with its own key events, and a very fast tap is then lost.

## Worked example

```sh
S=/tmp/my-scratch; mkdir -p $S
nohup loft-dev --session demo "$PWD" > $S/session.log 2>&1 &
until [ -f "$XDG_RUNTIME_DIR/loft-dev-demo/session.env" ]; do sleep 0.2; done; sleep 2

# 1. Spotlight: open, type, launch
loft-input -s demo bind mod+space
loft-input -s demo type kitty
loft-shot    -s demo --region 300,100,1000,700 --out $S/spotlight.png
loft-input -s demo key Return

# 2. Control Center: find the gear icon in the bar, check, click
loft-shot    -s demo --zoom 1300,0,300,32 --grid --out $S/bar.png          # gear at ≈1497,15
loft-shot    -s demo --zoom 1350,0,250,30 --mark 1497,15 --out $S/check.png
loft-input -s demo click 1497 15
loft-shot    -s demo --region 1000,0,600,750 --grid 50 --out $S/cc.png

# 3. Drag a slider (Settings → Spaces & Windows → Layout & Motion → Gaps; writes only this session's overrides)
loft-input -s demo click 1497 15                         # close the Control Center
loft-input -s demo bind mod+comma                        # Settings (a floating window: see `info`)
loft-input -s demo info                                  # "Loft Settings" 370,175 860x600
loft-shot    -s demo --window "Loft Settings" --grid 50 --out $S/settings.png
loft-input -s demo click 464 525                         # Layout & Motion
loft-input -s demo drag 1010 292 1110 292 --duration 500

# 4. Scroll, right-click, drag a window
loft-input -s demo spawn gnome-text-editor --standalone $S/note.txt
loft-input -s demo scroll down 3 --at 400 500
loft-input -s demo click right 120 171                   # GTK context menu
loft-input -s demo key Escape
loft-input -s demo drag 330 72 1100 400 --duration 600 # by the header bar: niri moves the window

loft-dev --stop demo
```

## Capture tests: sideways scrolling and workspace panoramas

Both run against your own session; point captures at a scratch dir first (the session's
`<state>/overrides/capture.json`: `screenshotDir`, `recordingDir`, `copyToClipboard: false`).
Run the CLI with the session's environment (`session.env`: `NIRI_SOCKET`, `WAYLAND_DISPLAY`)
so every `niri msg` / `grim` / `loft-pointer` call reaches the session and nothing else.

- **Sideways**: `loft-input -s NAME spawn foot less -S -#16 WIDE.txt` (long lines), `bind`
  or `niri msg action maximize-column`, then `quickshell ipc … call capture scrolling`, drag
  the area with `loft-input drag`, click into it (the pager gets the keys) and press `key Right`
  a few times: the direction is detected (`capture scrollAxisState` → `x`), `scrollWidth` grows,
  `scrollDone` writes the PNG. For Auto Scroll sideways use an app that takes the horizontal
  wheel, e.g. Firefox with a throwaway profile (`--no-remote --profile SCRATCH`) on a wide
  HTML table with a `position: sticky` first column (the track headers stay once):
  `capture scrollAxis x`, `capture scrollAuto`, poll `scrollAutoState` until `off end`.
- **Panorama**: spawn several `foot`s, give them different widths (`set-column-width`), stack
  one (`consume-or-expel-window-left`), tab one (`toggle-column-tabbed-display`), float one
  (`toggle-window-floating`), then `loft capture panorama --insets 0,0,30,76 --out X.png`
  (or `capture panorama ""` through the shell). `--plan` prints the computed layout without
  touching anything. Compare a `loft-shot` before and after: the view should come back.
- The session's PATH has `<checkout>/target/debug` only if it existed when the session
  started. After changing `loft-pointer`, either restart the session or link the fresh build
  into the session's own `bin`: `ln -sf $PWD/target/debug/loft-pointer
  $XDG_RUNTIME_DIR/loft-dev-NAME/bin/`.

## Performance: the shell's own cost, video wallpapers

**Is it keeping up?** `loft doctor perf` (or `quickshell ipc … call perf status` for the JSON)
asks the running shell (`src/services/Perf.qml`) for its CPU %, RSS, main-thread lag p50 / p99 /
max over the last 30 s (a 100 ms timer measuring how late it fires), video wallpapers loaded /
playing / held and how they decode, wallpaper surfaces, child processes and reloads, then adds
the shell's children by name (duplicate long-running helpers, zombies) and the journal's
`vaExportSurfaceHandle failed` count. Exit 1 on trouble. In a session: `LOFT_SESSION=NAME loft
--dev doctor perf --pid <the session shell's pid>` (`ls $XDG_RUNTIME_DIR/loft-dev-NAME/run/quickshell/by-pid/`).
`quickshell ipc … call videowallpapers stats` lists every player (screen, display copy or
original, size, playing, why it is held).

**Measuring video on the real GPU**: named sessions render on the GPU (`--software` and
`--outputs` sessions use llvmpipe; the shell then decodes video in software too,
`QT_FFMPEG_DECODING_HW_DEVICE_TYPES=,`), so
`loft-dev --session NAME --size 2560x1440 CHECKOUT` (add `--gpu` to make a missing GPU an
error instead of a software fallback) is the offscreen, isolated session
with the host sway rendering through gles2 on the first GPU render node (`LOFT_DEV_RENDER_NODE`
picks another) and niri + the shell on its EGL, decoding with VAAPI as the packaged shell does.
One output only (`--outputs` is software). Give it a live wallpaper by writing a same-stem
`.png` + `.mp4` pair from a scratch dir into `<state>/overrides/shell.json`
(`perTheme.<theme>.wallpaper`, or `.displays["niri headless N"]` with `--outputs`); the shell
picks it up. Copies go to `<state>/cache/wallpaper-video` (`LOFT_VIDEO_CACHE`). Sample the
shell's main thread (`/proc/PID/task/PID/stat` utime+stime) and the process
(`/proc/PID/stat`) over 20–30 s; `QT_LOGGING_RULES=qt.scenegraph.time.renderloop=true` in
loft-dev's environment logs every frame per window (how the island's every-frame breathing was
found).

Measured on THEBATTLESHIP (RTX 4080, NVIDIA 615.71, nvidia-vaapi-driver 0.0.18, Qt 6.11.2,
FFmpeg 9.0.1), 2026-10:

| 3 videos playing, 5120x2560 HEVC, minimal Quickshell scene on a headless gles2 sway | GUI thread | process | RSS |
|---|---|---|---|
| stock QtMultimedia, VAAPI (what ran live: export refused → vaGetImage copy-back) | 95–96 % | 101 % | 2.8 GB |
| stock, `QT_FFMPEG_DECODING_HW_DEVICE_TYPES=cuda` (copy-back too) | 66 % | 71 % | 2.8 GB |
| software decode (10-bit) | 44 % | 318 % | 4.4 GB |
| `qtmultimedia-loft`, VAAPI zero-copy, 10-bit | 6.2 % | 8.8 % | 1.5 GB |
| `qtmultimedia-loft`, display copies (5120x1440 + 2 × 2560x1440, 8-bit) | 5.4 % | 9.0 % | 1.0 GB |
| 6 players loaded, never played / played then paused | 0.0 % | 0.0–0.8 % | — |

With VRAM (`nvidia-smi -q -x`, per process), 3 videos playing, after the shared VAAPI device:

| Decode path | 5K 10-bit originals: GUI / VRAM | display copies: GUI / VRAM |
|---|---|---|
| stock Qt, `vulkan,vaapi` (Vulkan picked; frames downloaded) | 83.7 % / 4.0 GB | 20.6 % / 1.3 GB |
| `qtmultimedia-loft`, `vulkan,vaapi` | 83.9 % / 2.3 GB | 18.5 % / 1.0 GB |
| stock Qt, `vaapi` | hung (0 frames) / 7.6 GB | 36.5 % / 2.3 GB |
| `qtmultimedia-loft`, `vaapi` (the default) | 7.6 % / 5.4 GB | 5.6 % / 1.4 GB |

One decoder, `vaapi`, own device: 2560x1440 copy 540 MB, 5120x1440 copy 798 MB, 5K 10-bit
1.93 GB, of which the device (a CUDA context in nvidia-vaapi-driver) is ~264 MB; Vulkan: 317 /
376 / 768 MB but 2.7 / 9.5 / 37 % of the GUI thread. A paused decoder keeps all of it, `stop()`
too; a never-played player holds ~1 MB; unloading frees it. First frame after `play()`: never
played 100–290 ms, paused or stopped 1–33 ms, unloaded and reloaded 85–130 ms. Hence
WallpaperView: neighbours open but never decoding, a played video paused for 10 s and then
reopened (decoder dropped).

Whole shell, one live wallpaper (a 5120x2560 still + video), `--gpu`, fresh session per row,
2026-10-30 (#12): stills only (`wallpaper.video` "still", or Performance mode) 93 MB at
2560x1440 / 185 MB at 5120x1440, Ultra 102 MB; playing the display copy 683 / 1102 MB, the
original 1304 MB. Per-workspace surfaces (`moveWithWorkspaces`) make no difference. nvidia-vaapi-
driver's detached backing-image cache (exported frames kept for reuse, up to VRAM/64 = 256 MB)
was part of that: `NVD_MAX_DETACHED_BACKING_IMAGES=0` (set in `qtMultimediaEnv`, loft-dev,
loft-live) gives 602 / 952 MB, and 952 instead of 1285 MB at the start, with the same CPU (6 %)
and frame lag. What stays per 5120x1440 copy: the shared device (~264 MB, once), the decoder's
surfaces and 9 active backing images (106 MB). `NVD_LOG=<file> NVD_STATS=1` in loft-dev's
environment logs decoders and backing-image counts.

Copy resolution (`wallpaper.videoScale`, #12), whole shell, one 2560x1440 `--gpu` output, the
display copy playing, fresh shell per row, 2026-10-31: Ultra (no wallpaper) 65 MB; Full 674 MB,
75 % 579 MB, Half 487 MB. The VAAPI device (~264 MB) is paid once whatever plays; the rest goes
with the copy's pixels (~320 / 220 / 130 MB per playing screen). `wallpaper.videoPlayOn:
"focused"` holds every other display's video, which drops its decoder after 10 s. On the live
desktop (3 outputs, Ultra) the shell held 312 MB.

**Finding GUI-thread stalls (#16).** The `shell slow` line says the event loop ran late, not why:

- *When*: poll `qs ipc call perf status` every 10 s and line `troubled` up with `reloads` /
  `uptime`. On THEBATTLESHIP, 30 min of the live desktop (checkout running live, agents
  committing to it): 5 troubled episodes, each within 30 s of a hot reload or a restart (a reload
  rebuilds every surface: 1–3 s of GUI thread, p99 115–275 ms); between them p99 12–28 ms, max
  ≤ 45 ms. The log had 21 `shell slow` lines against 25 reloads in 22.6 h. Perf now counts lag
  from 20 s after a (re)load.
- *Where (C++)*: `perf record -F 499 --call-graph dwarf -t <shell pid>` (the main thread's tid
  is the pid; reading your own process needs no root) and bucket the samples per 100 ms
  (`perf script -F time,ip,sym`). Live, Ultra, 4 min: rendering is 33 % of the GUI thread
  (`QSGGuiThreadRenderLoop`: Qt picks the basic render loop on desktop NVIDIA, QTBUG-95817),
  of which `eglMakeCurrent` 10 % and `eglSwapBuffers` 11.6 % (NVIDIA busy-waits in
  `clock_gettime`); bursts of 100–200 ms are the QML collector (`QV4::GCStateMachine`, from
  its incremental steps) every 30–60 s.
- *Where (QML)*: run the shell with `--debug PORT` (in your session: kill the session's shell,
  start `quickshell --path <checkout>/src --debug PORT` with its environment from
  `/proc/<pid>/environ`) and record with `qmlprofiler --interactive --attach localhost -p PORT`
  (`r` stops, `o FILE` writes the `.qtd`: ranges with file:line and duration, and per-frame
  sync / render / swap). Found that way, in a session with the user's settings (Ultra, bar
  readouts), 89 s idle: the System Monitor's pages rebuilt their interface rows every 2 s while
  it was closed (360 RowLayouts, ~3.5 ms a tick inside `SystemStats` netdev); the bar's network
  readout rebuilt its two labels every tick; QML time 956 → 245 ms per 89 s once both stopped.
  At start, the Launchpad's icon warmer ran 8 apps per 30 ms tick: a themed lookup that misses
  (`Quickshell.iconPath(name, true)` → `QIcon::fromTheme`) takes 20–90 ms here (MacTahoe, 12
  data dirs), so a tick held the GUI thread up to 270 ms, 3.5 s in all without a matching theme.
  It now stops after ~8 ms (at least one app), and the shell's other theme lookups
  (notifications, banners, process and port rows, stacks, sound) share `Apps.themed`'s cache.
- *Threaded rendering* (not the default): `QT_OPENGL_NO_SANITY_CHECK=1` in the shell's
  environment lets Qt use the threaded render loop on NVIDIA (a render thread per window). Same
  `--gpu` session, 60 s: Ultra lag p99 13 → 4 ms, GUI thread 1.9 → 0.5 %; a video playing p99
  13 → 9 ms, GUI thread 3.7 → 1.6 %; resizing Settings and the island showed no freeze in a
  short test, but Qt turned it off for freezes on resize (QTBUG-95817), so it stays opt-in.

Zero-copy with FFmpeg's frame threads hung the GUI thread in 4 of 16 starts
(`waitSurfaceResolved` in nvidia-vaapi-driver); with one decoder thread: 0 of 25.
`ffmpeg -i X -f null -` on one 12 s 5K clip, CPU per second of video: software 1.6 cores,
`-hwaccel cuda -hwaccel_output_format cuda` 0.05, VAAPI zero-copy 0.08, VAAPI copy-back 0.77
(and only ~26 fps: vaGetImage is the bottleneck), CUDA copy-back 0.5.

**VRAM full** (`tests/vaapi/`): `vramfull.c` is an `LD_PRELOAD` shim that fails only
nvidia-vaapi-driver's backing-image allocations, so "out of VRAM" can be tested without filling
the real GPU (a game, KWin and the rest keep theirs). With it, `vaExportSurfaceHandle` fails, Qt
logs `vaExportSurfaceHandle failed` / `failed to get textures for frame`, and copies the frame
back instead (`vaGetImage`). Stock 0.0.18 then segfaults in `nvGetImage` (a NULL backing image),
which is how the live shell died on THEBATTLESHIP on 2026-11-28, with a game holding 8.6 of 16 GB.
`nix/qt/nvidia-vaapi-driver-get-image.patch` makes that read fail instead. `tests/vaapi/repro-vram-full.sh CLIP`
runs it with ffmpeg; in a `--gpu` session the same shim with `VRAMFULL_FILE` (toggled mid-run)
under a Quickshell `MediaPlayer` reproduced the live stack exactly before the patch, and with it
played on: while "full" the video draws green (no texture) and Qt warns per frame; once the file
is gone it recovers by itself. Neither looping nor reopening the decoder every 6 s grew the
player's memory (2 players, 10 min each, RssAnon flat at ~150 MB).

The whole Loft shell in a `--gpu` session (2560x1440, one video): no video 0.3 % GUI thread;
still frame held 0.6 %; the display copy playing 3.0 % (RSS 775 MB); the 5K 10-bit original
4.2 % (968 MB). Before the island's pulse was stepped (`components/SlowPulse.qml`), the island
alone redrew every frame while an AI agent was busy: 60 frames/s here (~3 % of the GUI thread),
the refresh rate of each display live (240 + 180 + 180 Hz).

## How it works (for maintainers)

- `crates/loft-input`: the `loft-input` and `loft-shot` binaries, plus `loft-pointer` (the
  product's Auto Scroll helper for scrolling capture: pointer motion + wheel notches — vertical,
  or horizontal with `--axis horizontal` — on the `--display` it is given, never anything else;
  its pacing and stop logic, and that only motion and the chosen wheel reach the compositor,
  are unit-tested).
  - `zwlr_virtual_pointer_v1` without an output: niri maps absolute motion onto the bounding
    box of all outputs, so coordinates are global logical px (quarter-pixel precision).
  - `zwp_virtual_keyboard_v1`: a US keymap on real evdev codes, plus spare keycodes for
    characters a US keyboard can't type.
  - Key combos, scripts and bind lookup are unit-tested (`nix flake check`).
- `--outputs`: `nix/dev/niri-headless-outputs.patch` selects niri's test-only headless backend
  when `NIRI_HEADLESS_OUTPUTS=WxH,…` is set, adds a renderer (EGL surfaceless, for
  screencopy), paces frames with a 16.7 ms timer like a vblank, and turns `output … off|on`
  into removing / re-adding the output.
- `nix/dev/loft-dev.sh`: session dirs `$XDG_RUNTIME_DIR/loft-dev[-NAME]`, with
  `session.env` (NIRI_SOCKET, WAYLAND_DISPLAY, NIRI_PID, XDG_RUNTIME_DIR,
  DBUS_SESSION_BUS_ADDRESS, …). The headless host is `sway` with `WLR_BACKENDS=headless
  WLR_RENDERER=gles2 WLR_RENDER_DRM_DEVICE=<render node>` (the default; picked by
  `pick_render_node`), or with `--software` (and on fallback) `WLR_RENDERER=pixman` and the
  session renders through Mesa's EGL vendor with `LIBGL_ALWAYS_SOFTWARE=1`,
  `LP_NUM_THREADS=4` and the host output at `LOFT_DEV_FPS`.
- `--compositor kwin` (`run_kwin` in loft-dev.sh): writes `kwin-run.sh` (the unit's main:
  host sway on `gles2`, then `dbus-run-session -- env WAYLAND_DISPLAY=<host> kwin_wayland
  --exit-with-session kde-session.sh`) and `kde-session.sh` (runs inside KWin: updates the
  bus's activation environment, writes `kde.env`, starts kactivitymanagerd, kded6 and the
  shell), runs them as `loft-dev-kwin-NAME`, then waits for `kde.env` and writes
  session.env. One host output `N×W` wide holds the N KWin windows. `KWIN_PID` is found by
  `comm` (KWin has capabilities, so `/proc/PID/exe` isn't readable).
