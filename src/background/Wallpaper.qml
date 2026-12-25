import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.services

// Background layer: what the glass surfaces show through. Source:
// Vibes.wallpaperFor (this screen's active workspace's image: per-workspace and per-display choices, wallpaper sets,
// auto picks, rotation, the theme's default), else the theme's gradient.
// Image changes — a new choice, or switching to a workspace with its own
// image — crossfade (WallpaperView). Each image is cropped around its
// interest (Vibes.focusFor, from the plan's framing) rather than its center:
// on the portrait display a landscape image keeps its subject.
PanelWindow {
    id: root

    required property ShellScreen modelData
    readonly property string screenName: modelData?.name ?? "" // null while it is unplugged
    screen: modelData

    WlrLayershell.layer: WlrLayer.Background
    // KWin takes a surface with this very name for the desktop: its overview
    // shows it behind the windows (black without one), and Show Desktop keeps it.
    WlrLayershell.namespace: "desktop"
    exclusionMode: ExclusionMode.Ignore
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    color: Theme.bg

    // Ultra Performance (PerformanceMode): no image at all, just the window's
    // flat color; the view and everything it decoded are gone.
    Loader {
        anchors.fill: parent
        active: !PerformanceMode.ultra
        sourceComponent: WallpaperView {
            path: Vibes.wallpaperFor(root.screenName)
            screenName: root.screenName
        }
    }

    DesktopMouse {
        anchors.fill: parent
        screenName: root.screenName
    }
}
