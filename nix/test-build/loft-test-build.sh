# loft-test-build — put the running Loft desktop on this build, and back.
# Packaged by package.nix (writeShellApplication: bash, `set -euo pipefail`,
# linted).
#
#   loft-test-build switch   the shell, loft-kwin, `loft`, the shortcuts and the
#                            keyboard layer run from this build
#   loft-test-build revert   exactly what ran before the switch, with its files
#   loft-test-build status
#
# Only runtime systemd drop-ins (/run/user/UID/systemd/user/UNIT.d) change what
# the units run: the installed Loft isn't touched, and a reboot runs it again.
# KWin itself keeps running, with the title-bar plugin it was started with.
#
# Before the switch, every file Loft writes is copied to
# ~/.local/share/loft-test-build/backup; `revert` puts back each one that
# differs. What was made while testing and isn't a setting (NEWEST) stays.
# The work runs in a transient user unit, so closing the terminal, or this
# script being killed, can't leave the desktop half switched: a switch that
# doesn't finish reverts itself.

rt="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
units="$rt/systemd/user"
dir="$HOME/.local/share/loft-test-build"
backup="$dir/backup"
log="$dir/log"
files="@FILES@"
conf=zz-loft-test.conf
bin="$rt/loft-test-build-bin"
health="${LOFT_TEST_BUILD_TIMEOUT:-60}"
services=(loft-plasma-shell.service loft-plasma-keys.service loft-plasma-launcher.service)
shell=${services[0]}
fallback=loft-plasma-fallback.service

# What Loft writes, under $HOME. Directories whole, except LEAVE.
paths=(
  .local/state/loft .config/loft
  .config/kdeglobals .config/kwinrc .config/kwinrulesrc .config/kglobalshortcutsrc
  .config/kscreenlockerrc .config/powerdevilrc .config/kcminputrc .config/kxkbrc
  .config/plasmarc .config/dolphinrc .config/Trolltech.conf .config/Kvantum
  .config/gtk-3.0 .config/gtk-4.0 .config/gtkrc .config/gtkrc-2.0 .gtkrc-2.0
  .config/xsettingsd .local/share/color-schemes
  .local/share/loft/spotify/spicetify .local/share/loft/spotify/app/Apps/xpui/colors.css
)
# Not settings: the newest copy stays when reverting (<state>/…).
newest=(scratchpad.json snippets.json shelf.json clipboard app-usage.json timers.json cache greeter-sync.log)

