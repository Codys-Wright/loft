# "Copy to clipboard" off: no screenshot touches the clipboard, a window's
# neither (it is copied elsewhere than the rest). On: each is copied.
state="$(sed -n 's/^LOFT_STATE_DIR=//p' "$(session_env)")"
mkdir -p "$state/overrides"
setting() {
  printf '{"copyToClipboard":%s,"showThumbnail":false,"screenshotDir":"%s"}\n' "$1" "$art/shots" > "$state/overrides/capture.json"
  sleep 1
}
offers() { in_session timeout 5 wl-paste -l | grep -qx "$1"; }
shots() { [ "$(find "$art/shots" -name '*.png' -size +0 | wc -l)" = "$1" ]; }
marker() { spawn sh -c 'printf marker | wl-copy'; wait_until 5 offers text/plain; }
mkdir -p "$art/shots"
app e2e-shot

n=0
for what in window screen; do
  setting false
  marker
  ipc capture "$what"
  n=$((n + 1)); wait_until 10 shots "$n"
  sleep 2
  offers text/plain || die "a $what screenshot replaced the clipboard"
  setting true
  ipc capture "$what"
  wait_until 10 offers image/png
  n=$((n + 1)); assert shots "$n"
done
