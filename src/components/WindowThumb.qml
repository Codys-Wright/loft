import QtQuick
import QtQuick.Effects
import qs.services

// A window's picture, fitted into this item with rounded corners: a still
// from KWinThumbs (KWin's ScreenShot2), taken when this becomes active and
// every `interval` ms (at least 2 s) after. A capture that fails keeps the
// last still. `ready` says a picture is showing; callers show their icon
// fallback until then (or when there is none at all).
Item {
    id: root

    property int windowId: -1
    property bool active: true
    // Refresh period while active, ms (0: one still).
    property int interval: 1000
    property real radius: 8

    readonly property bool wanted: KWinThumbs.enabled && active && windowId >= 0
    readonly property string still: wanted ? KWinThumbs.url(windowId) : ""
    readonly property bool ready: still !== "" && stillImage.status === Image.Ready
    // The picture's size inside this item.
    readonly property real paintedWidth: ready ? stillImage.width : 0
    readonly property real paintedHeight: ready ? stillImage.height : 0

    // Cards opening together share one batch.
    function askStill() {
        if (wanted)
            KWinThumbs.request([windowId], 1000);
    }
    onWantedChanged: askStill()
    onWindowIdChanged: askStill()
    Component.onCompleted: askStill()
    Timer {
        running: root.wanted && root.interval > 0
        interval: Math.max(2000, root.interval)
        repeat: true
        onTriggered: KWinThumbs.request([root.windowId], 1500)
    }

    // Fitted, keeping the window's proportions.
    Image {
        id: stillImage
        readonly property real k: implicitWidth > 0 && implicitHeight > 0 ? Math.min(root.width / implicitWidth, root.height / implicitHeight) : 0
        anchors.centerIn: parent
        width: implicitWidth * k
        height: implicitHeight * k
        source: root.still
        cache: false
        // A small local PNG: loading in place swaps stills without a gap.
        asynchronous: false
        smooth: true
        mipmap: true
        visible: false
    }

    Rectangle {
        id: mask
        width: root.paintedWidth
        height: root.paintedHeight
        anchors.centerIn: parent
        radius: root.radius
        visible: false
        layer.enabled: true
    }
    MultiEffect {
        visible: root.ready
        source: stillImage
        anchors.centerIn: parent
        width: root.paintedWidth
        height: root.paintedHeight
        maskEnabled: true
        maskSource: mask
        maskThresholdMin: 0.5
        maskSpreadAtMin: 1
    }
}
