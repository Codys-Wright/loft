import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.components
import qs.services
import "switching.js" as Switching

// ⌘Tab app switcher (javiiervm's AltTabOverlay, on niri). niri binds
// ⌘Tab / ⌘⇧Tab to `switcher next|prev` (niri/shell-binds.kdl.in); the first
// call takes the keyboard, so letting go of ⌘ commits (focuses the selected
// app's most recent window) and Escape cancels. Like niri's own switcher the
// panel shows only after `showDelay`: a quick tap goes back to the previous
// app without flashing it. ⌥Tab and ⌘` are niri's window switcher.
//
// `switcher windows` (⌃↓, macOS App Exposé) opens it on the focused app's
// windows instead, one entry per window, and leaves it open (no modifier to
// let go of): ←→ / hover pick, Return / click focuses, Escape closes.
//
// Where niri can capture single windows (niri-loft, WindowCapture), each
// app shows its latest window, refreshed every second while the switcher is
// open, with the app icon on it; elsewhere, just the icon.
PanelWindow {
    id: root

    required property ShellScreen modelData
    screen: modelData

    // switching.js decides when it opens, commits and closes.
    property var st: Switching.closed()
    readonly property bool open: st.open
    // The panel appears once ⌘ has been held this long (niri's open-delay-ms).
    readonly property int showDelay: 120
    readonly property int selected: st.index
    // One entry per app, most recently focused first: { appId, windows[] }.
    // In the windows mode, one entry per window of the focused app.
    property var apps: []
    // The windows mode (App Exposé): stays open until a pick or Escape.
    readonly property bool windowsMode: st.windows

    readonly property bool onThisScreen: (Compositor.focusedWorkspace?.output ?? modelData.name) === modelData.name

    // Window thumbnails, sized so every app fits on the display.
    readonly property bool thumbs: WindowCapture.canWindows
    readonly property int cellW: thumbs ? Math.max(120, Math.min(220, Math.floor((modelData.width - 100) / Math.max(1, apps.length)) - 14)) : 96
    readonly property int cellH: thumbs ? Math.round(cellW * 0.72) : 96

    visible: open
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "loft:switcher"
    WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    // Room for the glass's shadow; clicks there go past the switcher.
    readonly property int room: 48
    implicitWidth: Math.max(240, row.implicitWidth + 40) + 2 * room
    implicitHeight: cellH + 74 + 2 * room
    mask: Region {
        item: panel
    }
    color: "transparent"

    BackgroundEffect.blurRegion: blur
    GlassBlur {
        id: blur
        glass: Theme.menuBlur && root.open && panel.opacity > 0 ? panel : null
    }

    function stamp(w) {
        return w.focus_timestamp ? w.focus_timestamp.secs * 1e9 + w.focus_timestamp.nanos : 0;
    }

    function snapshot() {
        const byApp = {};
        for (const w of Compositor.windows.slice().sort((a, b) => stamp(b) - stamp(a))) {
            const id = w.app_id || "unknown";
            if (!byApp[id])
                byApp[id] = { appId: id, windows: [] };
            byApp[id].windows.push(w);
        }
        return Object.values(byApp);
    }

    // App Exposé: the focused app's windows, most recent first (the focused
    // one selected). A second ⌃↓ closes it, like macOS.
    function showWindows() {
        if (!onThisScreen)
            return;
        if (open) {
            apply(Switching.closed());
            return;
        }
        const appId = Compositor.focusedWindow?.app_id;
        if (!appId)
            return;
        apps = Compositor.windows.filter(w => w.app_id === appId).sort((a, b) => stamp(b) - stamp(a)).map(w => ({
                    appId: appId,
                    windows: [w]
                }));
        apply(Switching.windows(st, apps.length));
        showTimer.stop();
        panel.opacity = 1;
    }

    // Take the new state; a commit focuses the selected app's latest window.
    function apply(next) {
        const target = next.commit ? apps[next.index]?.windows[0].id : undefined;
        st = next;
        if (target !== undefined)
            Compositor.focusWindow(target);
    }

    function step(delta, byKey) {
        if (!onThisScreen)
            return;
        if (!open) {
            apps = snapshot();
            pointerOrigin = null;
            apply(Switching.step(st, delta, apps.length, byKey));
            if (open)
                showTimer.restart();
            return;
        }
        apply(Switching.step(st, delta, apps.length, byKey));
        // Stepping again means ⌘ is held: show the panel now.
        showTimer.stop();
        panel.opacity = 1;
    }

    function commit() {
        apply(Switching.commit(st));
    }

    onOpenChanged: if (!open) {
        showTimer.stop();
        panel.opacity = 0;
    }

    Timer {
        id: showTimer
        interval: root.showDelay
        onTriggered: panel.opacity = 1
    }

    // The pointer the panel appears under isn't a choice: hover selects only
    // once the pointer has moved. A move without a modifier also means that
    // the release was lost.
    property var pointerOrigin: null
    property real steppedAt: 0
    readonly property int holdModifiers: Qt.MetaModifier | Qt.AltModifier | Qt.ControlModifier | Qt.GroupSwitchModifier

    function hovered(area, mouse, index) {
        const p = area.mapToItem(null, mouse.x, mouse.y);
        if (pointerOrigin === null)
            pointerOrigin = p;
        if (Math.abs(p.x - pointerOrigin.x) + Math.abs(p.y - pointerOrigin.y) <= 3)
            return;
        const next = Switching.evidence(st, (mouse.modifiers & holdModifiers) !== 0);
        apply(next.open ? Switching.select(next, index) : next);
    }

    // KWin: the press, its repeats and the release straight from loft-kwin.
    // The shortcut's own command (a systemd unit, then `quickshell ipc`)
    // comes later, even after the release: SwitcherIpc drops it.
    Connections {
        target: Compositor
        enabled: Compositor.capabilities.shortcutKeys === true
        function onShortcutKey(id, state) {
            // ⌘Esc: KWin takes the key, so the surface never sees it.
            if (id === "switcher-cancel" && state === "pressed")
                root.apply(Switching.closed());
            if (state === "released" || (id !== "switcher-next" && id !== "switcher-prev"))
                return;
            // A held Tab repeats 25 times a second: too fast to stop on an app.
            const now = Date.now();
            if (state === "repeated" && (!root.open || now - root.steppedAt < 150))
                return;
            root.steppedAt = now;
            root.step(id === "switcher-next" ? 1 : -1, true);
        }
        function onModifiersHeld(held) {
            root.apply(Switching.modifiers(root.st, held));
        }
    }
    Connections {
        target: KWin
        function onAvailableChanged() {
            if (!KWin.available)
                root.apply(Switching.untrack(root.st));
        }
    }

    // IPC (SwitcherIpc, one handler for all screens).
    Connections {
        target: SwitcherIpc
        function onCommand(cmd) {
            if (cmd === "next")
                root.step(1, false);
            else if (cmd === "prev")
                root.step(-1, false);
            else if (cmd === "commit")
                root.commit();
            else if (cmd === "cancel")
                root.apply(Switching.closed());
            else if (cmd === "windows")
                root.showWindows();
        }
    }

    GlassSurface {
        id: panel
        anchors.fill: parent
        anchors.margins: root.room
        radius: 30
        menu: true
        opacity: 0

        focus: root.open
        readonly property bool hasKeyboard: Window.active
        // Later: closing here hides the window, which changes hasKeyboard
        // again while it is still being evaluated (a binding loop).
        onHasKeyboardChanged: if (!hasKeyboard && root.open)
            Qt.callLater(lostKeyboard)
        function lostKeyboard() {
            if (!hasKeyboard && root.open)
                root.apply(Switching.focusLost(root.st));
        }
        Keys.onReleased: event => {
            // ⌘ let go → commit. ⌘ is Super, the Level3 key (AltGr /
            // Mode_switch) with lv3:lwin_switch, or Alt when niri is nested.
            // Not in the windows mode: ⌃↓ arrives with a Mod that xremap
            // lets go of at once.
            if ([Qt.Key_Alt, Qt.Key_AltGr, Qt.Key_Mode_switch, Qt.Key_Super_L, Qt.Key_Super_R, Qt.Key_Meta, Qt.Key_Control].includes(event.key))
                root.apply(Switching.keyReleased(root.st));
        }
        Keys.onPressed: event => {
            if (event.key === Qt.Key_Escape)
                root.apply(Switching.closed());
            else if (event.key === Qt.Key_Return)
                root.commit();
            else if (event.key === Qt.Key_Right || event.key === Qt.Key_Tab)
                root.step(1, false);
            else if (event.key === Qt.Key_Left || event.key === Qt.Key_Backtab)
                root.step(-1, false);
        }

        ColumnLayout {
            anchors.centerIn: parent
            spacing: 12

            RowLayout {
                id: row
                Layout.alignment: Qt.AlignHCenter
                spacing: 14

                Repeater {
                    model: root.apps

                    delegate: Rectangle {
                        id: cell
                        required property var modelData
                        required property int index
                        readonly property bool current: index === root.selected

                        Layout.preferredWidth: root.cellW
                        Layout.preferredHeight: root.cellH
                        radius: root.thumbs ? 14 : 18
                        color: current ? Theme.withAlpha(Theme.menuText, 0.16) : "transparent"

                        // The app's latest window, captured while the switcher is open
                        // (from the first press, so it's there when the panel shows).
                        WindowThumb {
                            id: thumb
                            anchors {
                                fill: parent
                                margins: 8
                                bottomMargin: 14
                            }
                            windowId: cell.modelData.windows[0].id
                            active: root.thumbs && root.open
                        }

                        // The icon: alone, or on the thumbnail's lower edge.
                        AppIcon {
                            readonly property int side: thumb.ready ? 44 : 72
                            anchors.horizontalCenter: parent.horizontalCenter
                            y: thumb.ready ? parent.height - side - 2 : (parent.height - side) / 2
                            width: side
                            height: side
                            appId: cell.modelData.appId
                        }

                        // Window count badge for apps with several windows.
                        Rectangle {
                            visible: cell.modelData.windows.length > 1
                            anchors {
                                right: parent.right
                                top: parent.top
                                margins: 4
                            }
                            width: 20
                            height: 20
                            radius: 10
                            color: Theme.menuSelection

                            Text {
                                anchors.centerIn: parent
                                text: cell.modelData.windows.length
                                color: Theme.menuOnSelection
                                font.family: Theme.fontUi
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            hoverEnabled: true
                            onPositionChanged: mouse => root.hovered(this, mouse, cell.index)
                            onClicked: {
                                root.apply(Switching.select(root.st, cell.index));
                                root.commit();
                            }
                        }
                    }
                }
            }

            Text {
                Layout.alignment: Qt.AlignHCenter
                Layout.maximumWidth: root.implicitWidth - 2 * root.room - 60
                readonly property var app: root.apps[root.selected]
                text: app ? `${Apps.name(app.appId)}  —  ${app.windows[0].title ?? ""}` : ""
                color: Theme.menuText
                font.family: Theme.fontUi
                font.pixelSize: 14
                font.weight: Font.Medium
                elide: Text.ElideRight
            }
        }
    }
}
