import QtQuick
import qs.services

// The selection behind a menu or list row: the accent when the row is the
// current one, a neutral tint when it only leads to an open submenu
// (`trail`). The one place a menu uses the accent.
Rectangle {
    property bool lit: false
    property bool trail: false

    radius: Theme.menuRowRadius
    color: trail ? Theme.withAlpha(Theme.menuText, 0.1) : lit ? Theme.menuSelection : "transparent"
}
