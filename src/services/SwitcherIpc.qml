pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// The app switcher's IPC (`qs ipc call switcher next|prev|commit|cancel|windows`),
// registered once for all screens (a handler per Switcher left all but the
// first unregistered). Each Switcher acts only on its own screen.
Singleton {
    id: root

    signal command(string cmd)

    // KWin reported this keypress itself (Switcher.qml, onShortcutKey): this
    // is its slower twin, seconds late when the machine is busy. Handled, it
    // would open the switcher again after ⌘ was let go.
    function twin(id) {
        return Compositor.shortcutRecent(id, 10000);
    }

    IpcHandler {
        target: "switcher"

        function next(): void {
            if (!root.twin("switcher-next"))
                root.command("next");
        }
        function prev(): void {
            if (!root.twin("switcher-prev"))
                root.command("prev");
        }
        function commit(): void {
            root.command("commit");
        }
        function cancel(): void {
            if (!root.twin("switcher-cancel"))
                root.command("cancel");
        }
        // The focused app's windows (⌃↓, macOS App Exposé); again closes.
        function windows(): void {
            root.command("windows");
        }
    }
}
