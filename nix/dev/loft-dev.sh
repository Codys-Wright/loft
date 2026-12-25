# loft-dev — run Loft from a checkout in a test KDE session, with hot
# reload. Packaged by nix/packages.nix (writeShellApplication: bash,
# `set -euo pipefail`, shellcheck); @NAME@ placeholders are substituted there.
#
#   loft-dev [--session NAME] [--size WxH] [--output-count N] [CHECKOUT]
#                                            KWin nested in a headless host
#                                            rendered on the GPU: its own bus,
#                                            runtime dir and $HOME, all in one
#                                            PID namespace (default name: dev)
#   loft-dev --list | --stop NAME
#   loft-dev live [stop|status]              the checkout on the real desktop
#                                            instead (loft-live, nix/dev/loft-live.sh)
#
# Each session lives in $XDG_RUNTIME_DIR/loft-dev (dev) or
# $XDG_RUNTIME_DIR/loft-dev-NAME, with a session.env saying how to reach it
# (loft-input, loft-shot and `loft --dev` read it). Starting a session
# replaces only that session's previous run. Its log is session.log there.
#
# It never starts where the live desktop can be reached: run it through
# loft-safe (live-guard.sh).

# shellcheck source=nix/dev/live-guard.sh disable=SC1091
. "@LIVE_GUARD@"

usage() {
  cat >&2 <<'EOF'
usage: loft-dev [--session NAME] [--shell loft|plasma] [--size WxH] [--output-count N]
                [--keep-home] [--kwin-scale S] [--power] [--kwin-env NAME=VALUE]…
                [--writable DIR]… [CHECKOUT]
       loft-dev --list
       loft-dev --stop NAME

A session is KWin 6 from the system nested in a headless GPU host (never on
screen, works while the desktop is locked; always on the GPU, since KWin needs
compositing), a private D-Bus with service activation, a private
XDG_RUNTIME_DIR and a scratch HOME + XDG dirs in the session dir, so KDE's
config writes never reach the real ~/.config. The whole session (KWin, kded,
Akonadi, portals) runs in a PID namespace of its own; `loft-dev --stop NAME`,
or the end of this command, stops all of it.

It refuses to start where a live bus or display can be reached. Run it as
`loft-safe loft-dev …` (loft-safe hides them).

  --session NAME           a named session (default `dev`); a session only ever
                           replaces itself, so parallel agents use distinct names
  --size WxH               each output's size (default 1600x1000)
  --compositor kwin        the default and only value
  --headless, --gpu        accepted, always on
  LOFT_DEV_RENDER_NODE     the GPU (default: the first /dev/dri/renderD*)
  --shell loft|plasma      the checkout's shell (hot reload, default) or
                           stock plasmashell
  --output-count N         N outputs of --size side by side (WL-0, WL-1, …)
  --keep-home              keep the scratch HOME from the last run
                           (default: a fresh one each start)
  --kwin-scale S           the outputs' scale (e.g. 1.25, 1.5), for
                           fractional-scaling tests: the host output is
                           scaled, KWin follows it; --size stays device px
  --power                  Plasma's idle in the session: KWin's own screen
                           locker (kscreenlocker; normally off) and PowerDevil,
                           on a private stub system bus (no logind, UPower or
                           backlight helper: nothing reaches the real machine;
                           no ddcutil). For Loft's idle settings (KWIN.md §4.20)
  --kwin-env NAME=VALUE    extra environment for the whole session
                           (repeatable), e.g. a build's plugins first:
                           QT_PLUGIN_PATH=$PWD/result/lib/qt-6/plugins:$QT_PLUGIN_PATH
  --writable DIR           a dir under your $HOME the session may write (all
                           else there is read-only in it)
  LOFT_DEV_KWIN=PATH       run this kwin_wayland (or package dir with
                           bin/kwin_wayland) instead of the system's, e.g.
                           $(nix build .#loft-kwin-patched --print-out-paths)
EOF
  exit 2
}

# `loft-dev live …` is loft-live: the checkout on the real desktop.
if [ "${1:-}" = live ]; then
  shift
  exec loft-live "$@"
fi

session=dev
size=""
root=""
compositor=kwin
kshell=loft
output_count=1
keep_home=0
kwin_env=()
writable=()
kwin_scale=1
power=0
action=run
stop_name=""
while [ $# -gt 0 ]; do
  case "$1" in
    --session) [ $# -ge 2 ] || usage; session="$2"; shift 2 ;;
    --size) [ $# -ge 2 ] || usage; size="$2"; shift 2 ;;
    --headless | --gpu) shift ;; # what a session always is
    --compositor) [ $# -ge 2 ] || usage; compositor="$2"; shift 2 ;;
    --shell) [ $# -ge 2 ] || usage; kshell="$2"; shift 2 ;;
    --output-count) [ $# -ge 2 ] || usage; output_count="$2"; shift 2 ;;
    --keep-home) keep_home=1; shift ;;
    --kwin-scale) [ $# -ge 2 ] || usage; kwin_scale="$2"; shift 2 ;;
    --power) power=1; shift ;;
    --writable)
      [ -d "${2:-}" ] || { echo "loft-dev: --writable wants a directory" >&2; exit 2; }
      writable+=("$(realpath "$2")"); shift 2 ;;
    --kwin-env)
      [ $# -ge 2 ] || usage
      [[ "$2" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]] || { echo "loft-dev: --kwin-env wants NAME=VALUE" >&2; exit 2; }
      kwin_env+=("$2"); shift 2 ;;
    --list) action=list; shift ;;
    --stop) [ $# -ge 2 ] || usage; action=stop; stop_name="$2"; shift 2 ;;
    -h|--help) usage ;;
    -*) echo "loft-dev: unknown option $1" >&2; usage ;;
    *) root="$1"; shift ;;
  esac
