# shellcheck shell=bash
# Session control and the helpers scenarios use. Sourced by tests/e2e/run,
# which sets session, dev, root, art and ready_timeout.

die() { echo "$*"; return 1; }

# --- the session (used by run) ---
session_env() { echo "$XDG_RUNTIME_DIR/loft-dev-$session/session.env"; }
session_log() { sed 's/\x1b\[[0-9;]*m//g' "$XDG_RUNTIME_DIR/loft-dev-$session/session.log" 2> /dev/null; }

# The socket file of a D-Bus address.
bus_socket() { local p="${1#*unix:path=}"; echo "${p%%[,;]*}"; }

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
    # The same socket by another name (a link) is still the caller's bus.
    for bus in "$live_bus" "unix:path=$live_rt/bus"; do
      ! [ "$(bus_socket "$DBUS_SESSION_BUS_ADDRESS")" -ef "$(bus_socket "$bus")" ] ||
        { echo "refusing: $session is on the caller's D-Bus"; exit 1; }
    done
    [ "$XDG_RUNTIME_DIR" = "$live_rt/loft-dev-$session/run" ] || { echo "refusing: not a private runtime dir"; exit 1; }
    PATH="$shell_path:$PATH"; exec "$@"
  )
}

# The session's processes: everything below its loft-dev.
session_pids() { below "$dev_pid"; }
below() {
  local c
  for c in $(cat "/proc/$1/task/"*/children 2> /dev/null); do echo "$c"; below "$c"; done
}

find_shell() {
  local p
  shell_pid=""
  for p in $(session_pids); do
    case "$(cat "/proc/$p/comm" 2> /dev/null)" in *quickshell*) shell_pid="$p"; break ;; esac
  done
  [ -n "$shell_pid" ] || return 1
  # Its pid in the session's own PID namespace, which is what it answers to.
  shell_own_pid="$(awk '/^NSpid:/ { print $NF }' "/proc/$shell_pid/status")"
  shell_path="$(tr '\0' '\n' < "/proc/$shell_pid/environ" | sed -n 's/^PATH=//p')"
}

shell_ready() { find_shell && ipc motion status > /dev/null && window_open quickshell && launcher_ready; }
launcher_ready() { in_session gdbus wait --session --timeout 1 dev.benz.walker && in_session gdbus wait --session --timeout 1 dev.loft.Launcher; }

# A system bus with a scenario's `# system:` services on it, for the session only:
# python-dbusmock templates (networkmanager, upower, bluez5, logind, …), there
# before the shell starts. Scenarios give them devices with `mock`.
start_system() {
  local d="$XDG_RUNTIME_DIR/loft-dev-$session-system" t n
  mocks=()
  [ -n "${system_mocks:-}" ] || return 0
  mkdir -p "$d"; system_bus="unix:path=$d/bus"
  cat > "$d/bus.conf" << EOF
<busconfig>
  <type>system</type><listen>$system_bus</listen><auth>EXTERNAL</auth>
  <policy context="default"><allow send_destination="*"/><allow receive_sender="*"/><allow own="*"/></policy>
</busconfig>
EOF
  dbus-daemon --config-file="$d/bus.conf" --nofork --nopidfile & mocks+=($!)
  wait_until 10 test -S "$d/bus" || return 1
  for t in $system_mocks; do
    n="$(system_names)"
    DBUS_SYSTEM_BUS_ADDRESS="$system_bus" "$mock_python" -m dbusmock --system --template "$t" > "$art/$t.log" 2>&1 & mocks+=($!)
    wait_until 30 eval "[ \"\$(system_names)\" -gt $n ]" || return 1
  done
  session_args="${session_args:-} --kwin-env DBUS_SYSTEM_BUS_ADDRESS=$system_bus"
}
system_names() { DBUS_SYSTEM_BUS_ADDRESS="$system_bus" busctl --system list --acquired --no-legend | wc -l; }

# What a shell that doesn't answer is doing: whether it is there, which part of
# shell_ready is missing, and what each of its threads waits for.
shell_state() {
  local t
  find_shell || { echo "no shell process"; return; }
  echo "ipc: $(ipc motion status 2>&1)"
  window_open quickshell && echo "windows: yes" || echo "windows: none"
  launcher_ready > /dev/null 2>&1 && echo "launcher: yes" || echo "launcher: not on the bus"
  for t in "/proc/$shell_pid/task/"*; do
    echo "$(cat "$t/comm") $(sed 's/.*) //; s/ .*//' "$t/stat") $(cat "$t/wchan")"
  done
}

