pragma Singleton

import QtQuick
import Quickshell

// Whether the session is locked, for modules that react to locking
// (clipboard auto-clear, …), from KWin's screen locker (docs/KWIN.md §4.3).
Singleton {
    readonly property bool locked: KWin.locked

    // Anyone may ask for a lock (Control Center, menu bar); Lock.qml does it.
    signal lockRequested
    function requestLock() {
        lockRequested();
    }
}