done

# The user's real runtime dir, even inside an isolated session.
rt="${LOFT_DEV_HOST_RUNTIME:-${XDG_RUNTIME_DIR:-/run/user/$(id -u)}}"

valid_name() { [[ "$1" =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]{0,31}$ ]]; }
session_dir() {
  if [ "$1" = dev ]; then echo "$rt/loft-dev"; else echo "$rt/loft-dev-$1"; fi
}
env_get() { sed -n "s/^$2=//p" "$1/session.env" 2>/dev/null | head -n1; }

# The GPU render node a headless session renders on: LOFT_DEV_RENDER_NODE, else
# the first /dev/dri/renderD*. Prints nothing when that isn't a render node this
# user can open (no GPU, no driver, a container without /dev/dri, no permission).
pick_render_node() {
  local n="${LOFT_DEV_RENDER_NODE:-}"
  if [ -z "$n" ]; then
    for n in /dev/dri/renderD*; do [ -e "$n" ] && break; done
  fi
  if [ -c "$n" ] && [ -r "$n" ] && [ -w "$n" ]; then echo "$n"; fi
}

# loft-dev holds a lock on its session's `lock` until the last process is gone,
# and `pid` there names the loft-dev that runs it.
running() { [ -e "$1/lock" ] && ! flock -n "$1/lock" true; }
stop_running() {
  local pid
  running "$1" || return 0
  pid="$(cat "$1/pid" 2>/dev/null || true)"
  [ -z "$pid" ] || kill "$pid" 2>/dev/null || true
  if ! flock -w 15 "$1/lock" true; then
    # KILL ends the namespace with it (--die-with-parent).
    [ -z "$pid" ] || kill -KILL "$pid" 2>/dev/null || true
    flock -w 5 "$1/lock" true || { echo "loft-dev: $1 does not stop (pid $pid)" >&2; return 1; }
  fi
}
# End the session under bwrap PID: killing the first process of its namespace
# makes the kernel end all of them, and bwrap returns when they are gone.
input_hold=""
# shellcheck disable=SC2329 # called by the EXIT trap
end_session() {
  local init
  init="$(cat "/proc/$1/task/"*/children 2>/dev/null || true)"
  # shellcheck disable=SC2086 # pids: words
  kill -KILL ${init:-$1} 2>/dev/null || true
  [ -z "$input_hold" ] || kill "$input_hold" 2>/dev/null || true
  wait 2>/dev/null || true
  rm -f "$2/session.env" "$2/pid"
}
# Every process below PID, as seen from here.
below() {
  local c
  # shellcheck disable=SC2013 # pids: words
  for c in $(cat "/proc/$1/task/"*/children 2>/dev/null); do echo "$c"; below "$c"; done
}

