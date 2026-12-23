# Cmd-Tab by its real shortcut: it stays while Super is held, a release
# switches and hides. Windows e2e-a, e2e-b, e2e-c, the last one focused.
app e2e-a; app e2e-b; app e2e-c
hold super Tab
wait_until 10 switcher_open
sleep 2
assert switcher_open          # still held, still there
release
wait_until 10 switcher_closed
wait_until 10 active e2e-b     # the app before

# Repeated Tab: two steps back from e2e-b (b, c, a).
hold super Tab Tab
wait_until 10 switcher_open
release
wait_until 10 switcher_closed
wait_until 10 active e2e-a
