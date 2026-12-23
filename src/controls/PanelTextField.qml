import QtQuick
import QtQuick.Layouts
import qs.services

// A glass text field for inline entry (Wi-Fi password, hidden SSID).
// While it has focus, Nav.typing tells the menu not to steal Enter/Space.
Rectangle {
    id: field
    property alias text: input.text
    property string placeholder
    property bool password: false
    signal accepted
    signal cancelled

    function focusField() {
        input.forceActiveFocus();
    }

    Layout.fillWidth: true
    implicitHeight: 28
    radius: Theme.menuRowRadius
    color: Theme.withAlpha(Theme.menuText, 0.08)
    border.width: 1
    border.color: input.activeFocus ? Theme.menuSelection : "transparent"

    TextInput {
        id: input
        anchors {
            fill: parent
            leftMargin: 9
            rightMargin: 9
        }
        verticalAlignment: TextInput.AlignVCenter
        color: Theme.menuText
        selectionColor: Theme.menuSelection
        selectedTextColor: Theme.menuOnSelection
        font.family: Theme.fontUi
        font.pixelSize: 13
        echoMode: field.password ? TextInput.Password : TextInput.Normal
        clip: true
        onAccepted: field.accepted()
        onActiveFocusChanged: Nav.typing = activeFocus
        Keys.onEscapePressed: event => {
            field.cancelled();
            event.accepted = true;
        }

        Text {
            visible: input.text === ""
            anchors.verticalCenter: parent.verticalCenter
            text: field.placeholder
            color: Theme.menuSecondary
            font: input.font
        }
    }
}
