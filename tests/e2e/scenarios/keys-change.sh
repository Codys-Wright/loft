# A shortcut switched off in Settings → Keyboard Shortcuts stops working at
# once, and works again when it is switched back on. The others stay.
names() { in_session qdbus org.kde.kglobalaccel /component/kwin org.kde.kglobalaccel.Component.shortcutNames; }
registered() { local n; n="$(names)" || return 1; grep -qx "$1" <<< "$n"; }
gone() { local n; n="$(names)" || return 1; ! grep -qx "$1" <<< "$n"; }
settings_at() { windows | awk -F'\t' '$2 ~ /Settings/ { split($3, a, ","); print a[1], a[2]; exit }'; }
settings_open() { [ -n "$(settings_at)" ]; }
wait_until 5 registered loft-shell-reload
ipc settings keybinds
wait_until 10 settings_open
sleep 2
read -r x y <<< "$(settings_at)"
"$input_bin" --session "$session" move $((x + 300)) $((y + 289)); sleep 0.5
click $((x + 271)) $((y + 289)) # the first row's check box: Reload shell
wait_until 15 gone loft-shell-reload
shot "$art/off.png"
wait_until 15 registered loft-island-toggle
click $((x + 271)) $((y + 289))
wait_until 15 registered loft-shell-reload
