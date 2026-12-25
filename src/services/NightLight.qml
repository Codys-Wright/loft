pragma Singleton

import QtQuick
import Quickshell

// Night Light: KWin's own (loft-kwin's nightlight.rs), so it is the same
// switch as KDE's Night Light and stays on across logins.
Singleton {
    readonly property bool enabled: KWin.nightLight.on === true
    // What the screen is at, or on its way to.
    readonly property int temperature: KWin.nightLight.temperature ?? 0

    function toggle() {
        KWin.send({ cmd: "nightLight", on: !enabled });
    }
}
