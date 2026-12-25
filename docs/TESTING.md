# Testing the desktop: sessions you can see and drive

Loft ships three tools for testing the desktop by looking at it and using it,
whether you're an agent or a person.

| Tool | What it does |
|---|---|
| `loft-dev --session NAME` (or `loft dev …`) | starts an isolated test session: the whole desktop (KWin + the shell from a checkout) on an offscreen output |
| `loft-shot --session NAME …` | screenshots it — whole session, an output, a region — with zoom, a coordinate grid and crosshair marks |
| `loft-input --session NAME …` | drives it with a virtual mouse and keyboard: move, click, drag, scroll, type, key combos, global shortcuts by name |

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
- A session has a scratch `$HOME`. Your real one is readable by path but read-only in it
  (`--writable DIR` opens one directory), and your `LOFT_*` settings stay outside: its theme and
  wallpaper library starts empty (`--kwin-env LOFT_LIBRARY=<a copy>` gives it one). Files on
  other disks are still writable: use throwaway ones, and don't open the user's documents. The Utilities window's Cleaner
  and Media Tools recents list and delete in the session's `$HOME`; to give them a tree of your
  own, start the session with `--kwin-env LOFT_TEST_HOME=<scratch tree>` (the Cleaner shows a
  "Test home" banner, and its schedule skips systemctl).
- **Run everything through `loft-safe`** (`nix run .#safe -- COMMAND`): `loft-dev`, `tests/e2e/run`,
  `loft-input`, any `qdbus` or `loft` of a test. It hides the live desktop: the user's and the
  system's D-Bus, the user's systemd, Wayland and X. `loft-dev` and `tests/e2e/run` refuse to
  start where one of those can be reached, and nothing switches that off
  (`nix/dev/live-guard.sh`, `tests/test_live_guard.py`): a test helper once locked a real
  session, and test runs replaced a real login screen. So a session has no system bus:
  Ethernet, Bluetooth and Power Mode have nothing to act on.

## Sessions

```sh
loft-safe loft-dev --session NAME [--size 1600x1000] [CHECKOUT]     # start (blocks; run it in the background)
loft-dev --list                                            # sessions, mode, size, display
loft-dev --stop NAME                                       # stop yours

loft-dev --session k2 --shell plasma                       # stock plasmashell, to compare
loft-dev --session k3 --size 1280x800 --output-count 2     # two displays
loft-dev --session k5 --power                              # + KWin's locker and PowerDevil (stub system bus)
# another KWin, e.g. the patched one (docs/KWIN.md §4.6): a kwin_wayland or a package dir
LOFT_DEV_KWIN=$(nix build .#loft-kwin-patched --print-out-paths) loft-dev --session k4 --shell plasma
```

A session is a whole KDE session nested in a headless host (sway, on a private socket): the
system's KWin 6 (`kwin_wayland --exit-with-session`), `kactivitymanagerd` and `kded6`, then
the shell. `--shell loft` (default) is the checkout's shell (`loft-shell` with
`LOFT_SHELL_SRC=<checkout>/src`, so QML hot-reloads, `LOFT_DEV=1`, state in the session dir)
plus the checkout's launcher. `--shell plasma` is stock plasmashell in the same harness.

- **Headless and on the GPU.** It never appears on a monitor, causes no modesets, works while
  the desktop is locked, and its screenshots always have the same size. KWin needs
  compositing, so there is no software mode: the host renders on `LOFT_DEV_RENDER_NODE`
  (default the first `/dev/dri/renderD*`) and without a usable one `loft-dev` stops with an
  error.
- **Scratch `$HOME`.** KDE writes config on start (`kwinrc`, `…-appletsrc`,
  `kglobalshortcutsrc`, an Akonadi DB), so `HOME` and `XDG_{CONFIG,DATA,CACHE,STATE}_HOME`
  point into `<session dir>/home`. It's fresh on every start (about 90 MB, on the runtime
  tmpfs); `--keep-home` keeps it. Defaults still come from `/etc/xdg`, so it looks like the
  machine's Plasma. Bluedevil's kded module is off (it would start obexd against the real
  bluez).