start_session() {
  shell_pid=""; shell_path=""; input_bin=""
  held_file="$XDG_RUNTIME_DIR/loft-dev-$session/held-keys"
  mkdir -p "${held_file%/*}"; chmod 700 "${held_file%/*}"; : > "$held_file"
  start_system || return 1
  # shellcheck disable=SC2086 # a scenario's `# session:` line is several words
  "$dev" --session "$session" --compositor kwin --writable "$art" --kwin-env "LOFT_DEV_HELD_KEYS=$held_file" \
    --kwin-env "LOFT_PLASMA_SHORTCUTS=${held_file%/*}/plasma-shortcuts" ${session_args:-} "$root" & dev_pid=$!
  local end=$((SECONDS + ready_timeout)) p
  until [ -f "$(session_env)" ] && shell_ready > /dev/null 2>&1; do
    kill -0 "$dev_pid" 2> /dev/null || die "loft-dev exited early" || return 1
    ! session_log | grep -q 'Failed to load configuration' || die "the shell does not load" || return 1
    [ "$SECONDS" -lt "$end" ] || { shell_state > "$art/shell-state.txt" 2>&1; die "timed out after ${ready_timeout}s"; } || return 1
    sleep 0.3
  done
  # loft-input and loft-shot: the ones loft-dev itself uses.
  input_bin="$(for p in $(session_pids); do
    case "$(cat "/proc/$p/comm")" in *loft-input*) tr '\0' '\n' < "/proc/$p/cmdline" | head -1; break ;; esac
  done 2> /dev/null)"
  [ -x "$input_bin" ] || die "loft-input not found" || return 1
  app_scopes
  load_keys || { echo "Loft's shortcuts did not load"; return 1; }
  echo "loft-kwin: $(for p in $(session_pids); do readlink "/proc/$p/exe"; done 2> /dev/null | grep loft-kwin | head -1)"
  sleep 3 # the held input devices settle (loft-dev's input-hold.txt)
}

# Spotlight starts an app with `systemd-run --user --scope CMD`; a session has no
# systemd, so here that just runs CMD. Anything else goes to the real one.
app_scopes() {
  local f="$XDG_RUNTIME_DIR/loft-dev-$session/bin/systemd-run"
  cat > "$f" << EOF
#!$BASH
if [ "\$1 \$2" = "--user --scope" ] && [ "\${3#-}" = "\$3" ]; then shift 2; exec "\$@"; fi
exec "$(command -v systemd-run)" "\$@"
EOF
  chmod +x "$f"
}

# Loft's shortcuts, as loft-plasma-shell.service loads them (`loft keys kwin`,
# nix/modules/home.nix): the KWin script registers them with the session's
# kglobalaccel, and their keys are taken off KWin's own shortcuts. All in the
# session's HOME, runtime dir and bus.
load_keys() {
  local d="$XDG_RUNTIME_DIR/loft-dev-$session" k
  k="$d/run/loft/plasma-keys"
  sed "s|@IPC@|\"quickshell\" \"ipc\" \"--path\" \"$root/src\" \"call\"|g" "$root/shortcuts/shell-binds.kdl.in" > "$d/shell-binds.kdl"
  # The unit's loft-plasma-shortcuts, for this session: the shell (`reload`,
  # after a change in Settings) and loft-kwin (`heal`) call it too.
  cat > "$d/plasma-shortcuts" << EOF
#!$BASH
d="$d" k="$k"
EOF
  cat >> "$d/plasma-shortcuts" << 'EOF'
kwin() { qdbus org.kde.KWin /Scripting "org.kde.kwin.Scripting.$@"; }
run() { kwin loadScript "$k/loft-keys.js" loft-keys && kwin start; }
keys() { "$d/bin/loft" keys kwin "$@"; }
claim() { keys claim "$@" --names "$k/names" --record "$d/keys-taken.json" --address "$DBUS_SESSION_BUS_ADDRESS"; }
case "$1" in
  load) keys render --binds "$d/shell-binds.kdl" --out "$k" && run && claim ;;
  heal) [ "$(kwin isScriptLoaded loft-keys)" != false ] || run ;;
  reload)
    rm -rf "$k.new"
    keys render --binds "$d/shell-binds.kdl" --out "$k.new" && stale="$(keys stale --old "$k" --new "$k.new")" || exit 1
    kwin unloadScript loft-keys
    for name in $stale; do qdbus org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel.unregister kwin "$name"; done
    rm -rf "$k"; mv "$k.new" "$k"
    run && claim --changed ;;
esac
EOF
  chmod +x "$d/plasma-shortcuts"
  key_units "$k" & units_pid=$!
  in_session "$d/plasma-shortcuts" load || return 1
  # Registered: every name the renderer wrote is in kglobalaccel.
  in_session qdbus org.kde.kglobalaccel /component/kwin org.kde.kglobalaccel.Component.shortcutNames | grep -x loft-switcher-next > /dev/null
}

