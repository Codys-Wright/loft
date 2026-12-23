import QtQuick
import qs.services

// The soft shadow under a floating glass surface (Theme.menuShadows): one
// quad around the surface, hollow where the glass is, so the blurred
// backdrop stays clean. Anchored by GlassSurface; nothing drawn offscreen.
ShaderEffect {
    id: root

    property real radius: 0
    readonly property var list: Theme.menuShadows
    readonly property var none: ({ color: "transparent", blur: 0, y: 0 })
    readonly property var first: list[0] ?? none
    readonly property var second: list[1] ?? none

    readonly property real margin: Math.ceil(Math.max(first.blur + Math.abs(first.y), second.blur + Math.abs(second.y)))
    readonly property size size: Qt.size(width, height)
    readonly property vector4d shape: Qt.vector4d(first.blur, first.y, second.blur, second.y)
    readonly property color color0: first.color
    readonly property color color1: second.color

    visible: list.length > 0
    blending: true
    fragmentShader: Qt.resolvedUrl("shaders/glassshadow.frag.qsb")
}