- **A private bus with service activation** (KDE needs it), so portals, gvfs, at-spi,
  ksecretd … start on demand, and an `XDG_RUNTIME_DIR` of its own
  (`$XDG_RUNTIME_DIR/loft-dev-NAME/run`). Everything runs in **one PID namespace** (bubblewrap)
  below `loft-dev`, with no systemd: `loft-dev --stop NAME`, or the end of `loft-dev` however
  it comes, ends it all. The session's log is `<session dir>/session.log`. Only KWin talks to
  the host; the bus has KWin's socket, so activated services land in KWin, not on the host.
- **Its own state dir** (the session dir: theme, `overrides/`), cliphist db, launcher caches and
  script-commands folder. Spotlight's Lock / Log Out / Restart / Shut Down / Sleep / Empty
  Trash are only logged to `<state>/launcher-dryrun.log`, never run.
- **Eject is a dry run**: the shell (Drives.qml) only logs its `udisksctl unmount / lock /
  power-off` and `eject` calls to `<state>/eject-dryrun.log`. To give it drives to list, put an
  `lsblk` shim that prints a fixed `lsblk -J` tree in `<state>/bin` (it's early on the
  session's PATH), then `quickshell ipc … call drives refresh`.
- **A private PipeWire** with no devices (a null sink and a silent source) serves KWin's
  screencasts (`loft-kwin record`) and the shell's audio; never the user's, so the volume
  slider can't change the real volume. Log: `<session dir>/pipewire.log` (KWIN.md §6).
- `session.env` has `WAYLAND_DISPLAY` = KWin's socket (for clients, `loft --dev`),
  `LOFT_DEV_HOST_DISPLAY` = the host (input and screenshots go there), `DISPLAY` (KWin's
  Xwayland), the scratch `HOME`/XDG dirs, the bus, and
  `LOFT_DEV_OUTPUT_RECTS` (`WL-0=0,0,1600x1000+WL-1=…`). It sources in a shell
  (`set -a; . session.env`) to run KDE tools against the session (`qdbus org.kde.KWin …`,
  `kscreen-doctor -o`).

Options:

- `--output-count N`: N KWin outputs (`WL-0`, `WL-1`, …) of `--size`, side by side.
- `--kwin-scale S`: fractional scaling (1.25, 1.5 …). The host output is scaled and KWin
  follows it (kscreen-doctor still reports 1); `--size` stays device pixels, so the
  session is `--size / S` logical. loft-shot's image is then larger than the output: the
  top-left `--size` pixels are the session.
- `--kwin-env NAME=VALUE` (repeatable): extra environment for the whole session, e.g. a
  plugin build first on `QT_PLUGIN_PATH` (the first match wins), or `LOFT_STATE_DIR` for
  KWin's plugins to read the session's theme.

Run it in the background and wait for `session.env`:

```sh
nohup loft-dev --session dock "$PWD" > /tmp/dock-session.log 2>&1 &
echo $! > /tmp/dock-session.pid           # yours to kill, if --stop isn't enough
until [ -f "$XDG_RUNTIME_DIR/loft-dev-dock/session.env" ]; do sleep 0.2; done     # ~2-5 s
loft-input --session dock info            # outputs
```

The shell needs a second or two after that to draw its bar. Take a screenshot to check.

`loft-dev` without `--session` is the session `dev`. `loft --dev …` (theme apply, etc.) targets
`$LOFT_SESSION`, so for a named session run
`LOFT_SESSION=dock nix run .#loft -- --dev theme apply latte`.

QML saves in the checkout reload the shell.

## Looking: loft-shot

Every image maps to **global logical coordinates**, the same numbers `loft-input` clicks.
stderr says how, for example
`loft-shot: 0,0 1600x1000 → 1254x772 px; global = (0, 0) + (px - (54, 22) rulers) / 0.75`.

```sh
loft-shot -s dock --max 1200 --grid --out shot.png         # overview with a coordinate grid
loft-shot -s dock --zoom 1300,0,300,32 --grid               # crop + upscale (bar's right end)
loft-shot -s dock --mark 1497,15 --zoom 1350,0,250,30       # check a click target before clicking
loft-shot -s dock --region 600,250,630,80                   # any rectangle X,Y,W,H
loft-shot -s dock --output WL-1                             # one output
```

- `--grid [N]` draws lines every N logical px (auto when N is omitted), with the coordinates
  on rulers outside the picture so the labels never cover anything. Read a target's x off the
  top ruler and its y off the left ruler.
- `--mark X,Y` (repeatable) draws a crosshair labelled `X,Y`. Use it to confirm a planned
  click before you click.
- `--max N` caps the longer side (use about 1200–1600 for image input), `--scale F` resizes,
  `--crop X,Y,W,H` crops relative to the target, `--delay MS` waits first, `--cursor` includes
  the pointer, `--json` prints `{path, region, width, height, px_per_unit, origin_px, grid}`.
- There is no single-window or single-surface capture. For a window's own picture, ask KWin:
  `loft-kwin shot` with the session's environment (KWIN.md §4.7).

## Driving: loft-input

```sh
loft-input -s dock info                            # the outputs, in global logical px
loft-input -s dock click 1497 15                   # left click at X Y   (click [left|right|middle|back|forward] [X Y] [--double])
loft-input -s dock click right 120 171             # context menu
loft-input -s dock move 800 500                    # --output NAME: relative to that output
loft-input -s dock down left 1245 387              # press and hold … (up [BUTTON] [X Y])
loft-input -s dock drag 330 72 1100 400 --duration 600     # real press–move–release (--steps, --hold, --button)
loft-input -s dock scroll down 5 --at 800 550      # wheel notches; --smooth: touchpad pixels
loft-input -s dock type "hello, wörld → ok"        # any unicode; \n = Return in scripts
loft-input -s dock key ctrl+a Escape super+space # combos: ctrl shift alt super, plus key names
loft-input -s dock keydown shift … keyup shift     # held keys (within one script)
loft-input -s dock bind kwin/Overview              # run a global shortcut by name (see below)
loft-input -s dock spawn foot                      # start a program inside the session
loft-input -s dock wait 500
```

**Scripts** run many steps on one connection, fast and in order, and can take screenshots in
between:

```sh
loft-input -s dock script <<'EOF'
key super+space            # Spotlight
wait 700
type kitty
key Return
wait 2500
shot --max 1200 --grid --out /tmp/after.png
EOF
```

A script has one command per line, the same syntax as the command line, with `#` comments and
shell-style quotes. `shot ARGS…` runs `loft-shot` on the same session.

### Global shortcuts

`key` combos reach KWin itself, as a real keyboard's would, so **global shortcuts fire with
`key`** (`key super+w` opens Overview, `key super+space` Spotlight). `bind COMPONENT/NAME` runs
a kglobalaccel shortcut by name on the session's bus (`bind kwin/Overview`,
`bind "kwin/Window Close"`); `bind --list` lists them. A combo given to `bind` points you to
`key`. The virtual pointer goes through KWin's normal input path too: clicks, drags (a window
by its title bar), the wheel.

