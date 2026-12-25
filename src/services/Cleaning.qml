pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Cleaning Mode: wipe the keyboard and screens without typing into apps or
// firing shortcuts. everyday/CleaningMode.qml covers every display and takes
// the keyboard, KWin's shortcuts included, and reports here once input is
// really blocked: only then is it `active`. If that doesn't come, or is lost
// (something else took the keyboard), it ends and says so.
//
// Ways out: the timer, always (here, not in the surfaces: at most maxSeconds);
// holding Esc or the button on screen; Esc five times; or, from elsewhere (ssh):
//
//   qs ipc call cleaning start | stop | toggle | status
//
// Nothing outlives the shell: if it dies, KWin drops its surfaces and with
// them the block.
Singleton {
    id: root

    readonly property int maxSeconds: 300

    // The surfaces should be up. Kept across hot reloads.
    property alias wanted: persist.wanted
    // ms since the epoch when it ends by itself.
    property alias endsAt: persist.endsAt
    property alias startedAt: persist.startedAt

    // Set by the surfaces: keys, clicks and KWin's shortcuts come to them.
    property bool blocked: false
    readonly property bool active: wanted && blocked

    PersistentProperties {
        id: persist
        reloadableId: "cleaning"
        property bool wanted: false
        property real endsAt: 0
        property real startedAt: 0
    }

    // Hold-to-exit progress 0..1 (the surfaces drive it).
    property real holdProgress: 0

    function start() {
        if (wanted || !Features.on("cleaningMode") || LockState.locked)
            return;
        // 0 was "Never" in older settings: there is always an end.
        const s = EverydayConfig.cleaning.seconds;
        startedAt = Date.now();
        endsAt = startedAt + (s > 0 ? Math.min(s, maxSeconds) : maxSeconds) * 1000;
        holdProgress = 0;
        wanted = true;
    }

    function stop() {
        wanted = false;
        blocked = false;
        endsAt = 0;
        holdProgress = 0;
    }

    function toggle() {
        wanted ? stop() : start();
    }

    // Not by the clock alone: one set back would move the end away.
    Timer {
        running: root.wanted
        interval: Math.max(1, Math.min(root.endsAt - root.startedAt, root.maxSeconds * 1000))
        onTriggered: root.stop()
    }

    Timer {
        running: root.wanted && !root.blocked
        interval: 2000
        onTriggered: {
            root.stop();
            Quickshell.execDetached(["notify-send", "-a", "Loft", "-i", "dialog-warning", "Cleaning Mode is off", "The keyboard and mouse couldn't be blocked, so keys and clicks reach your apps."]);
        }
    }

    IpcHandler {
        target: "cleaning"

        function start(): void {
            root.start();
        }
        function stop(): void {
            root.stop();
        }
        function toggle(): void {
            root.toggle();
        }
        function status(): string {
            if (!root.wanted)
                return "off";
            return root.active ? `on ${Math.max(0, Math.ceil((root.endsAt - Date.now()) / 1000))}s` : "starting";
        }
    }
}
