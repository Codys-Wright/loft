import QtQuick
import Quickshell

// The part of a window's blurRegion behind one glass surface; `glass: null`
// drops it. It stops inside the hairline: a translucent border has no fill
// under it, so blur there drew a colored line around the glass. A region is
// whole pixels without antialiasing, and at a fractional scale KWin rounds it
// outward (a stair-stepped fringe), hence one pixel more there.
Region {
    property var glass: null

    readonly property real scale: glass?.QsWindow.window?.devicePixelRatio ?? 1
    readonly property int inset: scale % 1 === 0 ? 1 : 2
    readonly property rect area: {
        if (!glass)
            return Qt.rect(0, 0, 0, 0);
        void [glass.x, glass.y, glass.scale]; // follow it
        const p = glass.mapToItem(null, 0, 0, glass.width, glass.height);
        const x = Math.ceil(p.x - 0.01) + inset;
        const y = Math.ceil(p.y - 0.01) + inset;
        return Qt.rect(x, y, Math.max(0, Math.floor(p.x + p.width + 0.01) - inset - x), Math.max(0, Math.floor(p.y + p.height + 0.01) - inset - y));
    }
    x: area.x
    y: area.y
    width: area.width
    height: area.height
    radius: glass?.radius ?? 0
}
