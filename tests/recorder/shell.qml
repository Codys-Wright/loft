import QtQuick
import Quickshell
import qs.services

// Two recordings right after each other: the second one stops while the first
// is still being joined; then one whose recorder fails at once (tests/recorder/run.sh, with fake recorders).
ShellRoot {
    id: root
    property var seen: []

    Connections {
        target: Recorder
        function onFinished(path, ok) {
            root.seen = root.seen.concat([`${path.replace(/.*\//, "")} ${ok}`]);
            console.log(`FINISHED ${root.seen[root.seen.length - 1]}`);
            if (root.seen.length === 3)
                Qt.quit();
        }
    }

    // The first is joined for 3 s after it stops.
    SequentialAnimation {
        running: true
        ScriptAction { script: Recorder.start({ output: "A" }) }
        PauseAnimation { duration: 1200 }
        ScriptAction { script: Recorder.stop() }
        PauseAnimation { duration: 800 }
        ScriptAction { script: Recorder.start({ output: "B" }) }
        PauseAnimation { duration: 600 }
        ScriptAction { script: Recorder.stop() }
        PauseAnimation { duration: 800 }
        ScriptAction { script: Recorder.start({ output: "C" }) }
    }

    Timer {
        interval: 15000
        running: true
        onTriggered: Qt.quit()
    }
}