case "$action" in
  list)
    printf '%-14s %-8s %-9s %-8s %-10s %s\n' SESSION STATE MODE PID SIZE WAYLAND_DISPLAY
    for d in "$rt/loft-dev" "$rt"/loft-dev-*; do
      [ -f "$d/session.env" ] || continue
      name="$(basename "$d")"; name="${name#loft-dev-}"; [ "$name" = loft-dev ] && name=dev
      if running "$d"; then
        printf '%-14s %-8s %-9s %-8s %-10s %s\n' "$name" running "$(env_get "$d" LOFT_DEV_MODE)" "$(env_get "$d" KWIN_PID)" \
          "$(env_get "$d" LOFT_DEV_SIZE)x$(env_get "$d" LOFT_DEV_OUTPUT_COUNT)" "$(env_get "$d" WAYLAND_DISPLAY)"
      else
        printf '%-14s %-8s %-9s %-8s %-10s %s\n' "$name" stopped - - - -
      fi
    done
    exit 0
    ;;
  stop)
    valid_name "$stop_name" || { echo "loft-dev: bad session name $stop_name" >&2; exit 2; }
    d="$(session_dir "$stop_name")"
    if running "$d"; then
      stop_running "$d"
      rm -f "$d/session.env"
      echo "loft-dev: stopped $stop_name"
      exit 0
    fi
    rm -f "$d/session.env"
    echo "loft-dev: $stop_name was not running"
    exit 0
    ;;
esac

