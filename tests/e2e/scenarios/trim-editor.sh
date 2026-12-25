# The recording editor shows its first frame, stays on its display with what was
# set in it when the focus goes to another one, and leaves no frames behind.
# session: --output-count 2
editor_at() { window_open $'^quickshell\t\t'"$1"$',200,760,600\t'; }
frames() { in_session sh -c 'ls "$XDG_RUNTIME_DIR/loft-capture" 2> /dev/null' | grep -c '^edit-' || true; }
frames_are() { [ "$(frames)" = "$1" ]; }

in_session ffmpeg -v error -f lavfi -i testsrc=duration=10:size=640x360:rate=10 -y "$art/clip.mp4"
# One window on each display; `focus` clicks its title bar.
app e2e-b
in_session qdbus org.kde.kglobalaccel /component/kwin invokeShortcut "Window to Next Screen"
wait_until 10 window_open $'^e2e-b\t.*\t(1[6-9]|2)[0-9]{2,3},'
"$input_bin" --session "$session" move 700 900; "$input_bin" --session "$session" move 300 900
app e2e-a
focus() {
  local g; g="$(windows | awk -F'\t' -v c="$1" '$1 == c { print $3 }')"
  IFS=, read -r x y _ <<< "$g"
  "$input_bin" --session "$session" move $((x + 60)) $((y + 40)); click $((x + 60)) $((y + 12))
  wait_until 5 active "$1"
}
windows | grep e2e-
focus e2e-a
ipc capture edit "$art/clip.mp4"
wait_until 10 editor_at 420
wait_until 10 frames_are 1
"$input_bin" --session "$session" move 900 400
"$input_bin" --session "$session" drag 438 678 700 678 --duration 2000 # the start mark
sleep 2
assert_eq 1 "$(frames)"
focus e2e-b
sleep 1
shot "$art/moved.png"
assert editor_at 420
"$input_bin" --session "$session" move 1000 700; "$input_bin" --session "$session" move 1066 767; click 1066 767 # Cancel
wait_until 10 frames_are 0
