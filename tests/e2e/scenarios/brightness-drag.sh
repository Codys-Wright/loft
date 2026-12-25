# With two displays, each one's slider can be dragged all the way: the panel
# lists them anew at every step.
# session: --kwin-env LOFT_FAKE_BRIGHTNESS=1
value() { ipc brightness get | jq -r '.[0].value * 100 | round'; }
ipc extras display
sleep 2
assert_eq 70 "$(value)"
"$input_bin" --session "$session" move 1400 500
"$input_bin" --session "$session" drag 1360 127 1530 127
sleep 1
shot "$art/after.png"
assert_eq 90 "$(value)"
