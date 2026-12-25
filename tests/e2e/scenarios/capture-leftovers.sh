# An area capture keeps no picture of the screen in memory: not when it is
# taken, not when it is cancelled, not when a color is picked.
frames() { find "$XDG_RUNTIME_DIR/loft-dev-$session/run/loft-capture" -name 'frozen-*' 2> /dev/null | wc -l; }
none() { [ "$(frames)" = 0 ]; }
some() { [ "$(frames)" -gt 0 ]; }
state="$(sed -n 's/^LOFT_STATE_DIR=//p' "$(session_env)")"
mkdir -p "$state/overrides" "$art/shots"
printf '{"screenshotDir":"%s"}\n' "$art/shots" > "$state/overrides/capture.json"
sleep 1
"$input_bin" --session "$session" move 700 500 # the first one is lost
for how in area color; do
  ipc capture "$how"; wait_until 10 some; sleep 1.5
  if [ "$how" = area ]; then "$input_bin" --session "$session" drag 500 400 800 600; else click 700 500; fi
  wait_until 10 none
done
[ "$(find "$art/shots" -name '*.png' -size +0 | wc -l)" = 1 ] || die "the capture was not saved"
ipc capture area; wait_until 10 some; sleep 1
ipc capture cancel
wait_until 10 none