say() { echo "loft-test-build: $*"; }
die() { say "$*" >&2; exit 1; }
sctl() { systemctl --user "$@"; }
phase() { if [ $# -gt 0 ]; then echo "$1" > "$dir/phase"; else cat "$dir/phase" 2>/dev/null || echo off; fi; }
on() { [ -e "$units/$shell.d/$conf" ]; }
prop() { sctl show "$1" -P "$2"; }
marker="$rt/loft/plasma-session"

# ── files ───────────────────────────────────────────────────────────────────

copy() { # DEST: the files as they are now
  local p
  mkdir -p "$1"
  for p in "${paths[@]}"; do
    [ -e "$HOME/$p" ] || [ -L "$HOME/$p" ] || continue
    mkdir -p "$1/$(dirname "$p")"
    rsync -a "$HOME/$p" "$1/$(dirname "$p")/"
  done
  dconf read /org/gnome/desktop/interface/color-scheme > "$1/color-scheme" 2>/dev/null || true
}

# Paths (under $HOME) that differ from the copy in $1.
differing() {
  local p
  for p in "${paths[@]}"; do
    # Links compare as links: `current` is one.
    diff -rq --no-dereference "$1/$p" "$HOME/$p" 2>/dev/null >&2 || {
      [ -e "$1/$p" ] || [ -L "$1/$p" ] || [ -e "$HOME/$p" ] || [ -L "$HOME/$p" ] || continue
      echo "$p"
    }
  done
}

restore() { # FROM: put back what differs
  local p n keep=()
  for n in "${newest[@]}"; do keep+=(--exclude "/$n"); done
  while IFS= read -r p; do
    if [ ! -e "$1/$p" ] && [ ! -L "$1/$p" ]; then
      say "  removing ~/$p (it wasn't there)"
      rm -rf -- "${HOME:?}/$p"
    elif [ -d "$1/$p" ] && [ ! -L "$1/$p" ]; then
      say "  restoring ~/$p/"
      if [ "$p" = .local/state/loft ]; then
        rsync -a --checksum --delete "${keep[@]}" "$1/$p/" "$HOME/$p/"
      else
        rsync -a --checksum --delete "$1/$p/" "$HOME/$p/"
      fi
    else
      say "  restoring ~/$p"
      rsync -a --checksum "$1/$p" "$HOME/$(dirname "$p")/"
    fi
  done < <(differing "$1")
  p=$(cat "$1/color-scheme" 2>/dev/null || true)
  if [ -n "$p" ] && [ "$(dconf read /org/gnome/desktop/interface/color-scheme)" != "$p" ]; then
    say "  restoring the GTK color scheme ($p)"
    dconf write /org/gnome/desktop/interface/color-scheme "$p"
  fi
}

# KWin, its screen locker and PowerDevil read their files again.
reread() {
  qdbus org.kde.KWin /KWin org.kde.KWin.reconfigure >/dev/null 2>&1 || say "KWin didn't answer"
  busctl --user --timeout=5 call org.freedesktop.ScreenSaver /ScreenSaver org.kde.screensaver configure >/dev/null 2>&1 \
    || say "the screen locker didn't answer (it reads its file at the next login)"
  busctl --user --timeout=5 call org.kde.Solid.PowerManagement /org/kde/Solid/PowerManagement org.kde.Solid.PowerManagement refreshStatus >/dev/null 2>&1 \
    || say "PowerDevil didn't answer (it reads its file when it starts)"
}

power() { # what the power settings say, for the user to read
  local f="$HOME/.local/state/loft/overrides/lock-sleep.json"
  [ -r "$f" ] || { say "no $f yet"; return 0; }
  jq -r 'def t: if . == 0 then "never" else "\(. / 60) min" end;
    "  plugged in:  dim \(.idle.dim.ac|t), lock \(.idle.lock.ac|t), displays off \(.idle.displayOff.ac|t), sleep \(.idle.sleep.ac|t)",
    "  on battery:  dim \(.idle.dim.battery|t), lock \(.idle.lock.battery|t), displays off \(.idle.displayOff.battery|t), sleep \(.idle.sleep.battery|t)",
    "  power button: \(.powerButton.ac); critical battery (\(.battery.criticalPercent)%): \(.battery.criticalAction)"' "$f"
}

# ── units ───────────────────────────────────────────────────────────────────

# A crashing Loft hands the session to Plasma's shell (OnFailure). Not while
# this script works: it goes back to the installed Loft itself, and the
# handover would stop that one.
hold() {
  mkdir -p "$units/$fallback.d"
  printf '[Service]\nExecStart=\nExecStart=%s\n' "$(type -P true)" > "$units/$fallback.d/zzz-loft-test-hold.conf"
  sctl daemon-reload
}
unhold() {
  rm -f "$units/$fallback.d/zzz-loft-test-hold.conf"
  rmdir "$units/$fallback.d" 2>/dev/null || true
  sctl daemon-reload
}

stop_all() {
  local u
  sctl stop "${services[@]}" || true
  for u in "${services[@]}" "$fallback"; do sctl reset-failed "$u" 2>/dev/null || true; done
}

procs() { # the shell's processes
  local g
  g=$(prop "$shell" ControlGroup)
  [ -n "$g" ] && cat "/sys/fs/cgroup$g/cgroup.procs" 2>/dev/null
}

# "ok", or what isn't. $1: pid and restarts from the last look, to see restarts.
unhealthy() {
  local pid p found="" u
  for u in "$shell" loft-plasma-keys.service; do
    [ "$(prop "$u" ActiveState)" = active ] || { echo "$u is $(prop "$u" ActiveState) ($(prop "$u" SubState))"; return; }
  done
  pid=$(prop "$shell" MainPID)
  timeout 5 quickshell ipc --pid "$pid" show 2>/dev/null | grep -q "^target theme" || { echo "the shell doesn't answer"; return; }
  for p in $(procs); do
    case "$(readlink "/proc/$p/exe")" in */loft-kwin | */.loft-kwin-wrapped) found=1 ;; esac
  done
  [ -n "$found" ] || { echo "loft-kwin isn't running"; return; }
  [ "$(timeout 5 qdbus org.kde.KWin /Scripting org.kde.kwin.Scripting.isScriptLoaded loft-keys 2>/dev/null)" = true ] \
    || { echo "KWin doesn't have Loft's shortcuts"; return; }
}

# Healthy for 10 s in a row, on the same process, within $health seconds.
wait_healthy() {
  local start=$SECONDS since="" last="" now why="" shown="" n
  while [ $((SECONDS - start)) -lt "$health" ]; do
    n=$(prop "$shell" NRestarts)
    # systemd starts it at most 3 times a minute; two crashes are enough.
    [ "${n:-0}" -lt 2 ] || { say "the shell crashed $n times"; return 1; }
    [ "$(prop "$shell" ActiveState)" != failed ] || { say "the shell failed to start"; return 1; }
    why=$(unhealthy)
    now="$(prop "$shell" MainPID)"
    if [ -n "$why" ]; then
      since=""
      [ "$why" = "$shown" ] || say "  waiting: $why"
      shown=$why
    elif [ -z "$since" ] || [ "$now" != "$last" ]; then
      since=$SECONDS
    elif [ $((SECONDS - since)) -ge 10 ]; then
      say "healthy after $((SECONDS - start)) s: the shell (pid $now), loft-kwin, shortcuts and keyboard layer run"
      return 0
    fi
    last=$now
    sleep 1
  done
  say "not healthy after $health s: ${why:-it did not stay up for 10 s}"
  return 1
}

install_test() {
  local f u
  for f in "$files"/dropins/*; do
    u=${f##*/}
    mkdir -p "$units/$u.d"
    # A copy: the store path may go once a newer build replaces this one.
    install -m 644 "$(readlink -f "$f")" "$units/$u.d/$conf"
  done
  # Atlas adds its push-to-talk key as a second xremap config. Keep its
  # ExecStart after ours; the original name sorts before zz-loft-test.conf.
  # Revert restores the unmodified drop-in under its original name.
  local keys=loft-plasma-keys.service.d
  if [ -f "$backup/dropins/$keys/99-atlas-voice.conf" ]; then
    install -m 644 "$backup/dropins/$keys/99-atlas-voice.conf" "$units/$keys/zzz-atlas-voice.conf"
  fi
  mkdir -p "$bin"
  for f in "$files"/bin/*; do
    u=${f##*/}
    ln -sfn "$(readlink -f "$f")" "$bin/$u"
    # Dangling (and so skipped) after a reboot.
    if [ ! -e "$HOME/.local/bin/$u" ] || [ "$(readlink "$HOME/.local/bin/$u")" = "$bin/$u" ]; then
      mkdir -p "$HOME/.local/bin"
      ln -sfn "$bin/$u" "$HOME/.local/bin/$u"
    else
      say "$HOME/.local/bin/$u is yours: a terminal keeps running that one"
    fi
  done
  sctl daemon-reload
}

