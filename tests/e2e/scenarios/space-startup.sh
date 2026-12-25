# "Start its apps: First switch" counts whoever switches: Loft, or KDE's own
# keys for its Activities. Only the first time, and "Only on Open" never.
home="$(sed -n 's/^HOME=//p' "$(session_env)")"
[ -n "$home" ] && [ "$home" != "$HOME" ] || die "no scratch home"
state="$(sed -n 's/^LOFT_STATE_DIR=//p' "$(session_env)")"
mkdir -p "$state/overrides" "$home/Documents/Loft/Spaces"
echo '{"features": {"spaces": true}}' > "$state/overrides/shell.json"
activities() { in_session qdbus org.kde.ActivityManager /ActivityManager/Activities "$@"; }
spaces() { ipc spaces list | jq -r '.[] | select(.linked) | .id' | sort | xargs; }
save() { # ID STARTUP: an Activity, and a Space for it with one app
  local a; a="$(activities AddActivity "$1")"
  printf '{"kind":"space","id":"%s","activity":"%s","name":"%s","startup":"%s","displays":{"main":{"apps":[{"id":"t","exec":["%s","--app-id=e2e-%s","sleep","600"],"match":{"appId":"^e2e-%s$"}}]}}}\n' \
    "$1" "$a" "$1" "$2" "$foot" "$1" "$1" > "$home/Documents/Loft/Spaces/$1.json"
  echo "$a"
}
count() { local w; w="$(windows)" || return 1; [ "$(grep -c "^$1"$'\t' <<< "$w")" = "$2" ]; }
start="$(activities CurrentActivity)"
kde="$(save kde first-activate)"; save loft first-activate; never="$(save never never)"
ipc spaces reload
wait_until 15 eval '[ "$(spaces)" = "kde loft never" ]'

activities SetCurrentActivity "$kde"
wait_until 15 count e2e-kde 1
ipc spaces focus loft
wait_until 15 count e2e-loft 1
activities SetCurrentActivity "$never"
sleep 2
activities SetCurrentActivity "$start"
sleep 1
activities SetCurrentActivity "$kde"
sleep 4
assert count e2e-kde 1
assert count e2e-loft 1
assert count e2e-never 0
