import QtQuick
import Quickshell
import Quickshell.Wayland

// The lock screen without the lock: Settings → Lock Screen → Preview runs
// `quickshell -p <this file>` (src/lock/Lock.qml). The same LoftLock.qml the
// locker loads, over every display, in a process of its own: nothing is locked,
// no password is checked, and a design that crashes takes only the preview down.
// Escape, the button or any password ends it.
//
// LOFT_LOCK_PREVIEW_DESIGN: the design's entry file, "" = Loft's own.
ShellRoot {
    id: shell

    readonly property string main: Quickshell.env("LOFT_LOCK_PREVIEW_DESIGN") ?? ""

    Variants {
        model: Quickshell.screens

        PanelWindow {
            id: win
            required property var modelData
            screen: modelData
            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }
            color: "black"
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.namespace: "loft-lock-preview"
            WlrLayershell.layer: WlrLayer.Overlay
            // One screen has the keyboard, as in the locker.
            readonly property bool first: modelData === Quickshell.screens[0]
            WlrLayershell.keyboardFocus: first ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

            Item {
                id: host
                anchors.fill: parent

                readonly property bool preview: true
                readonly property var design: shell.main !== "" ? { main: shell.main } : null
                readonly property string userName: Quickshell.env("USER") ?? ""
                readonly property string userImage: ""
                readonly property bool busy: false
                readonly property bool showInput: win.first
                readonly property bool readyToUnlock: false
                property string info: ""

                signal failed(string message)

                function tryUnlock(password) {
                    Qt.quit();
                }

                function designRefused(why) {
                    problem.text = "This design didn’t load, so Loft’s own is used: " + why;
                }

                Loader {
                    anchors.fill: parent
                    focus: true
                    Component.onCompleted: setSource(Qt.resolvedUrl("LoftLock.qml"), {
                        host: host
                    })
                }

                Shortcut {
                    sequences: ["Escape"]
                    onActivated: Qt.quit()
                }

                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.top: parent.top
                    anchors.topMargin: 16
                    z: 10
                    width: Math.min(parent.width - 40, bar.implicitWidth + 32)
                    height: bar.implicitHeight + 16
                    radius: 18
                    color: "#c0000000"

                    Column {
                        id: bar
                        anchors.centerIn: parent
                        spacing: 4

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "Preview · nothing is locked · click here or press Esc to close"
                            color: "#ffffff"
                            font.pixelSize: 13
                        }
                        Text {
                            id: problem
                            anchors.horizontalCenter: parent.horizontalCenter
                            visible: text !== ""
                            width: Math.min(implicitWidth, win.width - 80)
                            elide: Text.ElideRight
                            maximumLineCount: 2
                            wrapMode: Text.Wrap
                            color: "#ffcf70"
                            font.pixelSize: 12
                        }
                    }

                    TapHandler {
                        onTapped: Qt.quit()
                    }
                }
            }
        }
    }
}
