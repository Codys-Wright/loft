# Paste as Plain Text (⌘⇧⌥V) with a key of it still down: the paste waits for
# the release. Sent under Alt, the app got Ctrl+Alt+V, and pasted nothing.
spawn "$foot" --app-id=foot --title=paste sh -c "stty raw -echo; exec cat > '$art/typed'"
wait_until 15 active foot
spawn sh -c 'printf plain | wl-copy'
wait_until 5 in_session timeout 5 wl-paste -l

hold alt
ipc clipboard pastePlain
sleep 1
assert_eq "" "$(cat "$art/typed")"
release
wait_until 5 test -s "$art/typed"
sleep 0.5
assert_eq plain "$(cat "$art/typed")"
