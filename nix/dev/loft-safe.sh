# loft-safe — run a command that can't reach the live desktop: the user's and
# the system's D-Bus, the user's systemd, Wayland and X are not there for it.
# Loft's test tools refuse to start without it (nix/dev/live-guard.sh).
#
#   loft-safe COMMAND [ARGS…]        e.g. loft-safe loft-dev --session t1 .
#
# The command ends when the shell that started it does. Files, the network, the GPU
# and /run/user (where loft-dev sessions live) stay as they are.
[ $# -gt 0 ] || { echo "usage: loft-safe COMMAND [ARGS…]" >&2; exit 2; }
r="/run/user/$(id -u)"
args=(--dev-bind / /)
for f in "$r/bus" "$r"/wayland-* "$r"/niri*.sock /run/dbus/system_bus_socket; do
  [ ! -S "$f" ] || args+=(--ro-bind /dev/null "$f")
done
[ ! -d "$r/systemd" ] || args+=(--tmpfs "$r/systemd")
[ ! -d /tmp/.X11-unix ] || args+=(--tmpfs /tmp/.X11-unix)
unset DBUS_SESSION_BUS_ADDRESS DBUS_SYSTEM_BUS_ADDRESS WAYLAND_DISPLAY WAYLAND_SOCKET DISPLAY NIRI_SOCKET XAUTHORITY
exec bwrap "${args[@]}" --die-with-parent -- "$@"
