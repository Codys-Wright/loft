pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Settings → Lock & Sleep (and the Screen Saver look under Appearance):
// what happens while the computer sits idle, how it sleeps, and what the
// screen saver shows. Stored in $LOFT_STATE_DIR/overrides/lock-sleep.json;
// services/Idle.qml acts on it.
//
// The idle steps are seconds of no input, separate on power and on
// battery; 0 = never. The first defaults come from Settings.idle (where
// Settings → Lock Screen → When Idle kept them before), else from the Nix
// options programs.loft.idle.lockAfter / .screenOffAfter (through
// LOFT_IDLE_LOCK_AFTER / LOFT_IDLE_SCREEN_OFF_AFTER, "never" = 0). Idle.qml
// passes everything but the screen saver to Plasma. Dim, the sleep mode and
// the critical battery start unset (-1 / ""): KDE's own setting applies
// until one is chosen here.
Singleton {
    id: root

    readonly property string stateDir: Settings.stateDir
    readonly property string file: `${stateDir}/overrides/lock-sleep.json`

    // The idle steps, in the order they normally happen.
    readonly property var steps: ["dim", "screenSaver", "lock", "displayOff", "sleep"]

    readonly property alias idle: cfg.idle
    readonly property alias sleepMode: cfg.sleepMode
    readonly property alias battery: cfg.battery
    readonly property alias screenSaver: cfg.screenSaver
    readonly property alias showHibernate: cfg.showHibernate

    // A first default: what was set earlier in Settings → Lock Screen
    // (Settings.idle, before this page; -1 = not set), else Nix's.
    function seed(idleKey, envName, fallback) {
        const v = Settings.idle?.[idleKey] ?? -1;
        return v >= 0 ? v : envSeconds(envName, fallback);
    }

    function envSeconds(name, fallback) {
        const v = Quickshell.env(name);
        if (v === null || v === undefined || v === "")
            return fallback;
        if (v === "never" || v === "null")
            return 0;
        const n = parseInt(v);
        return isNaN(n) || n < 0 ? fallback : n;
    }

    // Seconds for one step: `power` is "ac" or "battery".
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
        // Not before the file is read: a first default that follows
        // Settings.idle as that loads would overwrite it.
        property bool ready: false
        onLoaded: ready = true
        onAdapterUpdated: if (ready)
            writeAdapter()
        onLoadFailed: error => {
            if (error === FileViewError.FileNotFound)
                mkdir.running = true;
        }

        JsonAdapter {
            id: cfg

            property JsonObject idle: JsonObject {
                // PowerDevil's dimming; -1 = KDE's setting.
                property var dim: ({ ac: -1, battery: -1 })
                property var screenSaver: ({ ac: 0, battery: 0 })
                property var lock: ({
                        ac: root.seed("lockAfter", "LOFT_IDLE_LOCK_AFTER", 300),
                        battery: root.seed("lockAfter", "LOFT_IDLE_LOCK_AFTER", 300)
                    })
                property var displayOff: ({
                        ac: root.seed("screenOffAfter", "LOFT_IDLE_SCREEN_OFF_AFTER", 600),
                        battery: root.seed("screenOffAfter", "LOFT_IDLE_SCREEN_OFF_AFTER", 600)
                    })
                property var sleep: ({
                        ac: Math.max(0, Settings.idle?.suspendAfter ?? 0),
                        battery: Math.max(0, Settings.idle?.suspendAfter ?? 0)
                    })
            }

            // How the computer sleeps on idle and from the menu: suspend |
            // hibernate | hybrid-sleep | suspend-then-hibernate (systemctl
            // verbs), "" = KDE's setting.
            property string sleepMode: ""

            // Hibernate in the system menu (when the computer can).
            property bool showHibernate: true

            // PowerDevil's critical battery: at this % (-1 = KDE's setting)
            // do sleep | hibernate | poweroff | none ("" = KDE's setting).
            property JsonObject battery: JsonObject {
                property int criticalPercent: -1
                property string criticalAction: ""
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

    Process {
        id: mkdir
        command: ["mkdir", "-p", `${root.stateDir}/overrides`]
        onExited: {
            view.writeAdapter();
            view.path = "";
            view.path = root.file;
        }
    }
}
