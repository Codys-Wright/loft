# shellcheck shell=bash
# Session control and the helpers scenarios use. Sourced by tests/e2e/run,
# which sets session, dev, root, art and ready_timeout.

die() { echo "$*"; return 1; }

# --- the session (used by run) ---
unit() { echo "loft-dev-kwin-$session.service"; }
session_env() { echo "$XDG_RUNTIME_DIR/loft-dev-$session/session.env"; }
unit_log() { journalctl --user -u "$(unit)" -o cat --no-pager --since "@$started" 2> /dev/null | sed 's/\x1b\[[0-9;]*m//g'; }

# Run a command with the session's environment and the shell's PATH. Refuses
# unless that environment has its own D-Bus: the caller's bus is the live desktop.
in_session() {
  (
    live_bus="${DBUS_SESSION_BUS_ADDRESS:-}"; live_rt="$XDG_RUNTIME_DIR"; env_file="$(session_env)"
    unset DBUS_SESSION_BUS_ADDRESS NIRI_SOCKET SWAYSOCK WAYLAND_DISPLAY
    [ -f "$env_file" ] || { echo "no session.env for $session"; exit 1; }
    set -a; . "$env_file" || exit 1; set +a
    case "${DBUS_SESSION_BUS_ADDRESS:-}" in
      "" | "$live_bus" | *"$live_rt/bus"*) echo "refusing: $session has no private D-Bus"; exit 1 ;;
    esac
    [ "$XDG_RUNTIME_DIR" = "$live_rt/loft-dev-$session/run" ] || { echo "refusing: not a private runtime dir"; exit 1; }
    PATH="$shell_path:$PATH"; exec "$@"
  )
}

find_shell() {
  local cg p
  cg="/sys/fs/cgroup$(systemctl --user show -p ControlGroup --value "$(unit)")"
  shell_pid=""
  for p in $(cat "$cg/cgroup.procs" 2> /dev/null); do
    case "$(cat "/proc/$p/comm" 2> /dev/null)" in *quickshell*) shell_pid="$p"; break ;; esac
  done
  [ -n "$shell_pid" ] || return 1
  shell_path="$(tr '\0' '\n' < "/proc/$shell_pid/environ" | sed -n 's/^PATH=//p')"
}

shell_ready() { find_shell && ipc motion status > /dev/null && window_open quickshell && launcher_ready; }
launcher_ready() { in_session gdbus wait --session --timeout 1 dev.benz.walker && in_session gdbus wait --session --timeout 1 dev.loft.Launcher; }

start_session() {
  started="$(date +%s)"; shell_pid=""; shell_path=""; input_bin=""
  "$dev" --session "$session" --compositor kwin "$root" & dev_pid=$!
  local end=$((SECONDS + ready_timeout)) p
  until [ -f "$(session_env)" ] && shell_ready > /dev/null 2>&1; do
    kill -0 "$dev_pid" 2> /dev/null || die "loft-dev exited early" || return 1
    [ "$SECONDS" -lt "$end" ] || die "timed out after ${ready_timeout}s" || return 1
    sleep 0.3
  done
  # loft-input and loft-shot: the ones loft-dev itself uses.
  p="$(systemctl --user show -p MainPID --value "loft-dev-kwin-$session-input.service")"
  input_bin="$(tr '\0' '\n' < "/proc/$p/cmdline" | head -1)"
  [ -x "$input_bin" ] || die "loft-input not found" || return 1
  sleep 4 # the held input devices settle (loft-dev's input-hold.txt)
}

stop_session() {
  release > /dev/null 2>&1 || true
  [ -n "$session" ] || return 0
  # A second Ctrl-C (or timeout's TERM to the group) must not cut this short.
  (trap '' INT TERM; "$dev" --stop "$session") > /dev/null 2>&1
  [ -z "${dev_pid:-}" ] || { kill "$dev_pid"; wait "$dev_pid"; } 2> /dev/null
  rm -rf "${XDG_RUNTIME_DIR:?}/loft-dev-$session"
  session=""; dev_pid=""
}

save_log() { unit_log > "$art/session.log"; }

