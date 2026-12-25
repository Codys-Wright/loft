import QtQuick
import Quickshell
import qs.services

// tests/quick-changes/run.sh, with slow fake commands.
ShellRoot {
    id: root

    // As Utilities → Cleaner does it: a change to the schedule it shows.
    function schedule(patch) {
        Cleaner.setSchedule(Object.assign({}, Cleaner.scan.schedule, patch));
    }

    SequentialAnimation {
        running: true
        PauseAnimation { duration: 1000 } // the first reads are done
        ScriptAction {
            script: {
                MediaTools.add(["/x/a.mp4"]);
                KdeInput.setRepeat(250, 25);
                LoginItems.set("chat", true);
                LoginItems.set("mail", true);
                Cleaner.rescan();
            }
        }
        PauseAnimation { duration: 100 }
        ScriptAction {
            script: {
                MediaTools.add(["/x/b.mp4"]);
                MediaTools.add(["/x/c.mp4"]);
                KdeInput.setRepeat(KdeInput.repeatDelay, 40);
                LoginItems.set("mail", false); // on a second thought
            }
        }
        PauseAnimation { duration: 2500 } // scanned
        ScriptAction { script: root.schedule({ every: "daily" }) }
        PauseAnimation { duration: 100 }
        ScriptAction { script: root.schedule({ olderThanDays: 7 }) }
        PauseAnimation { duration: 5000 }
        ScriptAction {
            script: {
                console.log(`GOT files ${MediaTools.files.map(f => f.path.replace(/.*\//, "")).join(" ")}`);
                console.log(`GOT repeat ${KdeInput.repeatDelay} ${KdeInput.repeatRate}`);
                console.log(`GOT login ${LoginItems.ids.join(" ")}`);
                const s = Cleaner.scan.schedule;
                console.log(`GOT schedule ${s.every} ${s.olderThanDays}`);
                Qt.quit();
            }
        }
    }
}
