import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import qs.services

Rectangle {
    id: pill
    required property real room
    property real barHeight: 30
    readonly property var info: Hermes.snapshot
    readonly property bool expanded: Hermes.online && ((info.active ?? (info.state !== "idle" && info.state !== "error")) || !!info.working || !!info.reply)
    property bool showAll: false
    readonly property string reply: info.reply || ""
    onReplyChanged: showAll = false
    readonly property string agent: info.agent || "Hermes"
    readonly property string engine: ({ "gpt-live": "GPT-Live", "voice-chat": "Voice Chat", "gemini-live": "Gemini Live", "grok-live": "Grok Live", "elevenlabs-live": "ElevenLabs Live" })[info.engine] ?? ""

    // Separate layer surface: don't resize the bar, reserve work area or
    // grab keyboard focus. Only the selected output creates a panel.
    LazyLoader {
        active: pill.visible && pill.expanded
        PanelWindow {
            id: panel
            screen: Hermes.screen
            anchors { top: true; left: true }
            implicitWidth: Math.min(480, (screen?.width ?? 500) - 20)
            implicitHeight: Math.ceil(102 + Math.min(body.implicitHeight, Math.min(360, (screen?.height ?? 800) * 0.33)))
            margins.top: pill.barHeight + 5
            margins.left: Math.round(Math.max(10, Math.min((screen?.width ?? 500) - implicitWidth - 10, pill.x + pill.width - implicitWidth)))
            color: "transparent"
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.namespace: "loft:hermes"
            WlrLayershell.layer: WlrLayer.Top
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

            Rectangle {
                anchors.fill: parent
                color: Theme.surface
                radius: Theme.panelRadius
                border.color: Theme.glassBorder
                RowLayout {
                    anchors { top: parent.top; left: parent.left; right: parent.right; margins: 16 }
                    spacing: 10
                    Rectangle {
                        implicitWidth: 8; implicitHeight: 8; radius: 4
                        color: pill.info.mic ? Theme.ok : Theme.accent
                    }
                    Text {
                        Layout.fillWidth: true
                        font { family: Theme.fontUi; pixelSize: 14; weight: Font.DemiBold }
                        textFormat: Text.PlainText
                        text: pill.agent + (pill.engine ? "  ·  " + pill.engine : "")
                        color: Theme.text
                        elide: Text.ElideRight
                    }
                    Text {
                        font { family: Theme.fontUi; pixelSize: 12 }
                        text: pill.info.thread ? "Open thread ↗" : pill.info.state
                        color: Theme.subtext
                        MouseArea {
                            anchors.fill: parent
                            enabled: !!pill.info.thread
                            cursorShape: Qt.PointingHandCursor
                            onClicked: Hermes.send("open")
                        }
                    }
                }
                RowLayout {
                    anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 14; bottomMargin: 8 }
                    height: 34
                    spacing: 18
                    Action {
                        visible: !!pill.reply && (pill.showAll || answer.truncated)
                        text: pill.showAll ? "Show less" : "Show more"
                        color: Theme.accent
                        onActivated: {
                            pill.showAll = !pill.showAll;
                            Qt.callLater(scroll.follow);
                        }
                    }
                    Item { Layout.fillWidth: true }
                    Action {
                        visible: !!pill.info.result
                        text: "Dismiss"
                        onActivated: Hermes.send("dismiss")
                    }
                    Action {
                        visible: !!pill.info.active
                        text: "Hang up"
                        onActivated: Hermes.send("hangup")
                    }
                    Action {
                        visible: !!pill.info.working && !!pill.info.task
                        text: "■ Stop task"
                        color: Theme.urgent
                        onActivated: Hermes.send("stopTask")
                    }
                }
                Flickable {
                    id: scroll
                    anchors { fill: parent; margins: 16; topMargin: 48; bottomMargin: 54 }
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    contentHeight: body.implicitHeight
                    contentWidth: width
                    // Follow new text, not heartbeat frames, so scrolling back sticks.
                    function follow() {
                        const bottom = Math.max(0, contentHeight - height);
                        contentY = pill.showAll ? Math.min(answer.y, bottom) : bottom;
                    }
                    onContentHeightChanged: Qt.callLater(follow)
                    onHeightChanged: Qt.callLater(follow)
                    Column {
                        id: body
                        width: scroll.width
                        spacing: 12
                        component Caption: Text {
                            width: body.width
                            visible: text.length > 0
                            color: Theme.text
                            textFormat: Text.PlainText
                            wrapMode: Text.Wrap
                            font { family: Theme.fontUi; pixelSize: 15 }
                            lineHeight: 1.2
                            onTextChanged: Qt.callLater(scroll.follow)
                        }
                        Caption {
                            text: pill.info.transcript || ""
                            color: pill.info.reply ? Theme.subtext : Theme.text
                        }
                        Rectangle {
                            width: body.width; height: 1
                            visible: !!pill.info.transcript && !!pill.info.reply
                            color: Theme.glassBorder
                        }
                        Caption {
                            id: answer
                            text: pill.reply
                            maximumLineCount: pill.showAll || !pill.info.result ? 2147483647 : 4
                            elide: pill.showAll || !pill.info.result ? Text.ElideNone : Text.ElideRight
                        }
                        Caption {
                            text: pill.info.working ? "Working · " + (pill.info.tool || pill.agent) : pill.info.transcript || pill.reply ? "" : Hermes.detail || pill.info.state
                            color: Theme.subtext
                        }
                    }
                }
                Rectangle {
                    visible: scroll.contentHeight > scroll.height
                    width: 3; radius: 2
                    height: scroll.height * scroll.visibleArea.heightRatio
                    x: parent.width - 9
                    y: scroll.y + scroll.height * scroll.visibleArea.yPosition
                    color: Theme.subtext
                }
            }
        }
    }
    readonly property bool active: info.state !== "idle" || !!info.mic || !!Hermes.detail || !!Hermes.notice
    readonly property string label: Hermes.modes.find(m => m.value === Hermes.mode)?.label ?? "Wake"
    width: Math.min(Math.max(0, room), active ? 440 : info.wakeArmed ? 294 : 218)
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
            visible: Hermes.online
            text: pill.label
            onActivated: {
                if (Hermes.mode === "conversation") Hermes.send("hangup");
                else Hermes.setMode(Hermes.mode === "ptt" ? "off" : "ptt");
            }
        }
        Action {
            visible: Hermes.online && Hermes.mode === "ptt" && !pill.info.active && !Hermes.muted && !pill.info.busy
            text: "Talk"
            color: Theme.accent
            onActivated: Hermes.setMode("conversation")
        }
        Action {
            Layout.fillWidth: true
            elide: Text.ElideRight
            maximumLineCount: 1
            text: {
                if (Hermes.notice) return Hermes.notice;
                if (!Hermes.online) return "Desktop offline";
                const s = pill.info;
                const state = s.state === "idle" ? "Hermes" : s.state;
                if (pill.expanded) {
                    const status = s.state === "idle" && s.reply ? "Reply" : state;
                    return [pill.agent, pill.engine, status, s.tool].filter(Boolean).join("  ·  ");
                }
                return state + (Hermes.detail ? " · " + Hermes.detail : "");
            }
            onActivated: if (pill.info.thread) Hermes.send("open")
        }
        Action {
            visible: Hermes.online
            text: pill.info.mic ? "● LIVE" : Hermes.muted ? "Muted" : "Mic"
            color: pill.info.mic ? Theme.ok : Theme.subtext
            onActivated: Hermes.send("mute", !Hermes.muted)
        }
        Action {
            visible: !!pill.info.wakeArmed
            text: "◉ Wake armed"
            color: Theme.ok
            onActivated: Hermes.setMode("off")
        }
    }
}