# ── The session ──────────────────────────────────────
# KWin nested in a headless sway host rendered on the GPU (pixman makes
# KWin quit: "requires compositing"), one host output per KWin output.
# KDE writes config on start (kwinrc, appletsrc,
# kglobalshortcutsrc, an Akonadi DB): HOME and the XDG dirs are a scratch
# tree in the session dir. Its private bus keeps service activation (KDE
# needs it), so portals, gvfs, at-spi, Akonadi … start on demand: the whole
# session runs in one PID namespace (bubblewrap), whose end ends them all. No
# systemd: the user's is part of the live desktop.
run_kwin() {
  case "$kshell" in loft | plasma) ;; *) echo "loft-dev: --shell wants loft or plasma" >&2; exit 2 ;; esac
  if ! [[ "$output_count" =~ ^[1-8]$ ]]; then echo "loft-dev: --output-count wants 1-8" >&2; exit 2; fi
  if ! [[ "$kwin_scale" =~ ^[1-4](\.[0-9]+)?$ ]]; then echo "loft-dev: --kwin-scale wants a number from 1 to 4, e.g. 1.25" >&2; exit 2; fi
  size="${size:-1600x1000}"
  if ! [[ "$size" =~ ^[0-9]+x[0-9]+$ ]]; then echo "loft-dev: --size wants WxH, e.g. 1600x1000" >&2; exit 2; fi
  local w="${size%x*}" h="${size#*x}"
  local kwin_bin plasma_bin kamd=""
  # LOFT_DEV_KWIN: another KWin for this session (a kwin_wayland binary, or
  # a package such as `nix build .#loft-kwin-patched`'s result).
  kwin_bin="${LOFT_DEV_KWIN:-$(command -v kwin_wayland || true)}"
  # NixOS's wrapper gives KWin CAP_SYS_NICE, which loft-safe can't pass on: the
  # wrapper then gives up. The KWin it wraps runs without.
  case "$kwin_bin" in /run/wrappers/*) kwin_bin=/run/current-system/sw/bin/kwin_wayland ;; esac
  [ ! -d "$kwin_bin" ] || kwin_bin="$kwin_bin/bin/kwin_wayland"
  [ -n "$kwin_bin" ] || { echo "loft-dev: kwin_wayland not found (needs KDE Plasma 6 installed)" >&2; exit 1; }
  [ -x "$kwin_bin" ] || { echo "loft-dev: LOFT_DEV_KWIN=$kwin_bin is not an executable kwin_wayland" >&2; exit 1; }
  if [ "$kshell" = plasma ]; then
    plasma_bin="$(command -v plasmashell || true)"
    [ -n "$plasma_bin" ] || { echo "loft-dev: plasmashell not found" >&2; exit 1; }
  fi
  for c in /run/current-system/sw/libexec/kactivitymanagerd /usr/libexec/kactivitymanagerd /usr/lib/kactivitymanagerd; do
    [ -x "$c" ] && { kamd="$c"; break; }
  done
  local powerdevil=""
  if [ "$power" = 1 ]; then
    for c in /run/current-system/sw/libexec/org_kde_powerdevil /usr/libexec/org_kde_powerdevil /usr/lib/x86_64-linux-gnu/libexec/org_kde_powerdevil; do
      [ -x "$c" ] && { powerdevil="$c"; break; }
    done
    [ -n "$powerdevil" ] || { echo "loft-dev: --power: org_kde_powerdevil not found" >&2; exit 1; }
  fi

  root="$(realpath "${root:-$PWD}")"
  if [ ! -f "$root/src/shell.qml" ]; then
    echo "loft-dev: $root is not a Loft checkout (pass its path, or run from inside it)" >&2
    exit 1
  fi
  local dir
  dir="$(session_dir "$session")"
  mkdir -p "$dir"
  chmod 700 "$dir"

  # Relaunching replaces this session (and only this one).
  if running "$dir"; then
    echo "loft-dev: replacing the running $session session"
    stop_running "$dir"
  fi
  # Held (fd 9) until all of the session is gone.
  exec 9> "$dir/lock"
  flock -w 5 9 || { echo "loft-dev: $session is starting elsewhere" >&2; exit 1; }
  echo "$$" > "$dir/pid"
  rm -f "$dir/session.env" "$dir/kde.env"

  # Scratch HOME (fresh unless --keep-home).
  local home="$dir/home"
  if [ "$keep_home" = 0 ] && [ -d "$home" ]; then rm -rf "${dir:?}/home"; fi
  mkdir -p "$home/.config" "$home/.local/share" "$home/.cache" "$home/.local/state"
  # Bluedevil's kded module would start obexd, which registers with the
  # real (system) bluez. Nothing a shell test needs.
  [ -f "$home/.config/kded6rc" ] || printf '[Module-bluedevil]\nautoload=false\n' > "$home/.config/kded6rc"
  # The session's private PipeWire (kwin-run.sh): no hardware; a null sink
  # and a silent source, so recordings with audio can be tested.
  mkdir -p "$home/.config/wireplumber/wireplumber.conf.d" "$home/.config/pipewire/pipewire.conf.d"
  cat > "$home/.config/wireplumber/wireplumber.conf.d/90-loft-dev.conf" <<'PW'
wireplumber.profiles = {
  main = {
    monitor.alsa = disabled
    monitor.alsa-midi = disabled
    monitor.bluez = disabled
    monitor.bluez.seat-monitoring = disabled
    monitor.v4l2 = disabled
    monitor.libcamera = disabled
    support.logind = disabled
    support.reserve-device = disabled
  }
}
PW
  cat > "$home/.config/pipewire/pipewire.conf.d/90-loft-dev.conf" <<'PW'
context.objects = [
  { factory = adapter
    args = { factory.name = support.null-audio-sink node.name = loft-dev-sink
             node.description = "loft-dev null sink" media.class = Audio/Sink
             audio.position = [ FL FR ] } }
  { factory = adapter
    args = { factory.name = support.null-audio-sink node.name = loft-dev-mic
             node.description = "loft-dev silent mic" media.class = Audio/Source/Virtual
             audio.position = [ MONO ] } }
]
PW

  # Loft's state: the session dir, the theme rendered by the checkout.
  local loft_env=(
    "LOFT_STATE_DIR=$dir"
    "LOFT_DATA_DIR=$root"
    "LOFT_THEME_PATH=${XDG_DATA_HOME:-$HOME/.local/share}/loft/themes:$root/themes"
    "LOFT_SHELL_PATH=$root/src"
  )
  if [ ! -e "$dir/current/theme.json" ]; then
    env HOME="$home" XDG_CONFIG_HOME="$home/.config" XDG_DATA_HOME="$home/.local/share" \
      XDG_CACHE_HOME="$home/.cache" XDG_STATE_HOME="$home/.local/state" \
      "${loft_env[@]}" LOFT_HOOKS=none @LOFT@ theme apply default >/dev/null || true
  fi
  mkdir -p "$dir/bin"
  printf '#!/bin/sh\nexec %s -B "%s" "$@"\n' "@PYTHON@" "$root/cli/loft" > "$dir/bin/loft"
  chmod +x "$dir/bin/loft"
  local path="$dir/bin:$PATH"
  [ -d "$root/target/debug" ] && path="$root/target/debug:$path"

  local node
  node="$(pick_render_node)"
  if [ -z "$node" ]; then
    echo "loft-dev: no usable GPU render node (${LOFT_DEV_RENDER_NODE:-/dev/dri/renderD*}, openable by $(id -un)); KWin needs one: its host has to render on the GPU" >&2
    exit 1
  fi

  # The host: one headless output, N KWin outputs wide; KWin's nested
  # windows (titled "KDE Wayland Compositor WL-<i> …") side by side on it.
  # (Input to KWin needs held devices on the host; see input-hold below.)
  local hrt="$dir/host" i rects=""
  mkdir -p "$hrt" "$dir/run"
  chmod 700 "$hrt" "$dir/run"
  rm -f "$hrt"/wayland-* "$hrt"/sway-ipc.*
  {
    # --kwin-scale: KWin's wayland backend takes its outputs' scale from the
    # host surface's preferred scale (its own --scale is ignored there).
    echo "output HEADLESS-1 resolution $((output_count * w))x$h position 0,0 scale $kwin_scale bg #000000 solid_color"
    for ((i = 0; i < output_count; i++)); do
      if [ "$output_count" = 1 ]; then
        echo "for_window [title=\"^KDE Wayland Compositor WL-0 \"] move container to output HEADLESS-1, focus, fullscreen enable"
      else
        echo "for_window [title=\"^KDE Wayland Compositor WL-$i \"] floating enable, resize set $w $h, move absolute position $((i * w)) 0"
      fi
      rects="${rects:+$rects+}WL-$i=$((i * w)),0,${w}x$h"
    done
    echo "default_border none"
    echo "default_floating_border none"
  } > "$dir/host-sway.conf"

  # What runs inside KWin (--exit-with-session): KDE's services, then the shell.
  cat > "$dir/kde-session.sh" <<'EOF'
#!/usr/bin/env bash
# loft-dev: the session inside the nested KWin (written by loft-dev).
# Services the bus activates from now on get this session's displays (as
# startplasma does; the bus itself started with KWin's socket already).
dbus-update-activation-environment WAYLAND_DISPLAY DISPLAY XDG_CURRENT_DESKTOP || true
env | grep -E '^(DBUS_SESSION_BUS_ADDRESS|WAYLAND_DISPLAY|DISPLAY)=' > "$LOFT_DEV_DIR/kde.env.tmp"
mv "$LOFT_DEV_DIR/kde.env.tmp" "$LOFT_DEV_DIR/kde.env"
[ -z "$LOFT_DEV_KAMD" ] || "$LOFT_DEV_KAMD" &
kded6 &
# `loft-input spawn`: one shell command a line, run with session.env.
rm -f "$LOFT_DEV_DIR/spawn"; mkfifo -m 600 "$LOFT_DEV_DIR/spawn"
while :; do
  while IFS= read -r line; do
    (set -a; . "$LOFT_DEV_DIR/session.env"; set +a; eval "$line") < /dev/null &
  done < "$LOFT_DEV_DIR/spawn"
done &
# --power: PowerDevil (its system bus is the stub; no ddcutil on real monitors).
[ -z "$LOFT_DEV_POWERDEVIL" ] || POWERDEVIL_NO_DDCUTIL=1 "$LOFT_DEV_POWERDEVIL" > "$LOFT_DEV_DIR/powerdevil.log" 2>&1 &
if [ "$LOFT_DEV_SHELL" = plasma ]; then
  plasmashell &
else
  env "LOFT_STATE_DIR=$LOFT_DEV_DIR" "LOFT_LAUNCHER_DIR=$LOFT_DEV_ROOT/launcher" "LOFT_SHELL_SRC=$LOFT_DEV_ROOT/src" \
    "LOFT_SCRIPTS_DIR=$LOFT_DEV_DIR/scripts" "LOFT_LAUNCHER_DRYRUN=$LOFT_DEV_DIR/launcher-dryrun.log" \
    loft-launcher service &
  env LOFT_DEV=1 "LOFT_STATE_DIR=$LOFT_DEV_DIR" "LOFT_DATA_DIR=$LOFT_DEV_ROOT" "LOFT_SHELL_SRC=$LOFT_DEV_ROOT/src" \
    "LOFT_THEME_FILE=$LOFT_DEV_DIR/current/theme.json" \
    "LOFT_EJECT_DRYRUN=$LOFT_DEV_DIR/eject-dryrun.log" "LOFT_VIDEO_CACHE=$LOFT_DEV_DIR/cache/wallpaper-video" \
    QS_DISABLE_CRASH_HANDLER=1 loft-shell &
fi
wait
EOF
  chmod +x "$dir/kde-session.sh"

  # The session's main process: the host, then KWin on a private bus.
  cat > "$dir/kwin-run.sh" <<'EOF'
#!/usr/bin/env bash
# loft-dev: a nested KDE session (written by loft-dev; the first process of its PID namespace).
# Only KWin talks to the host; the private bus (and everything it
# activates: portals, ksecretd, at-spi …) gets KWin's socket, or those
# would map their surfaces on the host, over KWin, and take its input.
set -u
d="$LOFT_DEV_DIR"
env -u DBUS_SESSION_BUS_ADDRESS -u WAYLAND_DISPLAY -u DISPLAY XDG_RUNTIME_DIR="$d/host" \
  WLR_BACKENDS=headless WLR_RENDERER=gles2 WLR_RENDER_DRM_DEVICE="$LOFT_DEV_NODE" WLR_LIBINPUT_NO_DEVICES=1 \
  WLR_HEADLESS_OUTPUTS=1 \
  "$LOFT_DEV_SWAY" --unsupported-gpu -c "$d/host-sway.conf" > "$d/host.log" 2>&1 &
for _ in $(seq 100); do [ -S "$d/host/wayland-1" ] && break; sleep 0.1; done
[ -S "$d/host/wayland-1" ] || { echo "loft-dev: the headless host did not start (see $d/host.log)" >&2; exit 1; }
# A private PipeWire with no devices (WirePlumber's ALSA/bluez/camera
# monitors are off; a null sink and a silent source): KWin's screencasts (`loft-kwin record`)
# and the shell's audio talk to it, never to the user's. Before KWin, which
# connects at start.
if command -v pipewire > /dev/null && command -v wireplumber > /dev/null; then
  pw_env=(env -u DBUS_SESSION_BUS_ADDRESS -u WAYLAND_DISPLAY -u DISPLAY -u PIPEWIRE_REMOTE -u PULSE_SERVER
    HOME="$d/home" XDG_CONFIG_HOME="$d/home/.config" XDG_STATE_HOME="$d/home/.local/state"
    XDG_DATA_HOME="$d/home/.local/share" XDG_RUNTIME_DIR="$d/run")
  "${pw_env[@]}" pipewire > "$d/pipewire.log" 2>&1 &
  for _ in $(seq 50); do [ -S "$d/run/pipewire-0" ] && break; sleep 0.1; done
  "${pw_env[@]}" wireplumber >> "$d/pipewire.log" 2>&1 &
  if command -v pipewire-pulse > /dev/null; then "${pw_env[@]}" pipewire-pulse >> "$d/pipewire.log" 2>&1 & fi
fi
# --power: KWin's screen locker and PowerDevil run, and both talk to
# logind / UPower on the system bus. That bus is a stub here (nothing on it),
# so a lock hint, an inhibitor or a suspend never reaches the real machine.
lock_arg=(--no-lockscreen)
sys_bus=()
if [ "${LOFT_DEV_POWER:-0}" = 1 ]; then
  lock_arg=()
  cat > "$d/system-bus.conf" <<CONF
<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN" "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
<busconfig>
  <type>system</type>
  <listen>unix:path=$d/run/system-bus</listen>
  <auth>EXTERNAL</auth>
  <policy context="default"><allow send_destination="*" eavesdrop="true"/><allow eavesdrop="true"/><allow own="*"/></policy>
</busconfig>
CONF
  rm -f "$d/run/system-bus"
  dbus-daemon --config-file="$d/system-bus.conf" --nofork --nopidfile > "$d/system-bus.log" 2>&1 &
  for _ in $(seq 50); do [ -S "$d/run/system-bus" ] && break; sleep 0.1; done
  [ -S "$d/run/system-bus" ] || { echo "loft-dev: the stub system bus did not start (see $d/system-bus.log)" >&2; exit 1; }
  sys_bus=(DBUS_SYSTEM_BUS_ADDRESS="unix:path=$d/run/system-bus")
fi
exec env -u DBUS_SESSION_BUS_ADDRESS -u DISPLAY -u WAYLAND_SOCKET -u SWAYSOCK "${sys_bus[@]}" \
  HOME="$d/home" XDG_CONFIG_HOME="$d/home/.config" XDG_DATA_HOME="$d/home/.local/share" \
  XDG_CACHE_HOME="$d/home/.cache" XDG_STATE_HOME="$d/home/.local/state" \
  XDG_RUNTIME_DIR="$d/run" WAYLAND_DISPLAY="$d/run/wayland-loft" \
  XDG_CURRENT_DESKTOP=KDE XDG_SESSION_DESKTOP=KDE XDG_SESSION_TYPE=wayland \
  KDE_FULL_SESSION=true KDE_SESSION_VERSION=6 QT_QPA_PLATFORM=wayland \
  CLIPHIST_DB_PATH="$d/cliphist.db" LOFT_SESSION="$LOFT_SESSION" \
  dbus-run-session -- env WAYLAND_DISPLAY="$d/host/wayland-1" "$LOFT_DEV_KWIN" --width "$LOFT_DEV_W" --height "$LOFT_DEV_H" \
    --output-count "$LOFT_DEV_OUTPUT_COUNT" --socket wayland-loft --xwayland "${lock_arg[@]}" \
    --exit-with-session "$d/kde-session.sh"
EOF
  chmod +x "$dir/kwin-run.sh"

  local mode="kwin-$kshell"
  [ "$power" = 0 ] || mode="$mode-power"
  echo "loft-dev: session $session ($mode, ${size} x$output_count on $node), shell from $root/src"
  # QT_FORCE_STDERR_LOGGING: Qt would log to the system's journal, not session.log.
  # Its Xwayland's sockets are its own: another session's guard must not take
  # them for a live display.
  local inner own_x=() home_args
  [ ! -d /tmp/.X11-unix ] || own_x=(--perms 1777 --tmpfs /tmp/.X11-unix)
  # Your home is read-only in the session, whatever names it.
  keep_home_safe "$HOME" "$dir" "${writable[@]}"
  : > "$dir/session.log"
  env PATH="$path" \
    LOFT_DEV_DIR="$dir" LOFT_DEV_ROOT="$root" LOFT_DEV_SHELL="$kshell" \
    LOFT_DEV_NODE="$node" LOFT_DEV_SWAY=@SWAY@ LOFT_DEV_KWIN="$kwin_bin" \
    LOFT_DEV_KAMD="$kamd" LOFT_DEV_W="$w" LOFT_DEV_H="$h" \
    LOFT_DEV_POWER="$power" LOFT_DEV_POWERDEVIL="$powerdevil" \
    LOFT_DEV_OUTPUT_COUNT="$output_count" LOFT_SESSION="$session" \
    LOFT_DEV_HOST_RUNTIME="$rt" \
    LOFT_THEME_PATH="${XDG_DATA_HOME:-$HOME/.local/share}/loft/themes:$root/themes" \
    LOFT_UI_FONT=@UI_FONT@ LOFT_ICON_FONT=@ICON_FONT@ \
    QT_FFMPEG_DECODING_HW_DEVICE_TYPES=vaapi \
    QT_FORCE_STDERR_LOGGING=1 \
    "${kwin_env[@]}" \
    bwrap --dev-bind / / "${home_args[@]}" "${own_x[@]}" --unshare-pid --proc /proc --die-with-parent -- \
    bash "$dir/kwin-run.sh" < /dev/null >> "$dir/session.log" 2>&1 9>&- &
  inner=$!
  # However this ends, the session ends with it.
  # shellcheck disable=SC2064 # its pid and dir, now
  trap "end_session $inner '$dir'" EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM

  # Ready when the session script has run (KWin is up, its bus known).
  for _ in $(seq 1 150); do
    [ -f "$dir/kde.env" ] && break
    kill -0 "$inner" 2>/dev/null || break
    sleep 0.2
  done
  if [ ! -f "$dir/kde.env" ]; then
    echo "loft-dev: KWin did not start; see $dir/session.log" >&2
    exit 1
  fi
  local kwin_pid="" host_pid="" bus xdisplay p
  # Their pids out here (by comm: KWin has capabilities on some systems, so
  # /proc/PID/exe isn't readable).
  for p in $(below "$inner"); do
    case "$(cat "/proc/$p/comm" 2>/dev/null)" in
      *kwin_wayland*) kwin_pid="${kwin_pid:-$p}" ;;
      sway) host_pid="${host_pid:-$p}" ;;
    esac
  done
  bus="$(sed -n 's/^DBUS_SESSION_BUS_ADDRESS=//p' "$dir/kde.env")"
  xdisplay="$(sed -n 's/^DISPLAY=//p' "$dir/kde.env")"
  {
    printf 'LOFT_DEV_COMPOSITOR=kwin\nLOFT_DEV_SHELL=%s\n' "$kshell"
    printf 'WAYLAND_DISPLAY=%s\nLOFT_DEV_HOST_DISPLAY=%s\n' "$dir/run/wayland-loft" "$hrt/wayland-1"
    printf 'KWIN_PID=%s\nLOFT_DEV_HOST_PID=%s\n' "$kwin_pid" "$host_pid"
    printf 'LOFT_SESSION=%s\nLOFT_DEV_PID=%s\nLOFT_DEV_MODE=%s\n' "$session" "$$" "$mode"
    printf 'LOFT_DEV_SIZE=%s\nLOFT_DEV_OUTPUT_COUNT=%s\nLOFT_DEV_OUTPUT_RECTS=%s\n' "$size" "$output_count" "$rects"
    printf 'XDG_RUNTIME_DIR=%s\nDBUS_SESSION_BUS_ADDRESS=%s\n' "$dir/run" "$bus"
    printf 'HOME=%s\nXDG_CONFIG_HOME=%s\nXDG_DATA_HOME=%s\nXDG_CACHE_HOME=%s\nXDG_STATE_HOME=%s\n' \
      "$home" "$home/.config" "$home/.local/share" "$home/.cache" "$home/.local/state"
    printf 'XDG_CURRENT_DESKTOP=KDE\nLOFT_DEV_HOST_RUNTIME=%s\n' "$rt"
    [ -z "$xdisplay" ] || printf 'DISPLAY=%s\n' "$xdisplay"
    printf '%s\n' "${loft_env[@]}"
  } > "$dir/session.env"
  # Input: the host has no devices of its own, so each loft-input run's
  # virtual pointer/keyboard flips the seat's capabilities, KWin binds a new
  # wl_pointer, and the pointer enter is lost in that race: KWin then gets
  # buttons without enter/motion and ignores them (seen with WAYLAND_DEBUG).
  # Devices held for the session's lifetime keep the capabilities, and
  # KWin's pointer, in place. (30 days; it ends with the session.)
  printf 'move 1 1\nwait 300\nmove 2 2\nkey Shift_L\nwait 3000\nmove 3 3\nwait 2592000000\n' > "$dir/input-hold.txt"
  "$(command -v loft-input)" --session "$session" script "$dir/input-hold.txt" >> "$dir/session.log" 2>&1 9>&- &
  input_hold=$!
  echo "loft-dev: WAYLAND_DISPLAY=$dir/run/wayland-loft  (loft-input/loft-shot --session $session; stop: loft-dev --stop $session)"

  # Until KWin quits, or this is stopped (the EXIT trap).
  wait "$inner" || true
  exit 0
}

valid_name "$session" || { echo "loft-dev: bad session name $session (letters, digits, - _ ., up to 32)" >&2; exit 2; }
refuse_live loft-dev
drop_owner_vars
[ "$compositor" = kwin ] || { echo "loft-dev: niri sessions are gone; --compositor takes kwin (the default)" >&2; exit 2; }
run_kwin