# A shortcut's command is a systemd unit (loft-plasma-key@ID:N.service). The
# private bus has no systemd, so this stands in for it: it watches the bus for
# the script's StartUnit calls and runs the action, as the unit would.
key_units() {
  in_session busctl --address="$(sed -n 's/^DBUS_SESSION_BUS_ADDRESS=//p' "$(session_env)")" --json=short \
    --match="interface='org.freedesktop.systemd1.Manager',member='StartUnit'" monitor 2> "$art/key-units.err" |
    jq --unbuffered -r 'select(.type == "method_call") | .payload.data[0]' |
    while read -r u; do
      u="${u#loft-plasma-key@}"; u="${u%%:*}"
      case "$u" in "" | *[!a-z0-9-]*) continue ;; esac
      echo "$(date +%T.%3N) $u" >> "$art/key-units.log"
      # The shell is on the socket's short name; `ipc --path` compares it.
      in_session env WAYLAND_DISPLAY=wayland-loft bash "$1/actions/$u" >> "$art/key-units.log" 2>&1 &
    done
}

stop_session() {
  release > /dev/null 2>&1 || true
  [ -n "$session" ] || return 0
  # A second Ctrl-C (or timeout's TERM to the group) must not cut this short.
  (trap '' INT TERM; "$dev" --stop "$session") > /dev/null 2>&1
  [ -z "${dev_pid:-}" ] || { kill "$dev_pid"; wait "$dev_pid"; } 2> /dev/null
  rm -rf "${XDG_RUNTIME_DIR:?}/loft-dev-$session" "${XDG_RUNTIME_DIR:?}/loft-dev-$session-system"
  [ "${#mocks[@]}" = 0 ] || { kill "${mocks[@]}"; wait "${mocks[@]}"; } 2> /dev/null
  [ -z "${units_pid:-}" ] || wait "$units_pid" 2> /dev/null # ends with the bus
  session=""; dev_pid=""; units_pid=""
}

save_log() { session_log > "$art/session.log"; }

# QML failures and lines the shell and its daemons refused from each other, in
# the log; succeeds when there are any. Add known noise to
# E2E_ALLOW rather than widening the pattern.
qml_errors() {
  grep -E '\.qml(:|\[)[0-9]+.*(Error|not defined|not installed|Cannot|Unable to assign|not a type|Binding loop)|Failed to load configuration|bad (command|line|snapshot)' "$art/session.log" |
    { if [ -n "${E2E_ALLOW:-}" ]; then grep -vE "$E2E_ALLOW"; else cat; fi; } | grep .
}

