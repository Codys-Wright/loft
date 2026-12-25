pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire

// Who is using a camera, for the bar's green dot (macOS's camera
// indicator): PipeWire video sources linked to a stream, and processes
// holding /dev/video* open directly (OBS, browsers via v4l2). Microphone use
// comes from Sound (capture streams).
//
// Finding the holders means reading every /proc/<pid>/fd: 0.7 s of CPU with
// 1,900 processes, so it never runs on a clock. inotify says when a video
// device is opened or closed (and when one is plugged in), and only then
// is /proc read, once things are quiet for a moment.
Singleton {
    id: root

    readonly property bool enabled: Features.on("cameraIndicator")

    // [{ pid, name }] holding a video device.
    property var v4l2Users: []

    // PipeWire: app streams reading a Video/Source node.
    readonly property var pwUsers: {
        const out = [];
        for (const g of Pipewire.linkGroups.values) {
            const src = g.source;
            const dst = g.target;
            if (!src || !dst || (src.properties["media.class"] ?? "") !== "Video/Source")
                continue;
            const p = dst.properties;
            out.push({ pid: parseInt(p["application.process.id"] ?? "0"), name: p["application.name"] || p["node.name"] || "App" });
        }
        return out;
    }

    readonly property var cameraUsers: {
        const seen = {};
        const out = [];
        for (const u of pwUsers.concat(v4l2Users)) {
            const k = u.pid ? String(u.pid) : u.name;
            if (seen[k])
                continue;
            seen[k] = true;
            out.push(u);
        }
        return out;
    }
    readonly property bool cameraInUse: enabled && cameraUsers.length > 0

    // Where the video devices are (a test's stand-ins: tests/e2e camera.sh).
    readonly property string videoDir: Quickshell.env("LOFT_VIDEO_DIR") || "/dev"
    property bool scanAgain: false

    function rescan() {
        if (scan.running)
            scanAgain = true;
        else if (enabled)
            scan.running = true;
    }

    // Start the open/close watch anew (it names the devices it watches).
    function rewatch() {
        opens.again = opens.running;
        if (opens.running)
            opens.signal(15);
        else
            opens.running = enabled;
    }

    onEnabledChanged: {
        nodes.running = enabled;
        if (!enabled)
            v4l2Users = [];
        rewatch();
    }
    Component.onCompleted: if (enabled) {
        nodes.running = true;
        opens.running = true;
    }

    // Devices plugged in or out, or made readable (udev sets the ACL after
    // creating the node).
    Process {
        id: nodes
        command: ["inotifywait", "-m", "-q", "-e", "create,delete,attrib", "--include", "/video[0-9]+$", "--format", "%f", root.videoDir]
        stdout: SplitParser {
            onRead: _ => replug.restart()
        }
        onExited: if (root.enabled)
            retry.start()
    }
    Timer {
        id: replug
        interval: 500
        onTriggered: root.rewatch()
    }

    // Opens and closes. inotifywait's own "Watches established." is a line
    // too: whoever had a camera open before is found then. Exit 0: no devices.
    Process {
        id: opens
        property bool again: false
        command: ["sh", "-c", 'set -- "$1"/video[0-9]*; [ -e "$1" ] || exit 0; exec inotifywait -m -e open,close --format %e "$@" 2>&1', "sh", root.videoDir]
        stdout: SplitParser {
            onRead: _ => settle.restart()
        }
        onExited: code => {
            const go = again;
            again = false;
            if (!root.enabled)
                return;
            if (go)
                Qt.callLater(() => opens.running = root.enabled);
            else if (code === 0)
                root.v4l2Users = []; // no devices; `nodes` says when one comes
            else
                retry.start();
        }
    }
    Timer {
        id: settle
        interval: 300
        onTriggered: root.rescan()
    }
    // A watch that couldn't start or ended (no permission, no inotify
    // instances left): look now and then instead.
    Timer {
        id: retry
        interval: 60000
        onTriggered: {
            nodes.running = root.enabled;
            opens.running = root.enabled;
            root.rescan();
        }
    }

    Process {
        id: scan
        command: ["sh", "-c", `find /proc -mindepth 3 -maxdepth 3 -path '/proc/[0-9]*/fd/*' -lname "$1/video*" 2>/dev/null | cut -d/ -f3 | sort -u | while read p; do printf '%s %s\\n' "$p" "$(cat /proc/$p/comm 2>/dev/null)"; done`, "sh", root.videoDir]
        stdout: StdioCollector {
            onStreamFinished: root.v4l2Users = text.split("\n").filter(l => l.trim() !== "").map(l => {
                    const i = l.indexOf(" ");
                    return { pid: parseInt(l.slice(0, i)), name: l.slice(i + 1) || "?" };
                })
        }
        onExited: if (root.scanAgain) {
            root.scanAgain = false;
            settle.restart();
        }
    }

    IpcHandler {
        target: "privacy"

        // [{ pid, name }] using a camera now.
        function camera(): string {
            return JSON.stringify(root.enabled ? root.cameraUsers : []);
        }
    }
}
