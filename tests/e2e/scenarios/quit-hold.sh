# Settings → Everyday, on KDE: a protected app needs ⌘Q held, other apps close
# on a tap, and "Quit on close" ends the process an app leaves behind.
everyday() { # JQ-FILTER: change the settings file, as the page does
  in_session sh -c 'f="$LOFT_STATE_DIR/overrides/everyday.json"; jq "$1" "$f" > "$f.new" && mv "$f.new" "$f"' _ "$1"
  sleep 1
}
gone() { ! test -S "$1"; }

everyday '.quit.protect = ["guarded"] | .quit.holdMs = 700'
app plain
app guarded
press super+q                  # a tap
sleep 2
assert window_open '^guarded'
keys 'keydown super' 'keydown q' 'wait 1500' 'keyup q' 'keyup super'
wait_until 5 window_closed '^guarded'
wait_until 5 active plain
press super+q
wait_until 5 window_closed '^plain'

# A terminal server outlives its last window.
for name in stays ends; do
  spawn "$foot" --server="$art/$name.sock"
  wait_until 10 test -S "$art/$name.sock"
done
everyday '.quit.onClose = ["ends"] | .quit.graceSeconds = 2'
for name in stays ends; do
  spawn "${foot}client" --server-socket="$art/$name.sock" --app-id="$name" --title="$name" sleep 600
  wait_until 15 active "$name"
  press super+q
  wait_until 5 window_closed "^$name"
done
wait_until 8 gone "$art/ends.sock"
assert test -S "$art/stays.sock"
