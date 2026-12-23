import QtQuick

// Stand-in for Quickshell's IconImage (built into its binary): a synchronous
// Image at the icon's size.
Item {
    property alias source: image.source
    property real implicitSize: 0

    Image {
        id: image
        anchors.fill: parent
        sourceSize: Qt.size(parent.width, parent.height)
    }
}
