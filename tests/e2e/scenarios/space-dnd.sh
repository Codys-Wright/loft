# A Space's Do Not Disturb counts from the moment it is set in Settings, not
# from the next switch to the Space, and gives back what was there before.
dnd() { [ "$(ipc notifications dnd)" = "$1" ]; }
home="$(sed -n 's/^HOME=//p' "$(session_env)")"
[ -n "$home" ] && [ "$home" != "$HOME" ] || die "no scratch home"
space="$home/Documents/Loft/Spaces/e2e.json"
# What the editor writes for the Space of the current Activity.
save() {
  mkdir -p "${space%/*}"
  printf '{"kind":"space","id":"e2e","name":"E2E","icon":"x","niri":false,"displays":{},"activity":"%s"%s}\n' "$activity" "$1" > "$space"
  ipc spaces reload
}
state="$(sed -n 's/^LOFT_STATE_DIR=//p' "$(session_env)")"
mkdir -p "$state/overrides"
echo '{"features": {"spaces": true}}' > "$state/overrides/shell.json"
wait_until 15 eval '[ -n "$(ipc spaces active)" ]'
activity="$(ipc spaces active)"
save ''
wait_until 15 eval '[ "$(ipc spaces active)" = e2e ]'
assert dnd off

save ',"focus":{"dnd":true}'
wait_until 10 dnd on
save ''
wait_until 10 dnd off

# Turned off by hand it stays off, whatever is read again.
save ',"focus":{"dnd":true}'
wait_until 10 dnd on
ipc notifications toggleDnd
ipc spaces reload
sleep 3
assert dnd off

# Do Not Disturb the user had on stays on.
save ''
sleep 2
ipc notifications toggleDnd
save ',"focus":{"dnd":true}'
sleep 2
save ''
sleep 3
assert dnd on