# QML failures in the log; succeeds when there are any. Add known noise to
# E2E_ALLOW rather than widening the pattern.
qml_errors() {
  grep -E '\.qml(:|\[)[0-9]+.*(Error|not defined|not installed|Cannot|Unable to assign|not a type|Binding loop)|Failed to load configuration' "$art/session.log" |
    { if [ -n "${E2E_ALLOW:-}" ]; then grep -vE "$E2E_ALLOW"; else cat; fi; } | grep .
}

# --- helpers for scenarios ---
# press COMBO...            e.g. press super+space Escape
press() { "$input_bin" --session "$session" key "$@"; }
# type_text TEXT
type_text() { "$input_bin" --session "$session" type "$1"; }
# click X Y                 global logical px
click() { "$input_bin" --session "$session" click "$@"; }
# hold KEY [TAP...]         keep KEY down, tap the other keys under it, return with
#                           KEY still down; `release` lets go. One hold at a time.
hold() {
  [ -z "${hold_pid:-}" ] || die "a key is already held" || return 1
  { echo "keydown $1"; shift; for k in "$@"; do echo "wait 100"; echo "key $k"; done; echo "wait 600000"; } > "$art/hold.txt"
  "$input_bin" --session "$session" script "$art/hold.txt" & hold_pid=$!
  sleep 0.5
}
# The virtual keyboard goes away with its process, which releases its keys.
release() { [ -n "${hold_pid:-}" ] || return 0; kill "$hold_pid"; wait "$hold_pid" 2> /dev/null || true; hold_pid=""; }
# ipc TARGET FUNCTION [ARG...]   the shell's IPC; prints the reply. Fails on an
# unknown target or function too (quickshell's own exit code is 0 for those).
ipc() {
  local r
  r="$(in_session timeout 5 quickshell ipc --pid "$shell_pid" call "$@" 2>&1)" || die "ipc $*: $r" || return 1
  case "$r" in "Target not found."* | "Function not found."*) die "ipc $*: $r"; return 1 ;; esac
  printf '%s\n' "$r"
}
# windows                   KWin's windows, layer surfaces included: CLASS<TAB>TITLE
windows() {
  local tag; tag="E2EWIN-$RANDOM$RANDOM"
  echo "for (const w of workspace.stackingOrder) print('$tag ' + w.resourceClass + '\t' + w.caption); print('$tag END');" > "$art/windows.js"
  local s=(in_session qdbus org.kde.KWin /Scripting)
  "${s[@]}" org.kde.kwin.Scripting.loadScript "$art/windows.js" "$tag" > /dev/null || return 1
  "${s[@]}" org.kde.kwin.Scripting.start > /dev/null
  local i log=""
  for i in 1 2 3 4 5 6 7 8 9 10; do
    log="$(unit_log | grep -a "$tag ")"
    case "$log" in *"$tag END"*) break ;; esac
    sleep 0.1
  done
  "${s[@]}" org.kde.kwin.Scripting.unloadScript "$tag" > /dev/null
  case "$log" in *"$tag END"*) ;; *) return 1 ;; esac
  sed "s/^.*$tag //" <<< "$log" | grep -vx END
}
# window_open REGEX         a window whose "CLASS<TAB>TITLE" matches
window_open() { local w; w="$(windows)" || return 1; grep -qE "$1" <<< "$w"; }
window_closed() { local w; w="$(windows)" || return 1; ! grep -qE "$1" <<< "$w"; }
# wait_until SECONDS COMMAND...
wait_until() {
  local end=$((SECONDS + $1)); shift
  until "$@" > /dev/null 2>&1; do
    [ "$SECONDS" -lt "$end" ] || die "timed out waiting for: $*" || return 1
    sleep 0.2
  done
}
# assert COMMAND...         assert_eq WANT GOT
assert() { "$@" > /dev/null || die "assertion failed: $*"; }
assert_eq() { [ "$1" = "$2" ] || die "expected '$1', got '$2'"; }
# shot FILE.png             screenshot of the session
shot() { [ -n "${input_bin:-}" ] && "$(dirname "$input_bin")/loft-shot" --session "$session" --out "$1" > /dev/null 2>&1; }
