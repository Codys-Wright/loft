# ⌘Q on a busy machine: the shortcut's own command comes too late, but the shell
# has long done the work. A tap closes one window, not the next one too, and a
# protected app stays.
in_session sh -c 'f="$LOFT_STATE_DIR/overrides/everyday.json"; jq ".quit.protect = [\"guarded\"] | .quit.holdMs = 700" "$f" > "$f.new" && mv "$f.new" "$f"'
# The shortcut's `quickshell ipc` takes a second to start.
slow="$art/quickshell"
cat > "$slow" << EOF
#!$BASH
echo late >> "$art/late"; sleep 1; exec quickshell "\$@"
EOF
chmod +x "$slow"
sed -i "s|quickshell|$slow|" "$XDG_RUNTIME_DIR/loft-dev-$session/run/loft/plasma-keys/actions/"quit*
sleep 1

app other
app guarded
press super+q
wait_until 10 test -s "$art/late"
sleep 3
assert window_open '^guarded'

app plain
press super+q
wait_until 5 window_closed '^plain'
wait_until 10 eval '[ "$(wc -l < "$art/late")" -ge 2 ]'
sleep 3
assert window_open '^guarded'
assert window_open '^other'

# The shell hangs: the command closes the window, and the shell, awake again,
# doesn't close the next one for the same keypress.
sleep 10 # the last ⌘Q the shell heard is over
app plain
kill -STOP "$shell_pid"
press super+q
sleep 3
kill -CONT "$shell_pid"
wait_until 10 window_closed '^plain'
sleep 3
assert window_open '^guarded'
assert window_open '^other'
