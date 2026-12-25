import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import qs.components
import qs.services

// On-screen display: a glass pill above the dock that appears when the output
// volume or mute changes (keys, apps, the Control Center) and fades out.
// Sound announcements (output switched, microphones muted — Sound.announced)
// show in the same pill as an icon and a line of text. The state lives in
// Hud.qml; this pill is its fallback — with the Dynamic Island on (and
// Settings → Dynamic Island → Show changes in the Dynamic Island), the island
// shows it instead.
PanelWindow {
    id: root

    required property ShellScreen modelData
    readonly property string screenName: modelData?.name ?? "" // null while it is unplugged
    screen: modelData

    readonly property real volume: Hud.value
    readonly property bool muted: Hud.muted
    readonly property string message: Hud.kind === "message" ? Hud.text : ""
    readonly property string messageIcon: Hud.icon

    // Only the focused output shows it (Hud.output). With the island on, only
    // while that display's island is away in full screen (FullscreenChrome);
    // brightness then shows here too (the island's job otherwise).
    readonly property bool shown: Hud.onScreen(screenName) && (Hud.inIsland ? FullscreenChrome.islandConcealedOn(screenName) : Hud.kind !== "brightness")

    // Room for the glass's shadow.
    readonly property int room: 48

    visible: shown || fade.running
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "loft:osd"
    exclusionMode: ExclusionMode.Ignore
    anchors.bottom: true
    margins.bottom: 130 - room
    implicitWidth: (message ? Math.min(560, Math.max(300, messageText.implicitWidth + 92)) : 300) + 2 * room
    implicitHeight: 56 + 2 * room
    color: "transparent"
    mask: Region {}

    BackgroundEffect.blurRegion: blur
    GlassBlur {
        id: blur
        glass: Theme.menuBlur && root.shown ? pill : null
    }

    GlassSurface {
        id: pill
        anchors.fill: parent
        anchors.margins: root.room
        radius: height / 2
        menu: true
        opacity: root.shown ? 1 : 0

        Behavior on opacity {
            NumberAnimation {
                id: fade
                duration: Motion.menuFade
            }
        }

        RowLayout {
            anchors {
                fill: parent
                leftMargin: 18
                rightMargin: 20
            }
            spacing: 14

            Icon {
                size: 20
                color: Theme.menuText
                text: root.message ? root.messageIcon : Hud.levelIcon
            }

            Text {
                id: messageText
                visible: root.message !== ""
                Layout.fillWidth: true
                text: root.message
                elide: Text.ElideRight
                color: Theme.menuText
                font.family: Theme.fontUi
                font.pixelSize: 13
                font.weight: Font.DemiBold
            }

            Rectangle {
                visible: root.message === ""
                Layout.fillWidth: true
                height: 6
                radius: 3
                color: GlassBackdrop.veil(0.18)

                Rectangle {
                    width: parent.width * Math.max(0, Math.min(1, root.volume))
                    height: parent.height
                    radius: 3
                    color: root.muted ? Theme.menuSecondary : Theme.menuText

                    Behavior on width {
                        NumberAnimation {
                            duration: 100
                        }
                    }
                }
            }

            Text {
                visible: root.message === ""
                text: root.muted ? "Muted" : `${Math.round(root.volume * 100)}`
                color: Theme.menuText
                font.family: Theme.fontUi
                font.pixelSize: 13
                font.weight: Font.DemiBold
                Layout.preferredWidth: 40
                horizontalAlignment: Text.AlignRight
            }
        }
    }
}