`spawn CMD` starts CMD with the session's environment among the session's
processes, so `--stop` takes it down too.

### The live desktop (only when asked)

`loft-input --live …` drives `$WAYLAND_DISPLAY` with the same protocols. It reaches the focused
window and whatever is under the pointer, while the person may be using it. For example, to
open the person's Control Center after they asked you to:
`loft-input --live info` → `loft-shot --live --output DP-4 --zoom … --mark …` →
`loft-input --live click X Y`.

As a last resort, `--uinput --live --yes-live` creates kernel input devices (needs the
`uinput` group). Shortcuts fire, but every event goes to the whole seat, so whatever has
focus on the real desktop gets it. Nested and headless sessions can't receive uinput at all.
This mode is untested by design.

### A checkout as your real desktop: `loft dev live`

To use a branch for real (your KWin, windows, state, settings and theme), let the checkout
take over from the installed Loft instead of running it in a window:

```sh
loft dev live            # from the checkout (= nix run .#live): installed shell + launcher stop,
                         #   the checkout's run with hot reload (QML, themes)
loft dev live status
loft dev live stop       # hand back to the installed Loft
```

While it runs, `$XDG_RUNTIME_DIR/loft-live/active` exists and the installed `loft-plasma-shell` /
`loft-plasma-launcher` units refuse to start, so a home-manager switch or a crash restart can't
bring them back underneath (`programs.loft`). The live shell's unit removes it when it stops,
including when the session ends, so a reboot or a new login is always the installed Loft. Logs: `journalctl --user -fu loft-live-shell`.

The compositor stays the installed one. `stop` starts the installed units again (their
`ExecCondition` still decides, so a session handed to plasmashell stays with it).

It refuses to run inside a test session: its units are the user's systemd's.

Agents: this changes the person's desktop. Only start it when asked.

## Automated scenarios: tests/e2e/run