remove_test() {
  local f u
  rm -f "$units/loft-plasma-keys.service.d/zzz-atlas-voice.conf"
  for f in "$units"/*.d/"$conf"; do
    [ -e "$f" ] || continue
    rm -f "$f"
    rmdir "$(dirname "$f")" 2>/dev/null || true
  done
  for f in "$HOME"/.local/bin/*; do
    if [ -L "$f" ]; then
      u=$(readlink "$f")
      [ "${u#"$bin"/}" = "$u" ] || rm -f "$f"
    fi
  done
  rm -rf "$bin"
}

# ── the verbs' work (in the transient unit) ─────────────────────────────────

do_switch() {
  local u d pre
  if [ -e "$backup/complete" ]; then
    say "keeping the backup from $(cat "$backup/complete"): revert goes back to that"
    phase switching
    hold
    say "stopping Loft"
    stop_all
  else
    rm -rf "$backup"
    mkdir -p "$backup/dropins"
    say "copying Loft's and KDE's files to $backup"
    copy "$backup/running"
    for d in "$units"/loft-plasma-*.d "$units"/plasma-plasmashell.service.d; do
      if [ -d "$d" ]; then
        cp -a "$d" "$backup/dropins/"
        say "  saved $(basename "$d"): $(find "$d" -type f -printf "%f ")"
      fi
    done
    for u in "${services[@]}"; do [ "$(prop "$u" ActiveState)" != active ] || echo "$u"; done > "$backup/active"
    phase switching
    hold
    # Stopped, Loft has given KDE its own values back: this copy is the one to
    # restore, the installed Loft applies its own again when it starts.
    say "stopping the installed Loft"
    stop_all
    copy "$backup/stopped"
    date '+%F %T' > "$backup/complete"
  fi
  # The runtime drop-ins that run another Loft (hermes.conf, …) step aside.
  for d in "$units"/loft-plasma-*.d "$units"/plasma-plasmashell.service.d; do
    if [ -d "$d" ]; then rm -rf "$d"; fi
  done
  say "installing the test build's drop-ins in $units"
  install_test
  hold
  # The theme, rendered by this build, before the clock starts.
  pre=$(sed -n 's/^ExecStartPre=\(.\+\)/\1/p' "$units/$shell.d/$conf" | tail -n1)
  say "rendering the theme with the test build"
  "$pre" >/dev/null 2>&1 || true
  say "starting the test build (going back by itself unless it is healthy within $health s)"
  sctl start --no-block "${services[@]}"
  if ! wait_healthy; then
    journalctl --user -u "$shell" -n 25 --no-pager -o cat || true
    say "going back to the installed Loft"
    do_revert
    return 1
  fi
  unhold
  phase on
  echo "@REV@" > "$dir/rev"
  say "the test build runs: $(cat "$dir/rev")"
  say "Loft now owns the power and lock settings (Settings > Lock & Sleep), taken over from what was in effect:"
  power
  say "to go back: $dir/result/bin/loft-test-build revert"
}

do_revert() {
  local d p left
  [ -e "$backup/complete" ] || [ -d "$backup/dropins" ] || die "nothing to go back to ($backup is missing)"
  phase reverting
  hold
  say "stopping Loft"
  stop_all
  if [ -e "$marker.plasma" ]; then
    say "Plasma's shell had taken over: stopping it"
    sctl stop plasma-plasmashell.service || true
    rm -f "$marker.plasma"
  fi
  say "restoring the drop-ins"
  remove_test
  for d in "$units"/loft-plasma-*.d "$units"/plasma-plasmashell.service.d; do
    if [ -d "$d" ]; then rm -rf "$d"; fi
  done
  mkdir -p "$units"
  cp -a "$backup/dropins/." "$units/"
  hold
  if [ -e "$backup/complete" ]; then
    rm -rf "$dir/after-test"
    copy "$dir/after-test"
    say "restoring files (as the test build left them: $dir/after-test)"
    restore "$backup/stopped"
    reread
  fi
  say "starting the installed Loft"
  # shellcheck disable=SC2046
  sctl start --no-block $(cat "$backup/active")
  health=90
  if wait_healthy; then
    unhold
    left=$(differing "$backup/running" | grep -v '^\.local/state/loft$' || true)
    if [ -n "$left" ]; then
      say "back; these differ from before the switch:"
      while IFS= read -r p; do
        say "  ~/$p"
        diff -r --no-dereference "$backup/running/$p" "$HOME/$p" | head -n 12 || true
      done <<< "$left"
    else
      say "back: every file is as it was before the switch"
    fi
    rm -rf "$dir/backup.last"
    mv "$backup" "$dir/backup.last"
    phase off
  else
    say "the installed Loft isn't healthy yet; the backup stays in $backup"
    say "try: systemctl --user restart ${services[*]}"
    unhold
    phase failed
    if [ "$(prop "$shell" ActiveState)" != active ]; then
      say "starting Plasma's shell meanwhile"
      sctl start "$fallback" || true
    fi
    return 1
  fi
}

# The transient unit's ExecStopPost: only a verb that was cut short.
do_rescue() {
  case "$(phase)" in
    switching | reverting)
      say "that was cut short: going back"
      do_revert
      ;;
  esac
}

# Run a verb in its own unit and follow its log.
detach() {
  local unit=loft-test-build self pid
  self=$(readlink -f "$0")
  mkdir -p "$dir"
  if [ "$(prop $unit.service ActiveState)" != inactive ]; then
    sctl reset-failed $unit.service 2>/dev/null || true
    case "$(prop $unit.service ActiveState)" in inactive | failed) ;; *) die "already working (log: $log)" ;; esac
  fi
  : > "$log"
  tail -n +1 -f "$log" &
  pid=$!
  # shellcheck disable=SC2064
  trap "kill $pid 2>/dev/null || true" EXIT
  local code=0
  systemd-run --user --quiet --wait --collect --unit=$unit --description="Loft test build: $1" \
    -p "StandardOutput=append:$log" -p "StandardError=append:$log" -p TimeoutStopSec=300 \
    -p "ExecStopPost=$self _rescue" --setenv="LOFT_TEST_BUILD_TIMEOUT=$health" \
    "$self" "_$1" || code=$?
  sleep 0.5
  return $code
}

case "${1:-}" in
  switch)
    [ "$(id -u)" != 0 ] || die "run it as the desktop's user"
    if ! on; then
      [ "$(prop "$shell" ActiveState)" = active ] \
        || die "Loft isn't running as this Plasma session's shell ($shell is $(prop "$shell" ActiveState))"
    fi
    detach switch
    ;;
  revert)
    [ -d "$backup/dropins" ] || die "not switched: nothing to go back to"
    detach revert
    ;;
  status)
    say "$(phase)$(on && echo ", drop-ins installed" || true)$([ -r "$dir/rev" ] && echo ", last switched to $(cat "$dir/rev")")"
    say "this build: @REV@"
    [ ! -e "$backup/complete" ] || say "backup from $(cat "$backup/complete") in $backup"
    for u in "${services[@]}"; do printf '  %-30s %s\n' "$u" "$(prop "$u" ActiveState)"; done
    if [ "$(phase)" = on ] && ! on; then
      say "the drop-ins are gone (a reboot): the installed Loft runs on the test build's files; run revert"
    fi
    ;;
  _switch) do_switch ;;
  _revert) do_revert ;;
  _rescue) do_rescue ;;
  *)
    echo "usage: loft-test-build switch | revert | status" >&2
    exit 2
    ;;
esac
