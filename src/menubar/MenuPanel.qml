import QtQuick
import QtQuick.Layouts
import qs.components
import qs.services
import "../components/menuitems.js" as Items

// One glass dropdown of the cascade, drawn by every menu of the shell: the
// bar's, the desktop's, the dock's, a window's and the tray's. The material is
// GlassSurface's `menu`, the rows components/MenuRow.qml (which lists what an
// item can carry). `maxHeight` > 0 makes a taller list scroll (wheel,
// keyboard, or hovering the arrows at either end).
GlassSurface {
    id: panel

    menu: true

    // null: keep the rows as they are (the menu is fading out).
    property var items: []
    // The rows actually drawn. Menus that rebuild their items on every
    // hover (the app menu's appItems, the system menu) hand over fresh but
    // identical objects each time; replacing the Repeater's model would
    // destroy the row under the pointer between press and release (the new
    // rows sit at y 0 until the layout's next polish), so a mouse click
    // never arrived. Rows are swapped only when something visible changed.
    property var rowItems: []
    property string rowSig: ""
    onItemsChanged: {
        if (items === null)
            return;
        const sig = signature(items);
        if (sig === rowSig)
            return;
        rowSig = sig;
        rowItems = items;
    }
    Component.onCompleted: {
        rowSig = signature(items);
        rowItems = items ?? [];
    }
    function signature(list) {
        return JSON.stringify((list ?? []).map(i => [MenuState.keyOf(i), i.label ?? "", i.enabled !== false, i.checked === true, i.toggle ?? "", i.submenu === true, i.separator === true, i.header === true, i.icon ?? "", i.swatch ?? null, i.thumb ?? "", i.shortcut ?? null, (i.tiles ?? []).map(t => [t.key, t.enabled !== false])]));
    }
    property int level: 0
    // Key of the highlighted row (MenuState.path[level]).
    property var highlighted
    // The highlighted tile, if a tile row is highlighted.
    readonly property var litTiles: rowItems.find(i => i.tiles && MenuState.keyOf(i) === highlighted) ?? null
    readonly property var litTile: litTiles ? litTiles.tiles[Math.min(MenuState.tileIndex, litTiles.tiles.length - 1)] : null

    // The panel this one opened from.
    property var parentPanel: null
    // Which way the cascade runs from here: a submenu that found no room on
    // the right opened to the left, and those after it keep going left rather
    // than back over the menu it came from.
    readonly property bool leftward: parentPanel !== null && x < parentPanel.x

    // A submenu's x beside the panel it opens from (4 px over its edge).
    function besideX(from, hostWidth) {
        const right = from.x + from.width - 4;
        const left = from.x - width + 4;
        const fitsRight = right + width <= hostWidth - 8;
        return fitsRight && !(from.leftward && left >= 8) ? right : Math.max(8, left);
    }

    signal hovered(var item)
    signal clicked(var item)

    // The selection has moved on into this panel's submenu.
    property bool trailing: false

    readonly property real pad: Theme.menuPadding
    readonly property var columns: Items.columns(rowItems, Theme.menuRowInset)
    // 0 = as tall as the rows; otherwise the list scrolls inside this.
    property real maxHeight: 0
    readonly property bool scrolls: maxHeight > 0 && column.implicitHeight + 2 * pad > maxHeight

    width: Math.max(200, Math.ceil(column.implicitWidth) + 2 * pad)
    height: scrolls ? maxHeight : column.implicitHeight + 2 * pad

    function rowY(key) {
        for (let i = 0; i < rows.count; i++) {
            const r = rows.itemAt(i);
            if (r && MenuState.keyOf(r.modelData) === key)
                return r.y + pad - flick.contentY;
        }
        return pad;
    }

    // Keep the highlighted row in view (keyboard navigation in a long list).
    // Positions come from the rows' heights, so it also works right after
    // the items changed, before the column has laid them out.
    onHighlightedChanged: {
        if (!scrolls)
            return;
        let y = 0;
        for (let i = 0; i < rows.count; i++) {
            const r = rows.itemAt(i);
            if (!r)
                return;
            if (MenuState.keyOf(r.modelData) === highlighted) {
                const h = r.implicitHeight;
                const view = height - 2 * pad;
                if (y < flick.contentY + 24)
                    flick.contentY = Math.max(0, y - 24);
                else if (y + h > flick.contentY + view - 24)
                    flick.contentY = Math.min(column.implicitHeight - view, y + h - view + 24);
                return;
            }
            y += r.implicitHeight;
        }
    }

    // Swallow clicks between rows.
    MouseArea {
        anchors.fill: parent
    }

    Flickable {
        id: flick
        anchors.fill: parent
        anchors.margins: panel.pad
        contentHeight: column.implicitHeight
        interactive: panel.scrolls
        clip: panel.scrolls
        boundsBehavior: Flickable.StopAtBounds

        ColumnLayout {
            id: column
            width: flick.width
            spacing: 0

            Repeater {
                id: rows
                model: panel.rowItems

                delegate: MenuRow {
                    required property var modelData
                    readonly property var key: MenuState.keyOf(modelData)

                    item: modelData
                    lit: !sep && on && key === panel.highlighted
                    trail: panel.trailing
                    columns: panel.columns
                    shortcut: AppMenu.formatShortcut(modelData.shortcut)
                    // A header over a tile row: the lit tile's name on the right.
                    tip: header && panel.litTile && panel.litTiles.tipGroup === modelData.tipGroup ? panel.litTile.label : ""
                    tileIndex: MenuState.tileIndex

                    onHovered: panel.hovered(modelData)
                    onClicked: panel.clicked(modelData)
                    onTileHovered: index => {
                        MenuState.tileIndex = index;
                        panel.hovered(modelData);
                    }
                    onTileClicked: tile => panel.clicked(tile)
                }
            }
        }
    }

    // Scroll arrows (macOS): shown while there is more above / below;
    // hovering one scrolls.
    component ScrollArrow: Rectangle {
        id: arrow
        property int direction: 1
        readonly property bool more: panel.scrolls && (direction < 0 ? flick.contentY > 0.5 : flick.contentY < flick.contentHeight - flick.height - 0.5)
        visible: more
        anchors {
            left: parent.left
            right: parent.right
            margins: 1
        }
        height: 26
        radius: panel.radius - 1
        // Rows fade out under the arrow.
        gradient: Gradient {
            GradientStop {
                position: arrow.direction < 0 ? 0.55 : 0.45
                color: Theme.withAlpha(Theme.menuFill, 1)
            }
            GradientStop {
                position: arrow.direction < 0 ? 1 : 0
                color: Theme.withAlpha(Theme.menuFill, 0)
            }
        }

        Icon {
            anchors.horizontalCenter: parent.horizontalCenter
            y: arrow.direction < 0 ? 3 : parent.height - height - 3
            text: arrow.direction < 0 ? "󰅃" : "󰅀"
            size: 12
            color: Theme.menuSecondary
        }

        MouseArea {
            id: arrowHover
            anchors.fill: parent
            hoverEnabled: true
        }

        Timer {
            interval: 16
            repeat: true
            running: arrow.more && arrowHover.containsMouse
            onTriggered: flick.contentY = Math.max(0, Math.min(flick.contentHeight - flick.height, flick.contentY + 6 * arrow.direction))
        }
    }

    ScrollArrow {
        direction: -1
        anchors.top: parent.top
    }

    ScrollArrow {
        direction: 1
        anchors.bottom: parent.bottom
    }
}