```sh
tests/e2e/run                            # every scenario; --list names them, -j N at once
tests/e2e/run settings                   # one, or a path to a .sh file
E2E_ROOT=../other-checkout tests/e2e/run # another branch: its QML, loft-kwin and shortcuts
E2E_DEV=/nix/store/…-loft-dev/bin/loft-dev tests/e2e/run # skip the build: only QML changed
tests/e2e/selftest                       # the private-bus guard, against a dummy bus
                                         # (all of these through loft-safe)
```

Each scenario gets its own headless KWin session (`loft-dev`), waited for
with a timeout (`E2E_READY_TIMEOUT`, 90 s) and always torn down. It fails when a command
fails or when the session's log has QML errors (`E2E_ALLOW=REGEX` skips known ones, for one scenario its line `# allow: REGEX`). The logs,
and a `failure.png` when it failed, land in `~/.cache/loft-e2e/` (`E2E_OUT`). A session that does
not get ready leaves `shell-state.txt`: what its shell lacks, and what each thread waits for. Commands run in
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

`plug NAME WxH` / `unplug NAME` bring and take away a real second display while the session
runs (KWin's virtual output; it needs `# session: --kwin-env
KWIN_WAYLAND_NO_PERMISSION_CHECKS=1`). The virtual pointer can't reach it. See `unplug-menu.sh`.

A line `# system: networkmanager` (or `upower`, `bluez5`, `logind`, …: python-dbusmock's
templates, several words for several) gives the session a system bus with these services on it.
`mock NAME PATH METHOD …` adds devices, changes them and takes them away; what the shell asked
of a service is in `$art/TEMPLATE.log`. See `wifi-password.sh`.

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
loft-input -s demo key super+space
loft-input -s demo type kitty
loft-shot    -s demo --region 300,100,1000,700 --out $S/spotlight.png
loft-input -s demo key Return

# 2. Control Center: find the gear icon in the bar, check, click
loft-shot    -s demo --zoom 1300,0,300,32 --grid --out $S/bar.png          # gear at ≈1497,15
loft-shot    -s demo --zoom 1350,0,250,30 --mark 1497,15 --out $S/check.png
loft-input -s demo click 1497 15
loft-shot    -s demo --region 1000,0,600,750 --grid 50 --out $S/cc.png

# 3. Settings: open it, read the coordinates off the grid, then drag a slider
loft-input -s demo click 1497 15                         # close the Control Center
loft-input -s demo key super+comma                       # Settings
loft-shot    -s demo --max 1600 --grid 50 --out $S/settings.png
loft-input -s demo drag X1 Y X2 Y --duration 500        # numbers from the shot

# 4. Scroll, right-click, drag a window
loft-input -s demo spawn gnome-text-editor --standalone $S/note.txt
loft-input -s demo scroll down 3 --at 400 500
loft-input -s demo click right 120 171                   # GTK context menu
loft-input -s demo key Escape
loft-input -s demo drag 330 72 1100 400 --duration 600 # by the header bar: KWin moves the window

loft-dev --stop demo
```

## Capture tests: sideways scrolling

Run it against your own session, and point captures at a scratch dir first (the session's
`<state>/overrides/capture.json`: `screenshotDir`, `recordingDir`, `copyToClipboard: false`).
Run the CLI with the session's environment (`session.env`), so `loft-kwin` and `loft-pointer`
reach the session and nothing else.

- **Sideways**: `loft-input -s NAME spawn foot less -S -#16 WIDE.txt` (long lines), then
  `quickshell ipc … call capture scrolling`, drag
  the area with `loft-input drag`, click into it (the pager gets the keys) and press `key Right`
  a few times: the direction is detected (`capture scrollAxisState` → `x`), `scrollWidth` grows,
  `scrollDone` writes the PNG. For Auto Scroll sideways use an app that takes the horizontal
  wheel, e.g. Firefox with a throwaway profile (`--no-remote --profile SCRATCH`) on a wide
  HTML table with a `position: sticky` first column (the track headers stay once):
  `capture scrollAxis x`, `capture scrollAuto`, poll `scrollAutoState` until `off end`.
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
**What does it wait for?** `loft doctor stalls [SECONDS]` watches the shell's main thread
through `/proc` (it changes nothing) while you use the desktop, and prints each stall of 50 ms or
more with its cause: computing, waiting for a CPU core, another thread, the graphics driver, or
memory.

`quickshell ipc … call videowallpapers stats` lists every player (screen, display copy or
original, size, playing, why it is held).

