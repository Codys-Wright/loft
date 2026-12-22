# Spotlight opens on its shortcut and closes on Escape.
press super+space
wait_until 10 window_open 'walker'
press Escape
wait_until 10 window_closed 'walker'
