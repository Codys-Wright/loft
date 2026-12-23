pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Settings → Lock & Sleep (and the Screen Saver look under Appearance):
// Loft's policy for what happens while the computer sits idle, how it
// sleeps, the power button, the lid and the battery. Always complete and
// Loft's own; stored in $LOFT_STATE_DIR/overrides/lock-sleep.json.
// services/Idle.qml has it carried out.
//
// The first run starts from what was in effect: `loft idle import`
// (cli/loft/kdeidle.py) writes the file from KDE's settings, or from what an
// earlier Loft applied. The values below only shape the file.
//
// Per source: { ac, battery, low }, low = at or below battery.lowPercent.
// Idle times are seconds without input; 0 = never.
Singleton {
    id: root

    readonly property string stateDir: Settings.stateDir
    readonly property string file: `${stateDir}/overrides/lock-sleep.json`

    // The idle steps, in the order they normally happen.
    readonly property var steps: ["dim", "screenSaver", "lock", "displayOff", "sleep"]

    readonly property var sources: ["ac", "battery", "low"]

    readonly property alias idle: cfg.idle
    readonly property alias lock: cfg.lock
    property alias sleepMode: cfg.sleepMode
    property alias powerButton: cfg.powerButton
    property alias lid: cfg.lid
    property alias lidWithDisplay: cfg.lidWithDisplay
    readonly property alias battery: cfg.battery
    readonly property alias screenSaver: cfg.screenSaver
    property alias showHibernate: cfg.showHibernate

    // The file is read and complete: only then is anything saved or applied.
    property bool ready: false
    property string error: ""

    // Seconds for one step on a power source.
    function seconds(step, power) {
        const s = cfg.idle[step];
        return Math.max(0, s?.[power] ?? 0);
    }

    function setSeconds(step, power, secs) {
        const next = Object.assign({}, cfg.idle[step] ?? {});
        next[power] = secs;
        cfg.idle[step] = next;
    }

    FileView {
        id: view
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.loaded()
        onLoadFailed: root.importOnce()
        onAdapterUpdated: if (root.ready)
            writeAdapter()

        JsonAdapter {
            id: cfg

            // 0: not made by `loft idle import` yet.
            property int version: 0

            property JsonObject idle: JsonObject {
                property var dim: ({ ac: 300, battery: 120, low: 60 })
                property var screenSaver: ({ ac: 0, battery: 0, low: 0 })
                property var lock: ({ ac: 300, battery: 300, low: 300 })
                property var displayOff: ({ ac: 600, battery: 300, low: 120 })
                // On the lock screen; -1 = as when unlocked.
                property var displayOffLocked: ({ ac: 60, battery: 60, low: 60 })
                property var sleep: ({ ac: 900, battery: 600, low: 300 })
            }

            property JsonObject lock: JsonObject {
                // Seconds after an idle lock in which input unlocks
                // without a password.
                property int grace: 5
                property bool beforeSleep: true
            }

            // What "sleep" means everywhere: suspend | hibernate |
            // hybrid-sleep | suspend-then-hibernate (systemctl verbs).
            property string sleepMode: "suspend"

            // Hibernate in the system menu (when the computer can).
            property bool showHibernate: true

            // nothing | sleep | suspend | hibernate | poweroff | ask | lock |
            // displayOff | displayToggle.
            property var powerButton: ({ ac: "ask", battery: "ask", low: "ask" })
            property var lid: ({ ac: "sleep", battery: "sleep", low: "sleep" })
            // Closing the lid acts with an external display connected too.
            property bool lidWithDisplay: false

            property JsonObject battery: JsonObject {
                // Warn, and use the "low" values, at or below this (0 = off).
                property int lowPercent: 10
                // At or below this: nothing | sleep | suspend | hibernate |
                // poweroff.
                property int criticalPercent: 5
                property string criticalAction: "hibernate"
                // Warn about a mouse, keyboard or headset at or below this
                // (0 = off).
                property int devicePercent: 10
            }

            // The look (Settings → Appearance → Screen Saver).
            property JsonObject screenSaver: JsonObject {
                // clock: the wallpaper, darkened, under a large clock |
                // drift: the wallpaper slowly panning, small clock |
                // black: black with a dim clock that moves (OLED-safe).
                property string style: "clock"
                property bool showClock: true
                property bool showMedia: true
            }
        }
    }

    Component.onCompleted: view.path = file

    // ── First run ────────────────────────────────────────────────────────
    property bool needsImport: false
    property bool imported: false
    function loaded() {
        if (cfg.version >= 1)
            ready = true;
        else
            importOnce();
    }
    function importOnce() {
        needsImport = true;
        // Settings first: whether it found its file says if Loft ran here
        // before.
        if (imported || !Settings.ready)
            return;
        imported = true;
        importer.running = true;
    }
    Connections {
        target: Settings
        function onReadyChanged() {
            if (root.needsImport)
                root.importOnce();
        }
    }
    Process {
        id: importer
        command: ["loft", "idle", "import"].concat(Settings.fresh ? [] : ["--upgraded"])
        stderr: StdioCollector {
            id: importErr
        }
        onExited: code => {
            if (code !== 0) {
                root.error = importErr.text.trim().split("\n").pop() || `loft idle import failed (${code})`;
                console.warn(`LockSleepConfig: ${root.error}`);
                return;
            }
            // Re-pointed: a watch can't attach to a file that didn't exist.
            view.path = "";
            view.path = root.file;
        }
    }
}