# --- helpers for scenarios ---
# mock NAME PATH METHOD [SIGNATURE ARG...]   steer a `# system:` service: python-dbusmock's
#                           org.freedesktop.DBus.Mock, and what its template adds to
#                           it; IFACE.METHOD for another interface (org.bluez.Mock.…)
mock() {
  local n="$1" p="$2" i=org.freedesktop.DBus.Mock m="$3"; shift 3
  [ -n "${system_bus:-}" ] || die "mock: the scenario has no '# system:' line" || return 1
  case "$m" in *.*) i="${m%.*}"; m="${m##*.}" ;; esac
  DBUS_SYSTEM_BUS_ADDRESS="$system_bus" busctl --system call "$n" "$p" "$i" "$m" "$@"
}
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
  held "$1"
  { echo "keydown $1"; shift; for k in "$@"; do echo "wait 100"; echo "key $k"; done; echo "wait 600000"; } > "$art/hold.txt"
  "$input_bin" --session "$session" script "$art/hold.txt" & hold_pid=$!
  sleep 0.5
}
# The virtual keyboard goes away with its process, which releases its keys.
release() {
  [ -n "${hold_pid:-}" ] || return 0
  kill "$hold_pid"; wait "$hold_pid" 2> /dev/null || true
  hold_pid=""; held
}
# held [super|ctrl|alt]     what the kernel would say is down (evdev codes), for a
#                           loft-kwin that reads it from LOFT_DEV_HELD_KEYS: a
#                           virtual keyboard has no kernel device. hold, release and
#                           keys call it; a loft-kwin without that ignores the file.
held() {
  local c=""
  case "${1:-}" in super) c=125 ;; ctrl) c=29 ;; alt) c=56 ;; esac
  echo "$c" > "$held_file.new"; mv "$held_file.new" "$held_file"
}
# keys LINE...              one timed run of loft-input script lines on one
#                           keyboard: keys 'keydown super' 'key Tab' 'keyup super'
keys() {
  local rc=0
  printf '%s\n' "$@" > "$art/keys.txt"
  case "$1" in keydown\ *) held "${1#keydown }" ;; esac
  "$input_bin" --session "$session" script "$art/keys.txt" || rc=$?
  held; return "$rc"
}
# spawn CMD...              start CMD among the session's processes
spawn() { "$input_bin" --session "$session" spawn "$@"; }
# app NAME                  open a terminal with app id NAME and wait for its focus
app() {
  spawn "$foot" --app-id="$1" --title="$1" sleep 600
  wait_until 15 active "$1"
}
# active CLASS              that window has the focus
active() { window_open "^$1"$'\t.*\tactive$'; }
# The app switcher: the shell's one surface centred on the (1600x1000) screen.
switcher_open() {
  local w; w="$(windows)" || return 1
  awk -F'\t' '$1 == "quickshell" { split($3, g, ","); x = g[1] * 2 + g[3] - 1600; y = g[2] * 2 + g[4] - 1000
    if (g[3] < 1600 && x * x <= 4 && y * y <= 4) f = 1 } END { exit !f }' <<< "$w"
}
switcher_closed() { windows > /dev/null && ! switcher_open; }
# ipc TARGET FUNCTION [ARG...]   the shell's IPC; prints the reply. Fails on an
# unknown target or function too (quickshell's own exit code is 0 for those).
ipc() {
  local r
  r="$(in_session timeout 5 quickshell ipc --pid "$shell_own_pid" call "$@" 2>&1)" || die "ipc $*: $r" || return 1
  case "$r" in "Target not found."* | "Function not found."*) die "ipc $*: $r"; return 1 ;; esac
  printf '%s\n' "$r"
}
# windows                   KWin's windows, layer surfaces included, one per line:
#                           CLASS<TAB>TITLE<TAB>X,Y,W,H<TAB>active|-
windows() {
  local tag; tag="E2EWIN-$RANDOM$RANDOM"
  echo "for (const w of workspace.stackingOrder) print('$tag ' + w.resourceClass + '\t' + w.caption + '\t' + ['x', 'y', 'width', 'height'].map(k => Math.round(w.frameGeometry[k])).join(',') + '\t' + (w.active ? 'active' : '-')); print('$tag END');" > "$art/windows.js"
  local s=(in_session qdbus org.kde.KWin /Scripting)
  "${s[@]}" org.kde.kwin.Scripting.loadScript "$art/windows.js" "$tag" > /dev/null || return 1
  "${s[@]}" org.kde.kwin.Scripting.start > /dev/null
  local i log=""
  for i in 1 2 3 4 5 6 7 8 9 10; do
    log="$(session_log | grep -a "$tag ")"
    case "$log" in *"$tag END"*) break ;; esac
    sleep 0.1
  done
  "${s[@]}" org.kde.kwin.Scripting.unloadScript "$tag" > /dev/null
  case "$log" in *"$tag END"*) ;; *) return 1 ;; esac
  sed "s/^.*$tag //" <<< "$log" | grep -vx END
}
# window_open REGEX         a window whose line in `windows` matches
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
# plug NAME WxH             a second display, right of the first; unplug NAME takes
#                           it away. Needs a virtual display from KWin:
#                           # session: --kwin-env KWIN_WAYLAND_NO_PERMISSION_CHECKS=1
plug() {
  in_session python3 "$here/virtual_display.py" "$1" "${2%x*}" "${2#*x}" > "$art/display-$1" 2>&1 &
  wait_until 10 grep -q '^created' "$art/display-$1" || { cat "$art/display-$1"; return 1; }
  wait_until 20 window_open "^quickshell"$'\t\t'"1600,0,${2%x*},30"$'\t' # its menu bar
}
unplug() {
  kill "$(head -1 "$art/display-$1")"
  wait_until 20 window_closed $'\t1600,0,'
}
# children_cpu              CPU seconds of the shell's ended child processes so far
children_cpu() { awk -v hz="$(getconf CLK_TCK)" '{ sub(/.*\) /, ""); print ($14 + $15) / hz }' "/proc/$shell_pid/stat"; }
# at_most MAX N             N is a number, and no more than MAX
at_most() { awk -v m="$1" -v n="$2" 'BEGIN { exit !(n ~ /^[0-9.]+$/ && n + 0 <= m + 0) }' || die "$2 is more than $1"; }
# assert COMMAND...         assert_eq WANT GOT
assert() { "$@" > /dev/null || die "assertion failed: $*"; }
assert_eq() { [ "$1" = "$2" ] || die "expected '$1', got '$2'"; }
# shot FILE.png             screenshot of the session
shot() { [ -n "${input_bin:-}" ] && "$(dirname "$input_bin")/loft-shot" --session "$session" --out "$1" > /dev/null 2>&1; }
