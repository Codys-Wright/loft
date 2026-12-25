# Cleaning Mode keeps keys, KWin's shortcuts and clicks from everything, and
# always ends: by Esc, by the button on screen, by itself.
cleaning() { local s; s="$(ipc cleaning status)" || return 1; [[ "$s" == $1 ]]; }
# Everything the terminal is sent, clicks included (mouse reporting on).
typed="$art/typed"; : > "$typed"
"$input_bin" --session "$session" spawn "$foot" --app-id=e2e-clean --title=e2e-clean \
  sh -c "stty raw -echo; printf '\033[?1000h\033[?1006h'; cat > '$typed'"
wait_until 15 active e2e-clean
type_text before
wait_until 5 grep -q before "$typed"

ipc cleaning start
wait_until 3 cleaning 'on *'
shot "$art/cleaning.png"
type_text secret
press super+w ctrl+alt+t super+space alt+F4
click 800 300
click right 200 200
sleep 2
assert cleaning 'on *'
assert_eq before "$(cat "$typed")"

# Four taps of Esc aren't five, and another key starts the count again.
press Escape Escape Escape Escape a Escape
sleep 3.5
assert cleaning 'on *'
press Escape Escape Escape Escape Escape
wait_until 3 cleaning off
wait_until 5 active e2e-clean
type_text after
wait_until 5 grep -q beforeafter "$typed"

# Holding Esc, then the button (centred, under the text).
ipc cleaning start
wait_until 3 cleaning 'on *'
keys 'keydown Escape' 'wait 3600' 'keyup Escape'
assert cleaning off
ipc cleaning start
wait_until 3 cleaning 'on *'
keys 'move 800 609' 'wait 200' 'down left' 'wait 3600' 'up left'
assert cleaning off

# Nobody at the keyboard: the timer.
state="$(sed -n 's/^LOFT_STATE_DIR=//p' "$(session_env)")"
mkdir -p "$state/overrides"
echo '{"cleaning": {"seconds": 4, "holdSeconds": 3}}' > "$state/overrides/everyday.json"
sleep 1
ipc cleaning start
wait_until 3 cleaning 'on *'
wait_until 6 cleaning off
