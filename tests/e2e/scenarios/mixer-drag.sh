# An app's volume is dragged while another app starts to play (a chime): the
# drag goes on.
play() { in_session pw-cat -p --raw --rate 48000 --channels 2 --format s16 -P "{ application.name=\"$1\" node.name=\"$1\" }" /dev/zero > "$art/$1.log" 2>&1 & }
volume() { in_session pw-dump | jq -r '.[] | select(.info.props["node.name"] == "Radio") | .info.params.Props[0].channelVolumes[0]'; }

play Radio
ipc mixer open
wait_until 10 eval '[ -n "$(volume)" ]'
sleep 2
"$input_bin" --session "$session" move 1300 500
"$input_bin" --session "$session" drag 1416 232 1240 232 --duration 5000 & drag=$!
sleep 2.5
play Chime
wait "$drag"
sleep 1
shot "$art/after.png"
at_most 0.02 "$(volume)" # let go at 14%, which PipeWire stores cubed
