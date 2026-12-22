# Example: hold a modifier, tap a key under it, look, let go. Not in the
# default run; try it with: tests/e2e/run tests/e2e/examples/hold-release.sh
ipc settings toggle
wait_until 10 window_open 'Loft Settings'
hold super Tab            # super stays down
wait_until 10 switcher_open
shot "$art/held.png"      # Loft's switcher, while held
release                   # super up: the switcher commits
wait_until 10 switcher_closed
