# A display is unplugged with a menu open on it: the menu is closed, not kept
# (and with it a running countdown to Restart) to show up when it is back.
# session: --kwin-env KWIN_WAYLAND_NO_PERMISSION_CHECKS=1
menu_on_second() { window_open $'^quickshell\t\t1600,30,1280,690\t'; }

plug second 1280x720
app e2e-a                      # the focused display is the focused window's
in_session qdbus org.kde.kglobalaccel /component/kwin invokeShortcut "Window to Next Screen"
wait_until 10 window_open $'^e2e-a\t.*\t(1[6-9]|2)[0-9]{2,3},.*active$'
sleep 1
ipc systemmenu open
wait_until 10 menu_on_second
unplug second
sleep 1
plug second 1280x720
sleep 2
! menu_on_second || die "the menu came back with the display"
assert window_open $'^quickshell\t\t1600,582,1280,138\t'   # its dock did
