pragma Singleton

import QtQuick
import Quickshell

// The dock's window preview (feature dockPreview): which one is open. Its
// cards show KWin's stills of single windows, wherever they are
// (components/WindowThumb.qml, KWinThumbs), or the app icon while there is
// none.
Singleton {
    id: root

    readonly property bool enabled: Features.on("dockPreview") && Features.on("dock")
    // "hover" (after `delay` ms) or "click" (an app with several windows).
    readonly property string mode: Settings.dock.preview === "click" ? "click" : "hover"
    readonly property int delay: Math.max(0, Settings.dock.previewDelay)
    readonly property bool thumbnails: Settings.dock.previewThumbnails && KWinThumbs.enabled

    // The open preview: { screen, appId, x, y, edge } (x, y: the icon's
    // outward edge in screen coordinates), or null.
    property var current: null
    // The pointer is on the popover (keeps it open).
    property bool hovered: false

    function close() {
        current = null;
        hovered = false;
    }

    function isHidden(w) {
        return w.is_minimized === true;
    }
}
