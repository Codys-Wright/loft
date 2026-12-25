---
name: loft-drive
description: See and drive the Loft desktop in an isolated test session (KDE Plasma / KWin) — start a headless session with loft-dev, screenshot it with loft-shot (grid, zoom, marks), and click/type/drag/scroll/run shortcuts with loft-input. Use when testing or verifying shell/QML/KWin changes visually, or whenever asked to interact with the desktop.
---

# Driving a Loft test session

Full reference: `docs/TESTING.md` in the Loft checkout. The tools are `nix run .#dev`,
`.#shot` and `.#input`, or `loft-dev` (also `loft dev`), `loft-shot` and `loft-input` on PATH.

## Rules

- **Run everything through `loft-safe`** (`nix run .#safe -- COMMAND`; one `loft-safe bash` for a whole
  loop is fine): it hides the live desktop's buses, Wayland and X. `loft-dev` refuses to start
  without it. The session ends when the shell that started it does, so keep that one alive.
- Work only in **your own named session**. Never send input to the live desktop
  (`--live`) unless the user explicitly asked for that.
- Stop your session with `loft-dev --stop NAME`. Kill only PIDs you started. Never
  `pkill`/`pkill -f`.
- Your real `$HOME` is read-only in a session, other disks are not. Use scratch files, don't open the user's documents,
  and don't toggle the Control Center's Ethernet, Bluetooth or Power tiles.

## Loop

```sh
nohup nix run .#safe -- nix run .#dev -- --session NAME "$PWD" > /tmp/NAME.log 2>&1 &     # headless, 1600x1000, isolated
until [ -f "$XDG_RUNTIME_DIR/loft-dev-NAME/session.env" ]; do sleep 0.2; done; sleep 2

loft-input -s NAME info                                   # outputs
loft-shot  -s NAME --max 1200 --grid --out /tmp/s.png     # look; read coords off the rulers
loft-shot  -s NAME --zoom X,Y,W,H --grid                  # detail
loft-shot  -s NAME --zoom … --mark X,Y                    # confirm a target before clicking
loft-input -s NAME click X Y          # click right X Y · click X Y --double · move X Y
loft-input -s NAME drag X1 Y1 X2 Y2   # press–move–release (sliders, header bars)
loft-input -s NAME scroll down 3 --at X Y
loft-input -s NAME type "text"        # key ctrl+a Escape Return …
loft-input -s NAME key super+w        # shortcuts reach KWin; by name: bind kwin/Overview
loft-input -s NAME spawn foot         # start an app inside the session
loft-dev --stop NAME
```

Every coordinate is in global logical px, the numbers on `loft-shot`'s rulers and in `info`.
After each action, take a screenshot again to check the result before the next step.

Batch steps with `loft-input -s NAME script <<'EOF'`, one command per line, with
`wait MS` and `shot ARGS…` lines in between.

## The session

KWin nested in a headless host, always on the GPU (the first `/dev/dri/renderD*`;
`LOFT_DEV_RENDER_NODE` picks another; there is no software mode). Options: `--shell loft|plasma`,
`--size WxH`, `--output-count N`. It runs in its own PID namespace (log: `session.log` in the session dir); `loft-dev --stop NAME` stops all of it. Wait for `session.env` as above, then give the
shell ~10 s to draw.

- `loft-shot` captures a display (`--output WL-0`) or a part of it (`--region`), with `--grid`; there is no
  single-window or layer capture.
- `loft-input click/type/drag/scroll` work. **`key` combos reach KWin itself**, so global
  shortcuts fire with `key` (`key super+w` → Overview). `bind COMPONENT/NAME` runs a
  kglobalaccel shortcut by name (`bind kwin/Overview`; `bind --list`).
- `loft-input spawn kwrite` starts an app in the session. `info` lists outputs only.
- KDE tools against the session: `bash -c 'set -a; . "$XDG_RUNTIME_DIR/loft-dev-NAME/session.env"; set +a; qdbus org.kde.KWin …'`.
- Plasma windows and popups can take a second or two to appear; screenshot again before
  concluding a click missed.

## Facts that save time

- The session has its own silent PipeWire; it never touches the real volume.
- `LOFT_SESSION=NAME nix run .#loft -- --dev theme apply latte` re-themes your session.
- QML edits in the checkout hot-reload into a running session.
