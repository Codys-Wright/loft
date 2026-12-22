import QtQuick
import QtQuick.Layouts
import qs.services

Rectangle {
    id: pill
    required property real room
    readonly property var info: Hermes.snapshot
    readonly property bool active: info.state !== "idle" || !!info.mic || !!Hermes.reply
    readonly property string label: Hermes.modes.find(m => m.value === Hermes.mode)?.label ?? "Off"
    width: Math.min(Math.max(0, room), active ? 440 : 186)
    height: 24
    radius: height / 2
    color: Theme.surface
    border.color: info.state === "error" ? Theme.urgent : info.mic ? Theme.ok : Theme.glassBorder
    clip: true

    component Action: Text {
        signal activated
        Layout.fillHeight: true
        Layout.minimumWidth: 20
        font.family: Theme.fontUi
        font.pixelSize: 12
        font.weight: Font.DemiBold
        textFormat: Text.PlainText
        verticalAlignment: Text.AlignVCenter
        horizontalAlignment: Text.AlignHCenter
        color: mouse.containsMouse ? Theme.accent : Theme.text
        MouseArea {
            id: mouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: parent.activated()
        }
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 8
        anchors.rightMargin: 8
        spacing: 5
        Action {
            text: pill.label
            onActivated: Hermes.setMode(Hermes.modes[(Hermes.modes.findIndex(m => m.value === Hermes.mode) + 1) % Hermes.modes.length].value)
        }
        Action {
            Layout.fillWidth: true
            elide: Text.ElideRight
            text: {
                const s = pill.info;
                const state = s.state === "idle" ? "Hermes" : s.state;
                const detail = s.state === "idle" ? Hermes.reply : (s.text || Hermes.reply);
                return state + (detail ? " · " + detail : "");
            }
            onActivated: if (pill.info.thread) Hermes.send("open")
        }
        Action {
            text: Hermes.muted ? "Muted" : pill.info.mic ? "● LIVE" : "Mic"
            color: pill.info.mic ? Theme.ok : Theme.subtext
            onActivated: AppMenu.setPref("hermesMuted", !Hermes.muted)
        }
        Action {
            visible: pill.info.state !== "idle" || !!pill.info.mic
            text: "■"
            onActivated: Hermes.send("cancel")
        }
    }
}
