# Cmd-Shift-Tab starts at the least recent app.
app e2e-a; app e2e-b; app e2e-c
hold super shift+Tab
wait_until 10 switcher_open
release
wait_until 10 switcher_closed
wait_until 10 active e2e-a
