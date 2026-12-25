import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import qs.components
import qs.services

// Cleaning Mode's surfaces (state and timer: services/Cleaning.qml): one on
// the overlay layer of every display, over everything, taking every click.
// One of them has the keyboard, exclusively, and inhibits KWin's shortcuts
// (keyboard-shortcuts-inhibit), so keys can neither type into apps nor fire
// a shortcut. Input counts as blocked once it has both. Not covered: the
// power button, and switching to a text console (Ctrl+Alt+F…).
//
// Leave: hold Esc or the button on screen, or press Esc five times. The taps
// are for the keyboard layer, where holding Esc is xremap's private WM key
// and sends nothing (cli/loft/keys.py); a tap still sends Esc.
Scope {
    id: root

    readonly property int holdMs: Math.max(1, EverydayConfig.cleaning.holdSeconds) * 1000
    readonly property int tapsToExit: 5
    property real now: Date.now()
    readonly property real remaining: Math.max(0, Cleaning.endsAt - now)

    // The display whose surface has the keyboard: where you were, else the first.
    property string keyScreen: ""
    readonly property string keyScreenNow: Quickshell.screens.some(s => s.name === keyScreen) ? keyScreen : (Quickshell.screens[0]?.name ?? "")

    function begin() {
        now = Date.now();
        taps = 0;
        keyScreen = Compositor.focusedWorkspace?.output ?? "";
    }
    Component.onCompleted: if (Cleaning.wanted)
        begin()
    Connections {
        target: Cleaning
        function onWantedChanged() {
            if (Cleaning.wanted) {
                root.begin();
            } else {
                fill.stop();
                drain.stop();
                root.holding = false;
            }
        }
    }

    // A trackpad gesture or a hot corner isn't a key or a click on a surface:
    // put the overview they open away again.
    Connections {
        target: Compositor
        enabled: Cleaning.wanted
        function onOverviewOpenChanged() {
            if (Compositor.overviewOpen)
                Compositor.toggleOverview();
        }
    }

    Timer {
        running: Cleaning.wanted
        interval: 250
        repeat: true
        onTriggered: root.now = Date.now()
    }

    // ── Hold to exit: the progress fills while it's held, then ends it ───
    property bool holding: false
    NumberAnimation {
        id: fill
        target: Cleaning
        property: "holdProgress"
        to: 1
        onFinished: if (root.holding && Cleaning.holdProgress >= 1)
            Cleaning.stop()
    }
    NumberAnimation {
        id: drain
        target: Cleaning
        property: "holdProgress"
        to: 0
        duration: 250
        easing.type: Easing.OutCubic
    }

    function hold() {
        if (holding)
            return;
        holding = true;
        drain.stop();
        fill.duration = holdMs * (1 - Cleaning.holdProgress);
        fill.start();
    }

    function letGo() {
        if (!holding)
            return;
        holding = false;
        fill.stop();
        drain.start();
    }

    // ── Esc ──────────────────────────────────────────────────────────────
    property int taps: 0
    Timer {
        id: tapWindow
        interval: 3000
        onTriggered: root.taps = 0
    }

    function press(event) {
        event.accepted = true;
        if (event.isAutoRepeat)
            return;
        if (event.key !== Qt.Key_Escape) {
            // Another key in between: that's a cloth, not a finger.
            taps = 0;
            return;
        }
        if (taps === 0)
            tapWindow.restart();
        taps += 1;
        if (taps >= tapsToExit)
            Cleaning.stop();
        else
            hold();
    }

    function release(event) {
        event.accepted = true;
        if (event.key === Qt.Key_Escape && !event.isAutoRepeat)
            letGo();
    }

    Variants {
        model: Cleaning.wanted ? Quickshell.screens : []

        PanelWindow {
            id: surface
            required property var modelData
            readonly property bool hasKeys: modelData.name === root.keyScreenNow
            // Both: the keyboard, and KWin's shortcuts coming to it.
            readonly property bool blocking: hasKeys && keys.Window.active && inhibitor.active

            screen: modelData
            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }
            exclusionMode: ExclusionMode.Ignore
            color: "#000000"
            WlrLayershell.namespace: "loft:cleaning"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: hasKeys ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

            ShortcutInhibitor {
                id: inhibitor
                window: surface
                enabled: surface.hasKeys
            }

            Binding {
                target: Cleaning
                property: "blocked"
                value: surface.blocking
                when: surface.hasKeys && Cleaning.wanted
                restoreMode: Binding.RestoreNone
            }

            Item {
                id: keys
                anchors.fill: parent
                focus: true
                Keys.onPressed: event => root.press(event)
                Keys.onReleased: event => root.release(event)

                // Swallow every click and scroll.
                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.AllButtons
                    hoverEnabled: true
                    onWheel: wheel => wheel.accepted = true
                }
            }

            ColumnLayout {
                anchors.centerIn: parent
                spacing: 18
                opacity: 0.92

                // The timer ring with the seconds left.
                Item {
                    Layout.alignment: Qt.AlignHCenter
                    implicitWidth: 132
                    implicitHeight: 132

                    ProgressRing {
                        anchors.fill: parent
                        lineWidth: 5
                        color: "#ffffff"
                        trackColor: Qt.rgba(1, 1, 1, 0.12)
                        value: root.remaining / Math.max(1, Cleaning.endsAt - Cleaning.startedAt)
                    }

                    Text {
                        anchors.centerIn: parent
                        text: String(Math.ceil(root.remaining / 1000))
                        color: "#ffffff"
                        font.family: Theme.fontUi
                        font.pixelSize: 44
                        font.weight: Font.Light
                        font.features: ({ tnum: 1 })
                    }
                }

                Text {
                    Layout.alignment: Qt.AlignHCenter
                    text: Cleaning.active ? "Cleaning" : "Starting…"
                    color: "#ffffff"
                    font.family: Theme.fontUi
                    font.pixelSize: 26
                    font.weight: Font.DemiBold
                }

                Text {
                    Layout.alignment: Qt.AlignHCenter
                    horizontalAlignment: Text.AlignHCenter
                    text: Cleaning.active ? "Keyboard, mouse and trackpad are locked." : "Wait: keys and clicks still reach your apps."
                    color: Qt.rgba(1, 1, 1, 0.6)
                    font.family: Theme.fontUi
                    font.pixelSize: 14
                }

                // Held with the mouse, or by holding esc: it fills, then ends it.
                Rectangle {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.topMargin: 10
                    implicitWidth: exitText.implicitWidth + 44
                    implicitHeight: 40
                    radius: 20
                    color: Qt.rgba(1, 1, 1, 0.1)
                    border.width: 1
                    border.color: Qt.rgba(1, 1, 1, 0.25)

                    Rectangle {
                        anchors {
                            left: parent.left
                            top: parent.top
                            bottom: parent.bottom
                        }
                        width: Math.max(parent.width * Cleaning.holdProgress, Cleaning.holdProgress > 0 ? parent.height : 0)
                        radius: parent.radius
                        color: Qt.rgba(1, 1, 1, 0.3)
                    }

                    Text {
                        id: exitText
                        anchors.centerIn: parent
                        text: `Hold here for ${EverydayConfig.cleaning.holdSeconds} s to exit`
                        color: "#ffffff"
                        font.family: Theme.fontUi
                        font.pixelSize: 14
                        font.weight: Font.DemiBold
                    }

                    MouseArea {
                        anchors.fill: parent
                        onPressed: root.hold()
                        onReleased: root.letGo()
                        onCanceled: root.letGo()
                    }
                }

                Text {
                    Layout.alignment: Qt.AlignHCenter
                    text: `or hold esc, or press it ${root.tapsToExit} times`
                    color: Qt.rgba(1, 1, 1, 0.6)
                    font.family: Theme.fontUi
                    font.pixelSize: 13
                }
            }
        }
    }
}
