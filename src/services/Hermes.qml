pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import "hermes.js" as H

Singleton {
    id: root
    readonly property bool enabled: Compositor.backend === "kwin" && Settings.menubar.hermesEnabled === true
    readonly property string runtime: Quickshell.env("XDG_RUNTIME_DIR") || ""
    readonly property bool wanted: enabled && !LockState.locked && runtime.startsWith("/")
    readonly property string output: Settings.menubar.hermesOutput ?? ""
    readonly property var screen: Displays.resolve(output) ?? [...Displays.screens].sort((a, b) => b.x - a.x)[0] ?? null
    readonly property var modes: [
        { value: "off", label: "Off" },
        { value: "ptt", label: "Ready" },
        { value: "conversation", label: "Talk" }
    ]
    property string feedback: ""
    readonly property string notice: feedback || snapshot.notice || ""
    function explain() {
        feedback = H.reason(current);
        if (feedback) feedbackTimer.restart();
    }
    Timer { id: feedbackTimer; interval: 2400; onTriggered: root.feedback = "" }
    property var current: null
    property var gesture: ({})
    readonly property bool online: wanted && sock.connected && current !== null
    readonly property var snapshot: online ? current : ({ state: "idle", mic: false, thread: false })
    readonly property string detail: online ? H.detail(current) : "Desktop offline"
    readonly property string mode: snapshot.mode ?? "off"
    readonly property bool voice: snapshot.voice ?? false
    readonly property bool muted: snapshot.muted ?? false

    function write(line) {
        if (line && wanted && sock.connected) {
            sock.write(line);
            sock.flush();
        }
    }
    function send(cmd, value) {
        if (online) write(H.command(current, cmd, value));
    }
    function setMode(value) {
        send("mode", value);
    }
    function reset() {
        watchdog.stop();
        holdTimer.stop();
        gesture = {};
        current = null;
    }
    function feed(line) {
        if (!wanted || !sock.connected) return;
        const next = H.parse(line, current);
        if (!next) return;
        if (current && (current.owner !== next.owner || current.mode !== next.mode || next.muted)) {
            holdTimer.stop();
            gesture = {};
        }
        current = next;
        watchdog.restart();
    }
    onWantedChanged: if (!wanted) {
        sock.connected = false;
        reset();
    }
    // KWin registers F19 for the session even when the remap is off. Only
    // accept it while the switch's rendered Right Ctrl mapping is present.
    FileView {
        id: keymap
        property bool mapped: false
        path: root.enabled ? `${Settings.stateDir}/xremap/config.json` : ""
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoadFailed: mapped = false
        onLoaded: {
            try {
                mapped = JSON.parse(text()).modmap.some(m => m.remap?.Ctrl_R === "F19");
            } catch (_) {
                mapped = false;
            }
        }
        onMappedChanged: if (!mapped) {
            holdTimer.stop();
            if (root.gesture.held) root.send("ptt", false);
            root.gesture = {};
        }
    }
    Connections {
        target: root.wanted && keymap.mapped ? KWin : null
        function onShortcutKey(id, state) {
            if (id !== "hermes" || (state !== "pressed" && state !== "released")) return;
            const down = state === "pressed";
            if (down) root.explain();
            root.write(H.key(root.gesture, root.current, down, Date.now()));
            if (!down) holdTimer.stop();
            else if (root.gesture.armed && !holdTimer.running) holdTimer.start();
        }
    }
    Timer {
        id: holdTimer
        interval: 220
        onTriggered: {
            root.explain();
            root.write(H.hold(root.gesture, root.current));
        }
    }
    Socket {
        id: sock
        path: root.runtime + "/hermes/voice-v1.sock"
        parser: SplitParser { onRead: line => root.feed(line) }
        onConnectionStateChanged: {
            root.reset();
            if (connected && root.wanted) {
                root.write(H.subscribe());
                watchdog.start();
            }
        }
        onError: error => {}
    }
    Timer {
        id: watchdog
        interval: 12000
        onTriggered: sock.connected = false
    }
    Timer {
        interval: 2500
        running: root.wanted && !sock.connected
        repeat: true
        triggeredOnStart: true
        onTriggered: if (!probe.running) probe.running = true
    }
    // As in Phone.qml, avoid a stream of warnings when the peer isn't installed.
    Process {
        id: probe
        command: ["test", "-S", sock.path]
        onExited: code => {
            if (code === 0 && root.wanted && !sock.connected) {
                sock.connected = false;
                sock.connected = true;
            }
        }
    }
}
