# Control Center from the keyboard and the mouse: open, into a module and back,
# close. In Edit Controls a module can be dragged by its middle too, and goes back
# to its place when Escape ends the editing in the middle of a drag.
layer() { windows | grep -cxP 'quickshell\t\t0,0,1600,1000\t(active|-)' || true; }
none="$(layer)"
open() { [ "$(layer)" -gt "$none" ]; }
closed() { [ "$(layer)" = "$none" ]; }
mode() { [ "$(ipc performancemode get)" "$1" off ]; }
order() { jq -r '[.controlCenter.layout[]?.id | select(. == "performanceMode" or . == "screenshot")] | join(" ")' "$settings"; }
settings="$(sed -n 's/^LOFT_STATE_DIR=//p' "$(session_env)")/overrides/shell.json"

"$input_bin" --session "$session" move 700 500 # a session's first pointer event is lost
press super+a
wait_until 5 open
sleep 1
press Right Down Return # Bluetooth's panel
sleep 1; shot "$art/panel.png"
press Escape; sleep 1
assert open # back in the grid
click 1296 236 # Performance Mode
wait_until 5 mode !=
click 1296 236
click 1296 236
wait_until 5 mode =
press Escape
wait_until 5 closed

# Performance Mode to the empty place at the bottom; Escape comes before the button is up.
ipc controlcenter edit
wait_until 5 open
sleep 1; shot "$art/edit.png"
keys 'move 1296 272' 'wait 300' 'down left' 'wait 200' 'move 1302 278' 'wait 100' 'move 1520 690' 'wait 100' \
  'move 1521 691' 'wait 300' 'key Escape' 'wait 300' 'up left'
sleep 1; shot "$art/escaped.png"
click 1296 236
wait_until 5 mode !=
click 1296 236
click 1296 236
wait_until 5 mode =

# By its middle, onto Screenshot: they change places.
ipc controlcenter edit
sleep 1
keys 'move 1296 236' 'wait 300' 'down left' 'wait 200' 'move 1310 238' 'wait 100' 'move 1340 238' 'wait 100' \
  'move 1378 236' 'wait 300' 'up left'
sleep 1; shot "$art/moved.png"
press Escape
wait_until 5 eval '[ "$(order)" = "screenshot performanceMode" ]'
