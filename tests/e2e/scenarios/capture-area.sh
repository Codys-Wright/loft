# Capturing an area: cancelled while the screen is being grabbed, the overlay
# does not come up after all; and with the display it was started on unplugged,
# Escape still ends it on the others.
# session: --kwin-env KWIN_WAYLAND_NO_PERMISSION_CHECKS=1
overlays() { windows | grep -c $'^quickshell\t\t0,0,1600,1000\t' || true; }
none="$(overlays)"
selecting() { [ "$(overlays)" -gt "$none" ]; }
idle() { [ "$(overlays)" = "$none" ]; }

# The grab starts 180 ms after the shortcut and takes some 50 ms.
for gap in 0.12 0.15 0.18 0.2 0.22 0.25; do
  ipc capture area; sleep "$gap"; ipc capture cancel
  sleep 1.5
  idle || die "cancelled after $gap s, and it came up"
done

plug second 1280x720
app e2e-a # the capture starts on the focused window's display
in_session qdbus org.kde.kglobalaccel /component/kwin invokeShortcut "Window to Next Screen"
wait_until 10 window_open $'^e2e-a\t.*\t(1[6-9]|2)[0-9]{2,3},.*active$'
ipc capture area
wait_until 10 selecting
unplug second
wait_until 10 window_open $'^quickshell\t\t0,0,1600,1000\tactive$' # it has the keyboard
press Escape
wait_until 5 idle
