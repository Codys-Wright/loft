# The dock's right-click menu takes the arrows, Enter and Esc, and the app
# behind keeps the focus and gets none of them.
menu_open() { window_open $'^quickshell\t.*\t0,[0-9]+,1600,9[0-9][0-9]\t'; }
menu_closed() { windows > /dev/null && ! menu_open; }
keys_grabbed() { in_session qdbus org.kde.kglobalaccel /component/loft_menu org.kde.kglobalaccel.Component.shortcutNames | grep -qx Down; }
keys_free() { ! keys_grabbed; }
typed="$art/typed"; : > "$typed"
"$input_bin" --session "$session" spawn "$foot" --app-id=e2e-menu --title=e2e-menu sh -c "stty raw -echo; cat > '$typed'"
wait_until 15 active e2e-menu
type_text before
wait_until 5 grep -q before "$typed"

"$input_bin" --session "$session" move 780 958; sleep 1
click right 788 958
wait_until 5 menu_open
wait_until 5 keys_grabbed
assert active e2e-menu
press Down Down Up
shot "$art/menu.png"
assert active e2e-menu
press Escape
wait_until 5 menu_closed
wait_until 5 keys_free
assert_eq before "$(cat "$typed")"

# The app has its keys back.
press Down
wait_until 5 grep -qF "$(printf 'before\033[B')" "$typed"
