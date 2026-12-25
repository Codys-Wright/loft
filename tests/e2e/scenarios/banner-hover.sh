# A banner stays while the pointer is on it, with a second display showing the
# same one too, and goes when the pointer leaves.
# session: --output-count 2
move() { "$input_bin" --session "$session" move "$@"; }
pending() { assert_eq "$1" "$(ipc notifications pending)"; }

move 100 700
ipc notifications test
sleep 1
move 780 40; move 800 45
sleep 6                        # it is 3 s without the pointer
pending 1
move 100 700; move 120 720
wait_until 10 pending 0
