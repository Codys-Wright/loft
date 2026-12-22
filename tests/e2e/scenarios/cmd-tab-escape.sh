# Escape while Super is held closes the switcher and changes nothing.
# known-failing: KDE's Meta+Esc opens System Monitor, Escape never reaches the switcher
app e2e-a; app e2e-b
keys 'keydown super' 'key Tab' 'wait 4000' 'key Escape' 'wait 4000' 'keyup super' &
keys_pid=$!
wait_until 4 switcher_open
wait_until 8 switcher_closed
wait "$keys_pid"
sleep 1
assert switcher_closed
assert active e2e-b
assert window_closed systemmonitor