**Measuring video on the real GPU**: a session renders on the GPU and decodes with VAAPI as
the packaged shell does, so `loft-dev --session NAME --size 2560x1440 CHECKOUT` is an
offscreen, isolated place to measure. (Tables and figures below from October 2026 were taken in
the same harness with niri as the compositor.) Give it a live wallpaper by writing a same-stem
`.png` + `.mp4` pair from a scratch dir into `<state>/overrides/shell.json`
(`perTheme.<theme>.wallpaper`); the shell picks it up. Copies go to
`<state>/cache/wallpaper-video` (`LOFT_VIDEO_CACHE`). Sample the
shell's main thread (`/proc/PID/task/PID/stat` utime+stime) and the process
(`/proc/PID/stat`) over 20–30 s; `--kwin-env
QT_LOGGING_RULES=qt.scenegraph.time.renderloop=true` logs every frame per window (how the island's every-frame breathing was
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

Whole shell, one live wallpaper (a 5120x2560 still + video), fresh session per row,
2026-10-30 (#12): stills only (`wallpaper.video` "still", or Performance mode) 93 MB at
2560x1440 / 185 MB at 5120x1440, Ultra 102 MB; playing the display copy 683 / 1102 MB, the
original 1304 MB. nvidia-vaapi-driver's detached backing-image cache (exported frames kept for reuse, up to VRAM/64 = 256 MB)
was part of that: `NVD_MAX_DETACHED_BACKING_IMAGES=0` (set in `qtMultimediaEnv`, loft-dev,
loft-live) gives 602 / 952 MB, and 952 instead of 1285 MB at the start, with the same CPU (6 %)
and frame lag. What stays per 5120x1440 copy: the shared device (~264 MB, once), the decoder's
surfaces and 9 active backing images (106 MB). `--kwin-env NVD_LOG=<file> --kwin-env NVD_STATS=1`
logs decoders and backing-image counts.

Copy resolution (`wallpaper.videoScale`, #12), whole shell, one 2560x1440 output, the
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
  test session, 60 s: Ultra lag p99 13 → 4 ms, GUI thread 1.9 → 0.5 %; a video playing p99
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
runs it with ffmpeg; in a test session the same shim with `VRAMFULL_FILE` (toggled mid-run)
under a Quickshell `MediaPlayer` reproduced the live stack exactly before the patch, and with it
played on: while "full" the video draws green (no texture) and Qt warns per frame; once the file
is gone it recovers by itself. Neither looping nor reopening the decoder every 6 s grew the
player's memory (2 players, 10 min each, RssAnon flat at ~150 MB).

The whole Loft shell in a test session (2560x1440, one video): no video 0.3 % GUI thread;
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
  - Input and screenshots go to the headless host (sway), where KWin is a window: KWin offers
    neither the virtual-input nor the screencopy protocols. `zwlr_virtual_pointer_v1` without an
    output maps absolute motion onto the host's whole output, so coordinates are global logical
    px (quarter-pixel precision).
  - `zwp_virtual_keyboard_v1`: a US keymap on real evdev codes, plus spare keycodes for
    characters a US keyboard can't type.
  - Key combos and scripts are unit-tested (`nix flake check`).
- `nix/dev/loft-dev.sh`: session dirs `$XDG_RUNTIME_DIR/loft-dev[-NAME]`, with `session.env`.
  The headless host is `sway` with `WLR_BACKENDS=headless WLR_RENDERER=gles2
  WLR_RENDER_DRM_DEVICE=<render node>` (picked by `pick_render_node`). `run_kwin` writes `kwin-run.sh` (the session's first process:
  host sway on `gles2`, then `dbus-run-session -- env WAYLAND_DISPLAY=<host> kwin_wayland
  --exit-with-session kde-session.sh`) and `kde-session.sh` (runs inside KWin: updates the
  bus's activation environment, writes `kde.env`, starts kactivitymanagerd, kded6 and the
  shell), runs them under `bwrap --unshare-pid`, then waits for `kde.env` and writes
  session.env. One host output `N×W` wide holds the N KWin windows. `KWIN_PID` is found by
  `comm` (KWin has capabilities, so `/proc/PID/exe` isn't readable).
- The host has no input devices of its own, and a virtual device appearing per loft-input
  run made KWin lose `wl_pointer.enter` (it then drops clicks). loft-dev holds a pointer and
  keyboard on the host for the session's lifetime, which
  fixes it.
