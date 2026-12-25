# shellcheck shell=bash
# The guard of Loft's test tools (loft-dev, tests/e2e/run): they start only
# where the live desktop can't be reached. A test that ran on the live bus
# once locked a real session, and one with the real system bus replaced a real
# login screen. Sourced; `loft-safe COMMAND` (nix/dev/loft-safe.sh) is the way in.

# live_sockets RUNTIME_DIR SYSTEM_BUS X11_DIR: the live desktop's sockets that
# are there, one a line. Under loft-safe they are not sockets (or not there).
live_sockets() {
  local s a
  for s in "$1/bus" "$1/systemd/private" "$1"/wayland-* "$1"/niri*.sock "$2" "$3"/X*; do
    [ ! -S "$s" ] || echo "$s"
  done
  # What the environment names, wherever it is.
  for a in "${DBUS_SESSION_BUS_ADDRESS:-}" "${DBUS_SYSTEM_BUS_ADDRESS:-}"; do
    case "$a" in
      "") ;;
      *unix:path=*) s="${a#*unix:path=}"; s="${s%%[,;]*}"; [ ! -S "$s" ] || echo "$s" ;;
      *) echo "$a" ;; # an abstract or remote bus: no file to look at
    esac
  done
  case "${WAYLAND_DISPLAY:-}" in
    "") ;;
    /*) [ ! -S "$WAYLAND_DISPLAY" ] || echo "$WAYLAND_DISPLAY" ;;
    *) [ ! -S "${XDG_RUNTIME_DIR:-$1}/$WAYLAND_DISPLAY" ] || echo "${XDG_RUNTIME_DIR:-$1}/$WAYLAND_DISPLAY" ;;
  esac
  [ -z "${DISPLAY:-}" ] || echo "DISPLAY=$DISPLAY"
}

# drop_owner_vars: forget the LOFT_* settings of whoever runs this. They name
# real files (LOFT_LIBRARY, LOFT_SPOTIFY_DIR), which a test would then write.
# LOFT_DEV_* are the test tools' own.
drop_owner_vars() {
  local v
  for v in "${!LOFT_@}"; do # not `compgen -e`: Nix's bash has no compgen
    case "$v" in LOFT_DEV_*) ;; *) unset "$v" ;; esac
  done
}

# keep_home_safe HOME WRITABLE_DIR...: sets the array home_args, the bwrap
# arguments that make HOME read-only except those dirs (a dir may be inside it).
keep_home_safe() {
  local d
  home_args=()
  if [ "$1" != / ] && [ -d "$1" ]; then home_args+=(--ro-bind "$1" "$1"); fi
  shift
  for d in "$@"; do home_args+=(--bind "$d" "$d"); done
}

# refuse_live WHO: exit 3 when the live desktop is in reach. There is no way
# to switch it off.
refuse_live() {
  local rt found
  rt="/run/user/$(id -u)"
  found="$({ live_sockets "$rt" /run/dbus/system_bus_socket /tmp/.X11-unix
    [ "${XDG_RUNTIME_DIR:-$rt}" = "$rt" ] || live_sockets "$XDG_RUNTIME_DIR" /run/dbus/system_bus_socket /tmp/.X11-unix
  } | sort -u)"
  [ -n "$found" ] || return 0
  {
    echo "$1: refusing to start: a live desktop is in reach:"
    while read -r s; do echo "  $s"; done <<< "$found"
    echo "Run it through loft-safe, which hides them: loft-safe $1 …  (nix run .#safe -- COMMAND)"
  } >&2
  exit 3
}
