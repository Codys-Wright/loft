# loft-live — run Loft from a checkout on the real desktop, in place of the
# installed one. Packaged by nix/packages.nix (writeShellApplication: bash,
# `set -euo pipefail`, shellcheck); @NAME@ placeholders are substituted there.
#
#   loft-live [start] [CHECKOUT]   take over: the installed shell and launcher
#                                  stop, the checkout's run on this Plasma
#                                  session with hot reload
#   loft-live stop                 hand back to the installed Loft
#   loft-live status
#
# Unlike `loft-dev` (a nested KWin with its own state), this is the desktop
# you work in: the same KWin, state, settings, theme and windows. While it
# runs, $XDG_RUNTIME_DIR/loft-live/active exists; the installed loft-shell /
# loft-launcher units don't start while it does (ConditionPathExists in
# programs.loft), so a home-manager switch or a crash restart can't bring them
# back underneath. The live shell's unit removes it when it stops (also when
# the session ends), so a reboot or a new login is always the installed Loft.
#
# What hot-reloads: QML (src/), themes/templates (`loft` is the checkout's CLI
# for the shell), launcher theme. The compositor stays the installed one.
#
# The installed units are loft-plasma-shell / loft-plasma-launcher.
#
# Not inside a `loft-dev` session: the units are the real user's systemd's,
# which a test session never reaches.

usage() {
  cat >&2 <<'EOF'
usage: loft-live [start] [CHECKOUT]
       loft-live stop
       loft-live status
EOF
  exit 2
}

action=start
root=""
case "${1:-}" in
  start | stop | status) action="$1"; shift ;;
esac
while [ $# -gt 0 ]; do
  case "$1" in
    -h | --help) usage ;;
    -*) echo "loft-live: unknown option $1" >&2; usage ;;
    *) root="$1"; shift ;;
  esac
done

rt="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
live="$rt/loft-live"
state="${LOFT_LIVE_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/loft}"

say() { echo "loft-live: $*"; }
env_get() { sed -n "s/^$1=//p" "$live/active" 2>/dev/null | head -n1; }
is_active() { [ -f "$live/active" ]; }

if [ -n "${LOFT_SESSION:-}" ]; then
  echo "loft-live: inside the loft-dev session $LOFT_SESSION; run it from the real desktop" >&2
  exit 1
fi
is_kde() { case ":${XDG_CURRENT_DESKTOP:-}:" in *:KDE:*) return 0 ;; esac; return 1; }
installed_units=(loft-plasma-shell.service loft-plasma-launcher.service)
live_units=(loft-live-shell.service loft-live-launcher.service)

status() {
  if is_active; then
    say "live from $(env_get CHECKOUT) since $(env_get STARTED)"
  else
    say "not active: the installed Loft runs"
  fi
  for u in "${installed_units[@]}" "${live_units[@]}"; do
    printf '  %-28s %s\n' "$u" "$(systemctl --user is-active "$u" 2>/dev/null || true)"
  done
}

stop() {
  if ! is_active; then
    say "not active"
    return 0
  fi
  systemctl --user stop "${live_units[@]}" 2>/dev/null || true
  rm -f "$live/active"
  # The installed CLI renders the theme with its own templates again.
  theme="$(LOFT_STATE_DIR="$state" loft theme current 2>/dev/null || true)"
  if [ -n "$theme" ]; then
    LOFT_STATE_DIR="$state" LOFT_HOOKS=none loft theme apply "$theme" >/dev/null 2>&1 \
      || say "re-rendering the theme with the installed loft failed; \`loft theme apply\` fixes it"
  fi
  # Plasma: the units' ExecCondition (loft-plasma check loft) still decides.
  systemctl --user start "${installed_units[@]}" || true
  say "handed back to the installed Loft"
}

