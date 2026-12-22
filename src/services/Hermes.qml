pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root
    readonly property bool enabled: Compositor.backend === "kwin" && Settings.menubar.hermesEnabled === true
    readonly property bool muted: Settings.menubar.hermesMuted === true
    readonly property bool voice: Settings.menubar.hermesVoice === true
    readonly property string output: Settings.menubar.hermesOutput ?? ""
    readonly property var screen: Displays.resolve(output) ?? [...Displays.screens].sort((a, b) => b.x - a.x)[0] ?? null
    readonly property var modes: [
        { value: "off", label: "Off" },
        { value: "ptt", label: "PTT" },
        { value: "conversation", label: "Talk" },
        { value: "wake", label: "Wake" }
    ]
    property bool conversation: false
    readonly property string mode: conversation ? "conversation" : (Settings.menubar.hermesMode ?? "off")
    property var snapshot: ({ state: "idle" })
    property string reply: ""
    readonly property string config: JSON.stringify({ cmd: "configure", mode: enabled && !LockState.locked ? mode : "off", muted: muted, voice: voice })
    onConfigChanged: if (proc.running) proc.write(config + "\n")
    onEnabledChanged: if (!enabled) conversation = false

    function setMode(value) {
        conversation = value === "conversation";
        AppMenu.setPref("hermesMode", conversation ? "ptt" : value);
    }
    function send(cmd) {
        if (proc.running)
            proc.write(JSON.stringify({ cmd: cmd }) + "\n");
    }
    function update(line) {
        const next = JSON.parse(line);
        if (next.mode) {
            setMode(next.mode);
            return;
        }
        snapshot = next;
        if (next.state === "idle" && next.text) {
            reply = next.text;
            expiry.restart();
        } else if ((!next.mic && next.state !== "listening") || next.text) {
            reply = "";
        }
    }
    Timer {
        id: expiry
        interval: 15000
        onTriggered: root.reply = ""
    }
    Connections {
        target: root.enabled ? KWin : null
        function onShortcutKey(id, state) {
            if (id === "hermes" && (state === "pressed" || state === "released"))
                root.send(state === "pressed" ? "down" : "up");
        }
    }
    Process {
        id: proc
        command: ["loft-hermes"]
        stdinEnabled: true
        running: root.enabled
        onRunningChanged: {
            if (running)
                write(root.config + "\n");
            else {
                root.snapshot = { state: "error", text: "Bridge stopped" };
                root.reply = "";
            }
        }
        stdout: SplitParser {
            onRead: line => root.update(line)
        }
    }
}
