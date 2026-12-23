import QtQuick
import QtQuick.Controls
import qs.components
import qs.services
import "../components/menuitems.js" as Items

// A pop-up menu button. options: [{ value, label }]; emits activated(value).
// The menu is the shell's own (GlassSurface `menu`, MenuRow). Keyboard: Space
// or Enter opens it, arrows and first letters move, Enter picks, Esc closes.
Rectangle {
    id: sel
    property var options: []
    property var current
    property string placeholder: "—"
    signal activated(var value)

    readonly property var currentOption: options.find(o => o.value === current) ?? null

    implicitWidth: Math.max(140, label.implicitWidth + 40)
    implicitHeight: 28
    radius: Theme.menuRowRadius
    color: Theme.withAlpha(Theme.menuText, hover.containsMouse || menu.visible ? 0.14 : 0.08)
    border.width: activeFocus && !menu.visible ? 2 : 0
    border.color: Theme.accent
    opacity: enabled ? 1 : 0.4
    activeFocusOnTab: true

    function toggle() {
        if (menu.visible) {
            menu.close();
            return;
        }
        menu.at = options.findIndex(o => o.value === current);
        menu.open();
    }

    Keys.onPressed: event => {
        if (![Qt.Key_Space, Qt.Key_Return, Qt.Key_Enter, Qt.Key_Down, Qt.Key_Up].includes(event.key))
            return;
        toggle();
        event.accepted = true;
    }

    Text {
        id: label
        anchors {
            left: parent.left
            leftMargin: Theme.menuRowInset
            right: parent.right
            rightMargin: 26
            verticalCenter: parent.verticalCenter
        }
        text: sel.currentOption?.label ?? sel.placeholder
        elide: Text.ElideRight
        color: Theme.menuText
        font.family: Theme.fontUi
        font.pixelSize: 13
        font.features: {
            "tnum": 1
        }
    }

    Icon {
        anchors {
            right: parent.right
            rightMargin: 8
            verticalCenter: parent.verticalCenter
        }
        text: "\u{F054F}"
        size: 13
        color: Theme.menuSecondary
    }

    MouseArea {
        id: hover
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: sel.toggle()
    }

    Popup {
        id: menu
        // The lit row.
        property int at: -1
        readonly property var items: sel.options.map(o => ({
                    label: o.label,
                    toggle: "radio",
                    checked: o.value === sel.current
                }))
        readonly property var columns: Items.columns(items, Theme.menuRowInset)

        function move(delta) {
            const n = sel.options.length;
            if (n > 0)
                at = at < 0 ? (delta > 0 ? 0 : n - 1) : (at + delta + n) % n;
            reveal();
        }
        function reveal() {
            const y = at * Theme.menuRowHeight;
            if (at >= 0)
                flick.contentY = Math.max(0, Math.min(Math.max(y + Theme.menuRowHeight - flick.height, flick.contentY), y));
        }
        function pick(i) {
            const o = sel.options[i];
            close();
            if (o)
                sel.activated(o.value);
        }

        y: sel.height + 4
        width: Math.max(sel.width, Math.ceil(list.implicitWidth) + 2 * padding)
        height: Math.min(list.implicitHeight + 2 * padding, 290)
        padding: Theme.menuPadding
        // Stay inside the window (opens upward near its bottom edge).
        margins: 8
        focus: true
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent
        onOpened: reveal()

        // The window went away with the menu open: don't come back with it.
        Connections {
            target: sel.Window.window
            function onVisibleChanged() {
                if (sel.Window.window.visible)
                    return;
                fadeOut.enabled = false;
                menu.close();
                fadeOut.enabled = true;
            }
        }

        exit: Transition {
            id: fadeOut
            NumberAnimation {
                property: "opacity"
                to: 0
                duration: Motion.menuFade
            }
        }

        background: GlassSurface {
            menu: true
            // Over the window's own content: no compositor blur in between.
            density: 1
        }

        contentItem: Flickable {
            id: flick
            focus: true
            clip: contentHeight > height
            contentHeight: list.implicitHeight
            boundsBehavior: Flickable.StopAtBounds

            Keys.onPressed: event => {
                if (event.key === Qt.Key_Down)
                    menu.move(1);
                else if (event.key === Qt.Key_Up)
                    menu.move(-1);
                else if ([Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space].includes(event.key))
                    menu.pick(menu.at);
                else if (/^\S$/.test(event.text)) {
                    const n = sel.options.length;
                    for (let k = 1; k <= n; k++) {
                        const i = (menu.at + k + n) % n;
                        if (String(sel.options[i].label).toLowerCase().startsWith(event.text.toLowerCase())) {
                            menu.at = i;
                            menu.reveal();
                            break;
                        }
                    }
                } else
                    return;
                event.accepted = true;
            }

            Column {
                id: list
                width: Math.max(flick.width, implicitWidth)

                Repeater {
                    model: menu.items
                    delegate: MenuRow {
                        required property var modelData
                        required property int index
                        item: modelData
                        width: flick.width
                        columns: menu.columns
                        lit: menu.at === index
                        onHovered: menu.at = index
                        onClicked: menu.pick(index)
                    }
                }
            }
        }
    }
}