start() {
  if ! is_kde && ! { command -v loft-plasma >/dev/null && loft-plasma check loft; }; then
    echo "loft-live: needs a Plasma session running Loft; for a window, use loft-dev" >&2
    exit 1
  fi
  if command -v loft-plasma >/dev/null && ! loft-plasma check loft; then
    say "warning: this Plasma session runs plasmashell, not Loft (\`loft-plasma use loft\` switches);"
    say "the checkout's shell runs next to it"
  fi
  root="$(realpath "${root:-$PWD}")"
  if [ ! -f "$root/src/shell.qml" ]; then
    echo "loft-live: $root is not a Loft checkout (pass its path, or run from inside it)" >&2
    exit 1
  fi
  mkdir -p "$live"
  chmod 700 "$live"

  # The installed shell's environment (state dir, library, icon theme, …),
  # then what makes it the checkout's.
  unit_env=()
  [ ${#installed_units[@]} -eq 0 ] \
    || read -r -a unit_env <<< "$(systemctl --user show "${installed_units[0]}" -p Environment --value 2>/dev/null || true)"
  [ ${#unit_env[@]} -gt 0 ] || unit_env=("LOFT_STATE_DIR=$state")

  # `loft` for the shell: the checkout's CLI (its renderers and templates).
  mkdir -p "$live/bin"
  printf '#!/bin/sh\nexec %s -B "%s" "$@"\n' "@PYTHON@" "$root/cli/loft" > "$live/bin/loft"
  chmod +x "$live/bin/loft"
  path="$live/bin:$PATH"
  [ -d "$root/target/debug" ] && path="$root/target/debug:$path"

  # No LOFT_DEV: that marks an isolated test session (loft-dev), and turns
  # on test hooks — the lock screen's unlock-without-password among them —
  # and test-only hook sets. This is the real desktop: it runs as installed,
  # from the checkout.
  loft_env=(
    "LOFT_STATE_DIR=$state"
    "LOFT_DATA_DIR=$root"
    "LOFT_THEME_PATH=${XDG_DATA_HOME:-$HOME/.local/share}/loft/themes:$root/themes"
    "LOFT_SHELL_PATH=$root/src"
    "LOFT_SHELL_SRC=$root/src"
    # The active theme, as the installed loft-shell wrapper sets it.
    "LOFT_THEME_FILE=${LOFT_THEME_FILE:-$state/current/theme.json}"
  )

  # A previous live run first (stopping its shell removes the marker), then
  # mark: from here on the installed units refuse to start.
  systemctl --user stop "${live_units[@]}" 2>/dev/null || true
  systemctl --user reset-failed "${live_units[@]}" 2>/dev/null || true
  {
    printf 'CHECKOUT=%s\nSTARTED=%s\n' "$root" "$(date -Iseconds)"
  } > "$live/active"
  [ ${#installed_units[@]} -eq 0 ] || systemctl --user stop "${installed_units[@]}" 2>/dev/null || true

  # The theme, rendered by the checkout's templates.
  # (By name: `current` is a rendered composition, not a pack.)
  theme="$(env "${loft_env[@]}" PATH="$path" loft theme current 2>/dev/null || true)"
  if [ -n "$theme" ]; then
    env "${loft_env[@]}" PATH="$path" LOFT_HOOKS=none loft theme apply "$theme" >/dev/null 2>&1 \
      || say "warning: rendering the theme with the checkout's templates failed"
  fi

  setenv=()
  for e in "${unit_env[@]}" "${loft_env[@]}" "PATH=$path" "QS_DISABLE_CRASH_HANDLER=1" \
    "LOFT_UI_FONT=@UI_FONT@" "LOFT_ICON_FONT=@ICON_FONT@" \
    "QML_IMPORT_PATH=@LOCK_QML_PATH@" "QT_PLUGIN_PATH=@QT_MM_PLUGINS@" \
    "QT_FFMPEG_DECODING_HW_DEVICE_TYPES=vaapi" "LOFT_QT_VAAPI_ZERO_COPY=1" "NVD_MAX_DETACHED_BACKING_IMAGES=0"; do
    setenv+=("--setenv=$e")
  done
  for e in WAYLAND_DISPLAY DISPLAY XDG_CURRENT_DESKTOP; do
    [ -n "${!e:-}" ] && setenv+=("--setenv=$e=${!e}")
  done
  # The session's own bus, runtime dir and XDG dirs.
  for e in DBUS_SESSION_BUS_ADDRESS XDG_RUNTIME_DIR HOME XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME \
    XDG_STATE_HOME XDG_SESSION_TYPE KDE_FULL_SESSION KDE_SESSION_VERSION; do
    [ -n "${!e:-}" ] && setenv+=("--setenv=$e=${!e}")
  done

  common=(--user --collect --quiet -p Restart=on-failure -p RestartSec=2)
  common+=(-p PartOf=graphical-session.target)
  # The marker goes with the live shell: when the session ends (PartOf) —
  # the runtime dir outlives a logout when the user lingers — the next login
  # starts the installed Loft.
  systemd-run "${common[@]}" --unit="${live_units[0]}" --description="Loft shell (live from $root)" \
    -p "ExecStopPost=$(command -v rm) -f $live/active" \
    "${setenv[@]}" quickshell --path "$root/src"
  systemd-run "${common[@]}" --unit="${live_units[1]}" --description="Loft launcher (live from $root)" \
    "${setenv[@]}" "--setenv=LOFT_LAUNCHER_DIR=$root/launcher" loft-launcher service

  say "live from $root: the installed shell and launcher are stopped"
  say "logs: journalctl --user -fu ${live_units[0]%.service}   back: loft-live stop"
}

case "$action" in
  status) status ;;
  stop) stop ;;
  start) start ;;
esac
