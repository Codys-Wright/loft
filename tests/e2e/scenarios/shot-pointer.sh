# "Show mouse pointer" counts for an area capture too, not just for a screen's
# or a window's.
# session: --kwin-env KWIN_WAYLAND_NO_PERMISSION_CHECKS=1
state="$(sed -n 's/^LOFT_STATE_DIR=//p' "$(session_env)")"
mkdir -p "$state/overrides" "$art/shots"
overlays() { windows | grep -c $'^quickshell\t\t0,0,1600,1000\t' || true; }
none="$(overlays)"
selecting() { [ "$(overlays)" -gt "$none" ]; }
shots() { [ "$(find "$art/shots" -name '*.png' -size +0 | wc -l)" = "$1" ]; }

# An area around the pointer, over a window that doesn't change: NAME.png.
area() {
  printf '{"copyToClipboard":false,"showThumbnail":false,"showPointer":%s,"screenshotDir":"%s"}\n' "$2" "$art/shots" > "$state/overrides/capture.json"
  sleep 1
  "$input_bin" --session "$session" move 800 500
  sleep 0.5
  ipc capture area
  wait_until 10 selecting
  sleep 0.5
  "$input_bin" --session "$session" drag 760 460 840 540
  wait_until 10 shots 1
  sleep 0.5
  mv "$art/shots/"*.png "$art/$1.png"
}
app e2e-pointer
area off false
area off-again false
area on true
cmp -s "$art/off.png" "$art/off-again.png" || die "the window changed by itself: nothing to compare"
! cmp -s "$art/off.png" "$art/on.png" || die "no pointer in the area capture"
