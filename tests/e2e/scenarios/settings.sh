# Settings opens and closes.
ipc settings toggle
wait_until 10 window_open 'Loft Settings'
ipc settings toggle
wait_until 10 window_closed 'Loft Settings'
