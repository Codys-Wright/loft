# The dock's Downloads folder: a click opens its stack, "Open in Files" there
# opens the folder in the file manager.
# shellcheck disable=SC2016
in_session sh -c 'mkdir -p "$HOME/Downloads"'
move() { "$input_bin" --session "$session" move "$@"; }
move 900 700; move 950 957; sleep 1
click 950 957; sleep 2
click 948 877
wait_until 30 window_open $'\tDownloads\t'
