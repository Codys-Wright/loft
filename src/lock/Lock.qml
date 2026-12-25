import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

// The shell's side of the lock screen (docs/KWIN.md §4.3). KWin's screen
// locker locks, checks the password and unlocks, in a process of its own;
// lock/plasma/ is what it shows. This asks for a lock, tells the locker which
// design to use, passes on why one wasn't used, and runs the preview.
//
//   qs ipc call lock lock
Scope {
    id: root

    // Asking never locks twice: the locker ignores it while locked.
    function lock() {
        Quickshell.execDetached(["busctl", "--user", "call", "org.freedesktop.ScreenSaver", "/ScreenSaver", "org.freedesktop.ScreenSaver", "Lock"]);
    }

    Connections {
        target: LockState
        function onLockRequested() {
            root.lock();
        }
    }

    // ── The design, for the locker ───────────────────────────────────────
    // <state>/lockscreen.json: { "design": { main, name } | null }, read at
    // every lock (LoftLock.qml). null = Loft's own: chosen, the only one there
    // is, or because themes' designs aren't allowed (Settings.lock.themeDesigns:
    // they'd run where the password is checked).
    readonly property var forLocker: Settings.lock.themeDesigns && Vibes.lockDesign ? { main: Vibes.lockDesign.main, name: Vibes.lockDesign.name } : null

    // Unknown while the theme's list loads: keep what's there.
    readonly property bool known: Settings.ready && (!Settings.lock.themeDesigns || Vibes.lockKnown)
    readonly property string wanted: known ? JSON.stringify({ design: forLocker }) : ""
    onWantedChanged: write()

    function write() {
        if (wanted !== "" && file.ready && JSON.stringify(file.value) !== wanted)
            file.save(JSON.parse(wanted));
    }

    JsonStore {
        id: file
        path: Settings.stateDir + "/lockscreen.json"
        onReadyChanged: root.write()
        // The shell has the last word on what runs in the locker.
        onValueChanged: root.write()
    }

    // ── What went wrong, from the locker ─────────────────────────────────
    // An ini file (QtCore's Settings): the locker may not write files otherwise.
    FileView {
        path: Settings.stateDir + "/lock-report.ini"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            const get = key => {
                const m = text().match(new RegExp(`^${key}=(.*)$`, "m"));
                const v = m ? m[1].trim() : "";
                if (!v.startsWith('"'))
                    return v;
                try {
                    return JSON.parse(v);
                } catch (e) {
                    return v.slice(1, -1);
                }
            };
            Vibes.lockErrorDesign = get("design");
            Vibes.lockError = get("error");
        }
    }

    // ── Preview ──────────────────────────────────────────────────────────
    Process {
        id: preview
        command: ["quickshell", "-p", (Quickshell.env("LOFT_LOCK_DIR") ?? "") + "/Preview.qml"]
        environment: ({
                QML_XHR_ALLOW_FILE_READ: "1",
                LOFT_LOCK_PREVIEW_DESIGN: Vibes.lockDesign?.main ?? ""
            })
    }

    Connections {
        target: Vibes
        function onLockPreviewRequested() {
            if ((Quickshell.env("LOFT_LOCK_DIR") ?? "") !== "")
                preview.running = true;
            else
                console.warn("lock: LOFT_LOCK_DIR isn't set, so there's no preview");
        }
    }

    IpcHandler {
        target: "lock"

        function lock(): void {
            root.lock();
        }

        function isLocked(): bool {
            return LockState.locked;
        }

        // Show the chosen design without locking; Esc closes it.
        function preview(): void {
            Vibes.previewLock();
        }
    }
}
