# Quit never ends an app that is asking whether to save: its window is still
# there. The app is a Qt window that refuses to close, with nothing of its own
# against a SIGTERM (as most apps are; KWrite and Kate have a handler).
nixpkg() { nix build --no-link --print-out-paths --inputs-from "$root" "nixpkgs#qt6.$1^out"; }
qml="$(nixpkg qtdeclarative)"
cat > "$art/asks.qml" << 'EOF'
import QtQuick
Window {
    visible: true; width: 400; height: 200; title: "Save changes?"
    onClosing: close => close.accepted = false
}
EOF
"$input_bin" --session "$session" spawn env -u NIXPKGS_QT6_QML_IMPORT_PATH -u QML2_IMPORT_PATH -u QML_IMPORT_PATH QT_QPA_PLATFORM=wayland \
  QT_PLUGIN_PATH="$(nixpkg qtbase)/lib/qt-6/plugins:$(nixpkg qtwayland)/lib/qt-6/plugins" \
  "$qml/bin/qml" -I "$qml/lib/qt-6/qml" "$art/asks.qml"
asking() { window_open $'\tSave changes[?]\t'"${1:-}"; }
wait_until 20 asking '.*active$'
ipc appmenu toggle; sleep 2; press Up; sleep 1; press Return    # Quit, the last item
sleep 7                        # past "End apps that keep running" (3 s)
assert asking
