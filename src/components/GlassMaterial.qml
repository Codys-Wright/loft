import QtQuick
import qs.services
import "glass.js" as Glass

// The neutral glass itself (GlassSurface `menu`): fill, lens edge, light,
// hairline and shadow, one quad and one pass (shaders/glass.frag). The lens
// and the light go away with Reduce transparency, Increase contrast and blur
// off, which ask for a plain fill.
ShaderEffect {
    id: root

    property real radius: 0
    property color fill: Theme.menuFill
    property bool shadow: true
    property bool outline: true
    // Square against the compositor's own frame: a plain fill that continues it.
    property bool flush: false
    // What the cards on this surface lay over it; the lift leaves them that.
    property real veil: 0

    // An opaque surface (a popup over its own window) is no lens either.
    readonly property bool optical: !flush && fill.a < 0.99 && Theme.menuBlur && !Theme.increaseContrast && !Theme.reduceTransparency
    readonly property var list: shadow ? Theme.menuShadows : []
    readonly property var none: ({ color: "transparent", blur: 0, y: 0 })
    readonly property var first: list[0] ?? none
    readonly property var second: list[1] ?? none

    readonly property real margin: Math.ceil(Math.max(first.blur + Math.abs(first.y), second.blur + Math.abs(second.y)))
    readonly property size size: Qt.size(width, height)
    readonly property vector4d shape: Qt.vector4d(first.blur, first.y, second.blur, second.y)
    readonly property color color0: first.color
    readonly property color color1: second.color
    readonly property color hairline: outline ? Theme.menuHairline : "transparent"
    readonly property color edgeTop: outline ? Theme.menuEdgeTop : "transparent"
    readonly property color rim: outline ? Theme.menuRim : "transparent"
    readonly property color specular: flush ? "transparent" : Theme.menuSpecular
    readonly property color sheen: flush ? "transparent" : Theme.menuSheen
    // Text starts further in than the band, so the edge can be clearer than
    // Theme.menuFill; fully tinted glass has no lens left.
    readonly property real band: Math.min(12, (Math.min(width, height) / 2 - margin) * 0.7)
    readonly property real edgeFill: Theme.dark ? 0.4 : 0.6
    readonly property vector4d optics: Qt.vector4d(band, optical ? edgeFill + (0.95 - edgeFill) * Theme.glass * Theme.glass : 1, optical ? Glass.lift(fill.g, fill.a, Theme.menuSecondary.g, Theme.dark, veil) : 0, optical ? (Theme.dark ? 0.2 : 0.5) * (1 - 0.7 * Theme.glass) : 0)

    blending: true
    fragmentShader: Qt.resolvedUrl("shaders/glass.frag.qsb")
}
