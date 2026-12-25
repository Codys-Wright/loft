# The camera dot: who has a video device open, found when it is opened and let
# go when it is closed, for devices there at the start and plugged in later.
# The devices are plain files in LOFT_VIDEO_DIR; no camera is touched.
# session: --kwin-env LOFT_VIDEO_DIR=@ART@
holder=""
camera_users() { assert_eq "$1" "$(ipc privacy camera | jq length)"; }
# In the session: its shell only sees processes of its own PID namespace.
hold_open() {
  rm -f "$art/holder"
  spawn sh -c 'echo $$ > "$1.new"; mv "$1.new" "$1"; exec sleep 600 < "$2"' _ "$art/holder" "$1"
  wait_until 5 test -s "$art/holder"
  holder="$(cat "$art/holder")"
}
let_go() { spawn sh -c "kill $holder"; }

camera_users 0
: > "$art/video0"              # plugged in
sleep 2
hold_open "$art/video0"
wait_until 10 camera_users 1
assert_eq "$holder sleep" "$(ipc privacy camera | jq -r '.[0] | "\(.pid) \(.name)"')"
let_go
wait_until 10 camera_users 0

: > "$art/video1"              # a second one, while the first is watched
sleep 2
hold_open "$art/video1"
wait_until 10 camera_users 1
rm "$art/video0"               # unplugging one keeps the other's user
sleep 2
camera_users 1
let_go
wait_until 10 camera_users 0
