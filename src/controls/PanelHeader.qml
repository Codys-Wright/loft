import QtQuick
import QtQuick.Layouts
import qs.components
import qs.services
import qs.settings

// A panel's title line: bold name, optional subtitle, optional switch on
// the right (Wi-Fi, Bluetooth), like macOS's status menus.
Item {
    id: header
    property string title
    property string subtitle
    property bool hasSwitch: false
    property bool checked: false
    property string trailing
    signal toggled(bool on)

    readonly property bool navigable: hasSwitch && enabled
    readonly property bool lit: navigable && Nav.item === header
    readonly property string text: title
    function activate() {
        toggled(!checked);
    }

    Layout.fillWidth: true
    implicitHeight: col.implicitHeight + 10
    implicitWidth: col.implicitWidth + (hasSwitch ? 64 : 20)

    // The switch has the accent; the line under it only a tint.
    MenuHighlight {
        anchors.fill: parent
        trail: header.lit
    }

    ColumnLayout {
        id: col
        anchors {
            left: parent.left
            right: sw.visible ? sw.left : trail.left
            leftMargin: Theme.menuRowInset
            rightMargin: Theme.menuRowInset
            verticalCenter: parent.verticalCenter
        }
        spacing: 1
        Text {
            Layout.fillWidth: true
            text: header.title
            color: Theme.menuText
            font.family: Theme.fontUi
            font.pixelSize: 13
            font.weight: Font.Bold
            elide: Text.ElideRight
        }
        Text {
            Layout.fillWidth: true
            visible: header.subtitle !== ""
            text: header.subtitle
            color: Theme.menuSecondary
            font.family: Theme.fontUi
            font.pixelSize: 11
            elide: Text.ElideRight
        }
    }

    Text {
        id: trail
        anchors {
            right: parent.right
            rightMargin: Theme.menuRowInset
            verticalCenter: parent.verticalCenter
        }
        visible: !header.hasSwitch && header.trailing !== ""
        text: header.trailing
        color: Theme.menuSecondary
        font.family: Theme.fontUi
        font.pixelSize: 13
        font.weight: Font.DemiBold
    }

    SettingsSwitch {
        id: sw
        visible: header.hasSwitch
        anchors {
            right: parent.right
            rightMargin: 8
            verticalCenter: parent.verticalCenter
        }
        checked: header.checked
        onToggled: on => header.toggled(on)
    }
}
