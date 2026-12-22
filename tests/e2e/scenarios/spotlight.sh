# Spotlight opens and closes on Escape. Opened with the D-Bus call Loft's
# shortcut makes: the session's scratch home has no Loft shortcuts, so the key
# itself isn't covered here.
in_session gdbus call --session --dest dev.loft.Launcher --object-path /Launcher \
  --method dev.loft.Launcher.Open open
wait_until 15 window_open 'walker|Walker|launcher'
press Escape
wait_until 10 window_closed 'walker|Walker|launcher'
