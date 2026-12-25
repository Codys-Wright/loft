import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.components
import qs.menubar
import qs.services

// The open desktop menu on one screen: a transparent overlay over the whole
// display (bar included) holding the cascade of glass MenuPanels — the same
// panels as the bar's menus. It takes the keyboard while open; a click
// outside closes it, a right-click elsewhere on the desktop moves it there.
PanelWindow {
    id: root

    required property ShellScreen modelData
    readonly property string screenName: modelData?.name ?? "" // null while it is unplugged
    screen: modelData

    readonly property bool shown: DesktopMenu.open && DesktopMenu.screen === screenName

    // Fading out: still drawn, but clicks and keys go past it.
    readonly property bool fading: DesktopMenu.fading && DesktopMenu.screen === screenName && !shown
    visible: DesktopMenu.screen === screenName && (DesktopMenu.open || DesktopMenu.fading)
    mask: Region {
        item: root.shown ? everything : null
    }
    Item {
        id: everything
        anchors.fill: parent
    }
    property real level: shown ? 1 : 0
    Behavior on level {
        enabled: !root.shown
        NumberAnimation {
            duration: Motion.menuFade
            easing.type: Easing.InQuad
        }
    }
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "loft:desktopmenu"
    WlrLayershell.keyboardFocus: shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    color: "transparent"

    BackgroundEffect.blurRegion: blur
    GlassBlur {
        id: blur
        glass: Theme.menuBlur && shown && panels.count > 0 && panels.itemAt(0)?.visible ? panels.itemAt(0) : null

        GlassBlur {
            glass: Theme.menuBlur && shown && panels.count > 1 && panels.itemAt(1)?.visible ? panels.itemAt(1) : null
        }
        GlassBlur {
            glass: Theme.menuBlur && shown && panels.count > 2 && panels.itemAt(2)?.visible ? panels.itemAt(2) : null
        }
        GlassBlur {
            glass: Theme.menuBlur && shown && panels.count > 3 && panels.itemAt(3)?.visible ? panels.itemAt(3) : null
        }
    }

    // Anywhere else closes; a right-click reopens the menu there (macOS).
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        onPressed: mouse => {
            DesktopMenu.close();
            if (mouse.button === Qt.RightButton)
                DesktopMenu.openAt(root.screenName, mouse.x, mouse.y);
        }
    }

    FocusScope {
        anchors.fill: parent
        focus: root.shown

        Item {
            anchors.fill: parent
            focus: true
            Keys.onPressed: event => {
                DesktopMenu.key(event);
                event.accepted = true;
            }
        }
    }

    // Four fixed panels (top level + three submenu levels), so opening a
    // submenu never rebuilds the ones before it.
    Repeater {
        id: panels
        model: root.visible ? 4 : 0

        delegate: MenuPanel {
            id: panel
            required property int index
            parentPanel: index > 0 ? panels.itemAt(index - 1) : null

            visible: index < DesktopMenu.depth
            level: index
            items: index === 0 ? DesktopMenu.items0 : index === 1 ? DesktopMenu.items1 : index === 2 ? DesktopMenu.items2 : DesktopMenu.items3
            highlighted: DesktopMenu.path[index]
            trailing: DesktopMenu.path[index + 1] !== undefined && index < DesktopMenu.depth - 1
            opacity: root.level
            maxHeight: root.height - 16

            // The top level opens at the pointer (flipped left / up when it
            // wouldn't fit); submenus to the right of their row, or left.
            x: {
                if (!parentPanel)
                    return DesktopMenu.atX + width + 8 <= root.width ? Math.max(8, DesktopMenu.atX) : Math.max(8, DesktopMenu.atX - width);
                return besideX(parentPanel, root.width);
            }
            y: {
                if (!parentPanel)
                    return Math.max(8, Math.min(DesktopMenu.atY, root.height - height - 8));
                return Math.max(8, Math.min(parentPanel.y + parentPanel.rowY(DesktopMenu.path[index - 1]) - pad, root.height - height - 8));
            }

            onHovered: item => DesktopMenu.highlight(index, item, true)
            onClicked: item => {
                if (item.submenu)
                    DesktopMenu.highlight(index, item, true);
                else
                    DesktopMenu.trigger(item);
            }
        }
    }
}
