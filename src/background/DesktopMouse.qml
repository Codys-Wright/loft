import QtQuick
import qs.desktopmenu
import qs.services

// The desktop's mouse, on a wallpaper surface: a right-click (a click that
// lands on no window) opens the desktop menu at the pointer
// (desktopmenu/DesktopMenu.qml).
MouseArea {
    required property string screenName

    enabled: Features.on("desktopMenu")
    acceptedButtons: Qt.RightButton
    onPressed: mouse => DesktopMenu.openAt(screenName, mouse.x, mouse.y)
}
