import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import qs.services
import "menuitems.js" as Items

// One row of a menu — the same in every Loft menu: the bar's, the desktop's,
// the dock's, a window's, the tray's (menubar/MenuPanel.qml) and the pop-up
// buttons in Settings (settings/SettingsSelect.qml).
//
// `item`: { label, enabled, separator, header, toggle, checked, shortcut,
// submenu } plus, all optional: `icon` (a Nerd Font glyph, or the icon name
// an app's exported menu carries), `swatch` ([colors…]), `thumb` (an image
// url), `tiles` (a row of little screens, macOS 26's green-button menu).
// `columns` (Items.columns) is what the whole menu needs, so labels line up.
//
// Parts a row doesn't have are never created: menus open often, and most
// rows are a label.
Item {
    id: row

    required property var item
    property bool lit: false
    // Its submenu has the selection now: a quiet highlight stays here.
    property bool trail: false
    property var columns: Items.columns([item], Theme.menuRowInset)
    property string shortcut: ""
    // A header's text on the right (the lit tile's name).
    property string tip: ""
    property int tileIndex: 0

    signal hovered
    signal clicked
    signal tileHovered(int index)
    signal tileClicked(var tile)

    readonly property bool sep: item.separator === true
    readonly property bool header: item.header === true
    readonly property bool on: item.enabled !== false
    readonly property var tiles: item.tiles ?? null
    readonly property bool selected: lit && !trail
    readonly property color fg: !on ? Theme.menuDisabled : selected ? Theme.menuOnSelection : Theme.menuText
    readonly property color fg2: !on ? Theme.menuDisabled : selected ? Theme.menuOnSelection : trail ? Theme.menuText : Theme.menuSecondary

    readonly property real labelX: header ? Theme.menuRowInset : columns.labelX

    Layout.fillWidth: true
    implicitHeight: sep ? Theme.menuSeparatorHeight : tiles ? 34 : header ? 24 : item.thumb ? 34 : Theme.menuRowHeight
    implicitWidth: sep ? 0 : tiles ? 2 * (Theme.menuRowInset - 5) + tiles.length * 40 - 4 : labelX + label.implicitWidth + (shortcut !== "" ? 32 + keys.implicitWidth : 0) + (item.submenu ? 28 : 0) + (header && item.tipGroup ? 150 : 0) + Theme.menuRowInset

    Loader {
        active: row.sep
        anchors.fill: parent
        sourceComponent: MenuSeparator {}
    }

    MenuHighlight {
        visible: !row.sep && !row.tiles
        anchors.fill: parent
        lit: row.lit
        trail: row.trail && row.lit
    }

    Loader {
        active: row.tiles !== null
        x: Theme.menuRowInset - 5
        anchors.verticalCenter: parent.verticalCenter
        sourceComponent: tileRow
    }

    Loader {
        active: row.item.checked === true && !row.sep
        x: Theme.menuRowInset - 4
        anchors.verticalCenter: parent.verticalCenter
        sourceComponent: MenuGlyph {
            text: "󰄬"
            size: 13
            color: row.fg
        }
    }

    // Leading picture: icon, palette swatch or thumbnail.
    Loader {
        readonly property string icon: Items.glyph(row.item.icon)
        active: !row.sep && !row.header && (icon !== "" || !!row.item.swatch || !!row.item.thumb)
        x: row.columns.leadX + (row.columns.lead - width) / 2
        anchors.verticalCenter: parent.verticalCenter
        sourceComponent: row.item.thumb ? thumbnail : row.item.swatch ? swatch : icon_
    }

    component MenuGlyph: Text {
        property real size: 14
        font.family: Theme.fontIcons
        font.pixelSize: size
    }

    Component {
        id: icon_
        MenuGlyph {
            text: Items.glyph(row.item.icon)
            color: row.fg
        }
    }

    Component {
        id: swatch
        Rectangle {
            readonly property var colors: row.item.swatch
            width: 28
            height: 16
            radius: 5
            color: colors[0] ?? "transparent"
            border.width: 1
            border.color: Theme.withAlpha(row.fg, 0.25)

            Row {
                anchors {
                    right: parent.right
                    rightMargin: 3
                    verticalCenter: parent.verticalCenter
                }
                spacing: 2
                Repeater {
                    model: parent.parent.colors.slice(1, 3)
                    delegate: Rectangle {
                        required property var modelData
                        width: 8
                        height: 8
                        radius: 4
                        color: modelData
                    }
                }
            }
        }
    }

    Component {
        id: thumbnail
        Item {
            width: 44
            height: 26

            Image {
                anchors.fill: parent
                source: row.item.thumb
                sourceSize: Qt.size(96, 56)
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                layer.enabled: true
                layer.effect: MultiEffect {
                    maskEnabled: true
                    maskSource: thumbMask
                    maskThresholdMin: 0.5
                    maskSpreadAtMin: 1
                }
            }
            Rectangle {
                id: thumbMask
                anchors.fill: parent
                radius: 5
                visible: false
                layer.enabled: true
            }
            Rectangle {
                anchors.fill: parent
                radius: 5
                color: "transparent"
                border.width: 1
                border.color: Theme.withAlpha(row.fg, 0.2)
            }
        }
    }

    // Tile icons: a little screen each, the window's place filled.
    Component {
        id: tileRow
        Row {
            spacing: 4

            Repeater {
                model: row.tiles
                delegate: Item {
                    id: tile
                    required property var modelData
                    required property int index
                    readonly property bool on: modelData.enabled !== false
                    readonly property bool tileLit: row.lit && on && Math.min(row.tileIndex, row.tiles.length - 1) === index
                    readonly property color fg: !on ? Theme.menuDisabled : tileLit ? Theme.menuOnSelection : Theme.menuText

                    width: 36
                    height: 30

                    MenuHighlight {
                        anchors.fill: parent
                        lit: tile.tileLit
                    }

                    Rectangle {
                        id: screenIcon
                        anchors.centerIn: parent
                        width: 26
                        height: 18
                        radius: 4
                        color: "transparent"
                        border.width: 1.3
                        border.color: Theme.withAlpha(tile.fg, 0.75)

                        Repeater {
                            model: tile.modelData.rects ?? []
                            delegate: Rectangle {
                                required property var modelData
                                required property int index
                                readonly property real iw: screenIcon.width - 5
                                readonly property real ih: screenIcon.height - 5
                                x: 2.5 + iw * modelData[0] / 100 + 0.6
                                y: 2.5 + ih * modelData[1] / 100 + 0.6
                                width: Math.max(1, iw * modelData[2] / 100 - 1.2)
                                height: Math.max(1, ih * modelData[3] / 100 - 1.2)
                                radius: 1.5
                                color: index === 0 ? tile.fg : Theme.withAlpha(tile.fg, 0.4)
                            }
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        onEntered: if (tile.on)
                            row.tileHovered(tile.index)
                        onClicked: if (tile.on)
                            row.tileClicked(tile.modelData)
                    }
                }
            }
        }
    }

    Text {
        id: label
        visible: !row.sep
        x: row.labelX
        width: Math.min(implicitWidth, row.width - x - Theme.menuRowInset - (row.shortcut !== "" ? keys.implicitWidth + 12 : 0) - (row.item.submenu ? 16 : 0))
        anchors.verticalCenter: parent.verticalCenter
        anchors.verticalCenterOffset: row.header ? 2 : 0
        text: row.item.label ?? ""
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: row.header ? Theme.menuSecondary : row.fg
        font.family: Theme.fontUi
        font.pixelSize: row.header ? 11 : 13
        font.weight: row.header ? Font.DemiBold : Font.Normal
        font.features: {
            "tnum": 1
        }
    }

    // The shortcut, a header's tip or the submenu's chevron.
    Text {
        id: keys
        visible: text !== "" && !row.sep
        anchors {
            right: parent.right
            rightMargin: Theme.menuRowInset
            verticalCenter: parent.verticalCenter
            verticalCenterOffset: row.header ? 2 : 0
        }
        text: row.header ? row.tip : row.shortcut
        textFormat: Text.PlainText
        color: row.header ? Theme.menuSecondary : row.fg2
        font.family: Theme.fontUi
        font.pixelSize: row.header ? 11 : 13
    }

    Loader {
        active: row.item.submenu === true && !row.sep
        anchors {
            right: parent.right
            rightMargin: Theme.menuRowInset - 4
            verticalCenter: parent.verticalCenter
        }
        sourceComponent: MenuGlyph {
            text: "󰅂"
            size: 14
            color: row.fg2
        }
    }

    MouseArea {
        anchors.fill: parent
        enabled: !row.sep && !row.tiles
        hoverEnabled: true
        onEntered: if (row.on)
            row.hovered()
        onClicked: if (row.on)
            row.clicked()
    }
}
