import QtQuick
import qs.services

// The hairline between groups of a menu or panel.
Item {
    property real inset: Theme.menuSeparatorInset

    implicitHeight: Theme.menuSeparatorHeight

    Rectangle {
        anchors {
            left: parent.left
            right: parent.right
            verticalCenter: parent.verticalCenter
            leftMargin: parent.inset
            rightMargin: parent.inset
        }
        height: 1
        color: Theme.menuSeparator
    }
}
