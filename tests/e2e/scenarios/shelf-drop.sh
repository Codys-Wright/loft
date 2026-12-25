# "Slide out while dragging": a file dragged to the screen's edge slides the
# shelf out, and lands in it when it's let go there.
# session: --kwin-env KWIN_WAYLAND_NO_PERMISSION_CHECKS=1
state="$(sed -n 's/^LOFT_STATE_DIR=//p' "$(session_env)")"
mkdir -p "$state/overrides" "$art/shots"
printf '{"showThumbnail":true,"copyToClipboard":false,"screenshotDir":"%s"}\n' "$art/shots" > "$state/overrides/capture.json"
parked() { [[ "$(ipc shelf list)" == *"$art/shots/"* ]]; }

for edge in right left; do
  printf '{"shelf":{"edge":"%s","revealOnDrag":true}}\n' "$edge" > "$state/overrides/clipboard.json"
  ipc shelf clear
  ipc shelf close
  sleep 1
  ipc capture screen
  sleep 5 # its thumbnail, at the bottom right
  if [ "$edge" = right ]; then x=1598 in=1480; else x=1 in=120; fi
  "$input_bin" --session "$session" script <<EOF
move 1470 880
wait 200
down left 1480 900
wait 200
move 1470 860
wait 200
move 800 600
wait 200
move $((x > 800 ? 1560 : 60)) 540
wait 200
move $x 515
wait 1200
move $in 500
wait 400
move $((in - 10)) 480
wait 600
up left
EOF
  wait_until 10 parked || die "$edge edge: the drop was lost"
done
