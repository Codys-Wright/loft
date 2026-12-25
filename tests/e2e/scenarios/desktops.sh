# Virtual desktops: made and removed while the shell runs; the keys and the menu
# bar's dots switch them, and a window gets the keys back on its own desktop.
# The overview opens and closes.
vd() { local m="$1"; shift; in_session qdbus org.kde.KWin /VirtualDesktopManager "org.kde.KWin.VirtualDesktopManager.$m" "$@"; }
on() { [ "$(vd current)" = "$1" ]; }
overview() { in_session qdbus org.kde.KWin /Effects org.kde.kwin.Effects.activeEffects | grep -qx overview; }
no_overview() { ! overview; }
app e2e-a
first="$(vd current)"
vd createDesktop 1 Two
second="$(vd current; press super+ctrl+Right; sleep 1.5; vd current)"; second="${second##*$'\n'}"
[ "$second" != "$first" ] || die "super+ctrl+Right switched nothing"
vd createDesktop 2 Three
press super+ctrl+Right
wait_until 10 eval '! on "$second"'
third="$(vd current)"
[ "$third" != "$first" ] || die "from the second desktop to the first"
sleep 2
shot "$art/bar.png"

# The dots, right of the island: first, second, third.
"$input_bin" --session "$session" move 700 500; sleep 0.5
click 1071 15; wait_until 10 on "$first"
wait_until 10 active e2e-a
click 1099 15; wait_until 10 on "$second"
sleep 1

press super+ctrl+Up
wait_until 10 overview
sleep 1
shot "$art/overview.png"
press Escape
wait_until 10 no_overview

# The shown desktop goes away: the window's one is left.
vd removeDesktop "$second"
vd removeDesktop "$third"
wait_until 10 on "$first"
wait_until 10 active e2e-a
sleep 1
shot "$art/one-left.png"
