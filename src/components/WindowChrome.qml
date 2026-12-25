import QtQuick
import QtQuick.Layouts
import qs.services

// The frame of the shell's own windows (Settings, System Monitor,
// Scratchpad …), Golden Gate style: one glass surface inside KWin's frame
// (Loft's decoration: title bar, traffic lights, outline, round corners), an
// optional edge-to-edge full-height sidebar (no inset, no shadow; SidebarItem rows
// with colored badges), a uniform toolbar (title + `toolbar` items on the
// right; drag it to move the window). The glass dims slightly
// while the window is in the background.
//
//   FloatingWindow {
//       id: window
//       color: "transparent"
//       BackgroundEffect.blurRegion: blur
//       Region { id: blur; item: Theme.blur ? chrome.surface : null; radius: chrome.radius }
//       WindowChrome {
//           id: chrome
//           hostWindow: window
//           title: "Page"
//           sidebar: [ SidebarItem { … } ]
//           toolbar: [ … ]
//           Item { … }            // content, below the toolbar
//       }
//   }
Item {
    id: root

    required property var hostWindow
    property string title
    // 0: no sidebar.
    property real sidebarWidth: 220
    readonly property bool hasSidebar: sidebarWidth > 0
    // A search field at the top of the sidebar; read `searchText`.
    property bool searchable: false
    readonly property string searchText: search.text

    readonly property bool fullscreen: hostWindow?.fullscreen ?? false
    // Active = the focused window is this one.
    readonly property bool active: {
        if (!Compositor.available)
            return true;
        const w = Compositor.focusedWindow;
        return w !== null && w.title === (hostWindow?.title ?? "") && (w.app_id ?? "").indexOf("quickshell") >= 0;
    }
    readonly property alias surface: frame
    // Square inside KWin's frame: Loft's decoration rounds the window.
    readonly property real radius: 0
    readonly property int toolbarHeight: 52

    default property alias content: contentSlot.data
    property alias sidebar: sidebarColumn.data
    property alias toolbar: toolbarSlot.data
    // Items left of the title (Settings' back button).
    property alias leading: leadingSlot.data

    // Enter in the sidebar's search field.
    signal searchAccepted

    function clearSearch() {
        search.text = "";
    }

    function startMove() {
        if (root.hostWindow && !root.fullscreen)
            root.hostWindow.startSystemMove();
    }

    anchors.fill: parent

    GlassSurface {
        id: frame
        anchors.fill: parent
        radius: root.radius
        menu: true
        cards: true
        shadow: false
        showBorder: false
        active: root.active

        // ── Sidebar: flush, full height ─────────────────────────────────
        Item {
            id: sidebarPane
            visible: root.hasSidebar
            width: root.sidebarWidth
            anchors {
                top: parent.top
                bottom: parent.bottom
                left: parent.left
            }

            Rectangle {
                anchors.fill: parent
                topLeftRadius: root.radius
                bottomLeftRadius: root.radius
                color: Theme.css(Theme.neutral.pane ?? (Theme.dark ? "#4a4a4a42" : "#ffffff6b"))
            }

            Rectangle {
                anchors {
                    top: parent.top
                    bottom: parent.bottom
                    right: parent.right
                }
                width: 1
                color: Theme.menuSeparator
            }

            ColumnLayout {
                anchors {
                    fill: parent
                    topMargin: 10
                    leftMargin: 10
                    rightMargin: 10
                    bottomMargin: 10
                }
                spacing: 8

                // Search
                Rectangle {
                    visible: root.searchable
                    Layout.fillWidth: true
                    Layout.preferredHeight: 28
                    radius: Theme.controlRadius
                    color: GlassBackdrop.field
                    border.width: search.activeFocus ? 1 : 0
                    border.color: Theme.withAlpha(Theme.menuSelection, 0.7)

                    Text {
                        id: glass
                        anchors {
                            left: parent.left
                            leftMargin: 8
                            verticalCenter: parent.verticalCenter
                        }
                        text: "󰍉"
                        color: Theme.menuSecondary
                        font.family: Theme.fontIcons
                        font.pixelSize: 13
                    }

                    TextInput {
                        id: search
                        anchors {
                            left: glass.right
                            leftMargin: 6
                            right: parent.right
                            rightMargin: 8
                            verticalCenter: parent.verticalCenter
                        }
                        color: Theme.menuText
                        selectionColor: Theme.withAlpha(Theme.menuSelection, 0.4)
                        font.family: Theme.fontUi
                        font.pixelSize: 13
                        clip: true
                        onAccepted: root.searchAccepted()
                        Keys.onEscapePressed: event => {
                            if (text !== "") {
                                text = "";
                                event.accepted = true;
                            } else {
                                event.accepted = false;
                            }
                        }

                        Text {
                            visible: search.text === ""
                            text: "Search"
                            color: Theme.menuSecondary
                            font: search.font
                        }
                    }
                }

                Flickable {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    contentHeight: sidebarColumn.implicitHeight
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds

                    ColumnLayout {
                        id: sidebarColumn
                        width: parent.width
                        spacing: 2
                    }
                }
            }
        }

        // ── Toolbar + content ───────────────────────────────────────────
        Item {
            id: main
            anchors {
                left: root.hasSidebar ? sidebarPane.right : parent.left
                right: parent.right
                top: parent.top
                bottom: parent.bottom
            }

            Item {
                id: toolbarBar
                anchors {
                    left: parent.left
                    right: parent.right
                    top: parent.top
                }
                height: root.toolbarHeight

                MouseArea {
                    anchors.fill: parent
                    onPressed: root.startMove()
                }

                RowLayout {
                    anchors {
                        left: parent.left
                        right: parent.right
                        leftMargin: root.hasSidebar ? 22 : 18
                        rightMargin: 14
                        verticalCenter: parent.verticalCenter
                    }
                    spacing: 16

                    RowLayout {
                        id: leadingSlot
                        visible: children.length > 0
                        spacing: 4
                    }

                    Text {
                        Layout.fillWidth: true
                        text: root.title
                        elide: Text.ElideRight
                        color: Theme.menuText
                        font.family: Theme.fontUi
                        font.pixelSize: 15
                        font.weight: Font.DemiBold
                    }

                    RowLayout {
                        id: toolbarSlot
                        spacing: 8
                    }
                }
            }

            Item {
                id: contentSlot
                anchors {
                    left: parent.left
                    right: parent.right
                    top: toolbarBar.bottom
                    bottom: parent.bottom
                }
            }
        }
    }
}
