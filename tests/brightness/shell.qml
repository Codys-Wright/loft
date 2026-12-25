import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

// tests/brightness/run.sh, with a slow fake ddcutil.
ShellRoot {
    id: root

    function shown() {
        return Brightness.displays.filter(d => d.kind === "ddc").map(d => Math.round(d.value * 100)).join(" ");
    }

    // What the first monitor is set to.
    FileView {
        id: monitor
        path: `${Quickshell.env("T")}/4`
        preload: false
        blockAllReads: true
    }

    Component.onCompleted: Brightness.refresh()

    SequentialAnimation {
        running: true
        PauseAnimation { duration: 2500 } // the monitors are read
        ScriptAction { script: Brightness.set("ddc-4", 0.9) }
        PauseAnimation { duration: 500 }
        ScriptAction { script: Brightness.set("ddc-4", 0.3) }
        PauseAnimation { duration: 3000 }
        ScriptAction {
            script: {
                monitor.reload();
                console.log(`GOT shown ${root.shown()}`);
                console.log(`GOT monitor ${monitor.text().trim()}`);
                // The panel opens a minute later: they are read again.
                Brightness.probedAt = 1;
                Brightness.refresh();
            }
        }
        PauseAnimation { duration: 800 }
        ScriptAction { script: Brightness.set("ddc-4", 0.6) } // while it reads
        PauseAnimation { duration: 2500 }
        ScriptAction {
            script: {
                monitor.reload();
                console.log(`GOT shown ${root.shown()}`);
                console.log(`GOT monitor ${monitor.text().trim()}`);
                Qt.quit();
            }
        }
    }
}
