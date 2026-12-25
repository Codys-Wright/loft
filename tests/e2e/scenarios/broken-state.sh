# A state file broken by a crash, a full disk or a hand edit is kept as
# <file>.broken before the shell saves over it: settings (ConfigFile) and
# data the user builds up (JsonStore).
state="$(in_session sh -c 'echo "${LOFT_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/loft}"')"
case "$state" in "" | "$HOME/.local/state/loft") die "not the session's state: $state" ;; esac
valid() { jq -e . "$1"; }

settings="$state/overrides/shell.json"
wait_until 10 valid "$settings"
ipc performancemode set performance
wait_until 10 jq -e '.performance.mode == "performance"' "$settings"
printf '{"dock": {"pinned": ["mine"' > "$settings"
sleep 1
ipc performancemode set off
wait_until 10 valid "$settings"
assert grep -q mine "$settings.broken"
assert_eq 1 "$(find "$state/overrides" -name '*.broken*' | wc -l)"

ipc scratchpad addLine "first line"
notes=""
found() { notes="$(grep -rl 'first line' "$state" --include='*.json' | head -1)"; [ -n "$notes" ]; }
wait_until 10 found; found
printf '{"notes": [{"text": "a year of notes' > "$notes"
sleep 1
ipc scratchpad addLine "second line"
wait_until 10 valid "$notes"
assert grep -q "a year of notes" "$notes.broken"
assert grep -q "second line" "$notes"
