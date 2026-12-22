pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Which display carries the dock and the menu bar's status area.
//
// The menu bar is on every display; the dock and the right side of the bar
// (status extras, tray, Control Center) live on one display: the main one, or
// the fallback while something on the main display is fullscreen.
//
// Settings.displays.main / .fallback name a display by its identity
// ("Make Model Serial", which survives connector renumbering) or by connector.
// Empty = automatic: main = the largest display, fallback = the nearest
// display to its right (else to its left).
Singleton {
    id: root

    // connector → "Make Model Serial", rebuilt by loft-kwin from KWin's outputs.
    property var identities: ({})
    // connector → model name (for labels: "MPG491CX OLED").
    property var models: ({})

    // Outputs that are off drop out of KWin's screens: keep what was learnt.
    function fromKWinOutputs() {
        const m = Object.assign({}, identities), models = Object.assign({}, root.models);
        for (const o of KWin.displays) {
            m[o.name] = o.identity;
            models[o.name] = o.model || o.name;
        }
        identities = m;
        root.models = models;
    }

    Connections {
        target: KWin
        function onDisplaysChanged() {
            root.fromKWinOutputs();
        }
    }

    readonly property var screens: Quickshell.screens

    // ── Output settings (Settings → Displays, IdentifyOverlay) ────────────
    // Through KScreen (kscreen-doctor; KScreen saves them itself). Records:
    // name, identity, description, modes, mode, scale, transform, logical,
    // enabled, vrr_supported, vrr_enabled, primary, can_disable,
    // hdr_supported, hdr_enabled, vrr_policy.
    readonly property var outputs: KScreen.outputs
    // identity → a change recorded by Loft: none, KScreen keeps its own.
    readonly property var overrides: ({})
    readonly property string error: KScreen.error
    // What the page may offer beyond the common set.
    //   record    changes are Loft's overrides (Reset, "changed here")
    //   primary   KDE's primary display; hdr: HDR on/off
    //   backend   who reports the outputs, for messages
    readonly property var outputCaps: ({
        record: false,
        primary: true,
        hdr: true,
        backend: "KDE (KScreen)"
    })

    function outputByName(name) {
        return outputs.find(o => o.name === name) ?? null;
    }

    // changes: { "<identity or connector>": { mode, scale, transform,
    // position: {x, y}, off, vrr, hdr, primary } }. `live` applies them,
    // `record` keeps them (KScreen already does).
    function setOutputs(changes, live, record, done) {
        KScreen.setOutputs(changes, live, record, done);
    }

    function resetOutputs(list) {
        // Nothing recorded by Loft to reset (outputCaps.record).
    }

    function refreshOutputs() {
        KScreen.refresh();
    }

    // Identify: every screen flashes its name (IdentifyOverlay).
    property bool identifying: false

    function identify() {
        identifying = true;
        identifyTimer.restart();
    }

    Timer {
        id: identifyTimer
        interval: 2500
        onTriggered: root.identifying = false
    }

    function identity(name) {
        return identities[name] ?? name;
    }

    function resolve(pref) {
        if (!pref)
            return null;
        return screens.find(s => s.name === pref || identity(s.name) === pref) ?? null;
    }

    readonly property var mainScreen: resolve(Settings.displays.main) ?? [...screens].sort((a, b) => b.width * b.height - a.width * a.height)[0] ?? null

    readonly property var fallbackScreen: {
        const m = mainScreen;
        const chosen = resolve(Settings.displays.fallback);
        if (chosen && chosen !== m)
            return chosen;
        if (!m)
            return null;
        const others = screens.filter(s => s !== m);
        const right = others.filter(s => s.x >= m.x + m.width).sort((a, b) => a.x - b.x);
        const left = others.filter(s => s.x + s.width <= m.x).sort((a, b) => b.x - a.x);
        return right[0] ?? left[0] ?? others[0] ?? null;
    }

    // The display's current desktop shows a fullscreen window.
    function fullscreenOn(screen) {
        return fullscreenWindowOn(screen) !== null;
    }

    // KWin: the fullscreen window on the display's current desktop and
    // Activity (the focused one first), or null. The bar's title strip acts
    // on it (Bar.qml).
    function fullscreenWindowOn(screen) {
        if (!screen)
            return null;
        const ws = Compositor.workspaces.find(w => w.output === screen.name && w.is_active);
        if (!ws)
            return null;
        const all = Compositor.windows.filter(w => {
            const acts = w.kwin_activities ?? [];
            const here = acts.length === 0 || acts.includes(KWin.currentActivity);
            return w.workspace_id === ws.id && w.is_fullscreen === true && !w.is_minimized && here;
        });
        return all.find(w => w.is_focused) ?? all[0] ?? null;
    }

    readonly property bool mainFullscreen: fullscreenOn(mainScreen)
    readonly property var activeScreen: mainFullscreen && fallbackScreen ? fallbackScreen : mainScreen
    readonly property string activeName: activeScreen?.name ?? ""

    function isActive(screen) {
        return !!screen && screen.name === activeName;
    }

    function refresh() {
        fromKWinOutputs();
    }

    Component.onCompleted: refresh()

    Connections {
        target: Compositor
        function onOutputsChanged() {
            root.refresh();
        }
    }

    IpcHandler {
        target: "displays"

        function status(): string {
            return JSON.stringify({
                main: root.mainScreen?.name ?? null,
                fallback: root.fallbackScreen?.name ?? null,
                mainFullscreen: root.mainFullscreen,
                active: root.activeName
            });
        }
    }
}
