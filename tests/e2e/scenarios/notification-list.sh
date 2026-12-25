# The island's notification list stays where it was scrolled to when one is
# dismissed or a new one comes; at the top, the new one shows. The wheel scrolls
# it to its end before it goes to the next page.
move() { "$input_bin" --session "$session" move "$@"; }
# A notch scrolls 165 px here, near three rows.
wheel() { "$input_bin" --session "$session" scroll "$1" "$2" --at 785 95; sleep 1.5; }
notify() {
  in_session gdbus call --session --dest org.freedesktop.Notifications --object-path /org/freedesktop/Notifications \
    --method org.freedesktop.Notifications.Notify e2e 0 "" "$1" "Body" '[]' '{}' 0 > /dev/null
}
closed() { sed -n 's/.*NotificationClosed (uint32 \([0-9]*\),.*/\1/p' "$art/closed" | paste -sd' '; }
closed_are() { [ "$(closed)" = "$1" ]; }
dismiss() { click 1008 102; wait_until 5 closed_are "$1" || die "dismissed: $(closed), not $1"; sleep 1; } # the × of the last row but one, at the end

ipc notifications toggleDnd # no banners in the way
in_session gdbus monitor --session --dest org.freedesktop.Notifications > "$art/closed" 2>&1 & monitor=$!
trap 'kill $monitor' EXIT
for i in 1 2 3 4 5 6; do notify "Number $i"; done # their ids too
move 800 600
ipc island notifications
sleep 1.5
move 780 90; move 785 95
wheel down 1; wheel down 1 # to the end
move 1005 98; move 1008 102
shot "$art/scrolled.png"
dismiss "2"
notify "Another"
sleep 1
shot "$art/place-kept.png"
dismiss "2 3"

wheel up 1
notify "The newest" # 8
sleep 1
move 1005 60; move 1008 66
shot "$art/top.png"
click 1008 66
wait_until 5 closed_are "2 3 8" || die "dismissed at the top: $(closed)"

notify "One more"; notify "And one" # 9, 10
sleep 1
wheel down 1; wheel down 1 # to the end
wheel down 1 # the next page: no × there
shot "$art/next-page.png"
for y in 66 102 125 160; do click 1008 "$y"; done
sleep 1
assert closed_are "2 3 8"
