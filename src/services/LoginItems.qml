pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// The apps the dock opens at login ("Open at Login", DockMenu): desktop ids,
// through `loft dock autostart`. Changes are written one after the other, and
// the list is read again only when the last one is in, however slow that is.
Singleton {
    id: root

    property var ids: []
    property var queue: []

    function set(id, on) {
        ids = ids.filter(i => i !== id).concat(on ? [id] : []);
        queue = queue.concat([[id, on ? "on" : "off"]]);
        next();
    }

    function next() {
        if (setter.running)
            return;
        if (queue.length === 0) {
            stale = list.running; // it may have read before the change
            list.running = true;
            return;
        }
        const [change, ...rest] = queue;
        queue = rest;
        setter.command = ["loft", "dock", "autostart", "set", ...change];
        setter.running = true;
    }

    Component.onCompleted: list.running = true

    Process {
        id: setter
        stdout: StdioCollector {} // its JSON answer
        onExited: root.next()
    }

    Process {
        id: list
        command: ["loft", "dock", "autostart", "list"]
        stdout: StdioCollector {
            onStreamFinished: {
                // Read before a change that came since: that one reads again.
                if (setter.running || root.queue.length > 0 || root.stale)
                    return;
                try {
                    root.ids = JSON.parse(text).enabled ?? [];
                } catch (e) {}
            }
        }
        onExited: if (root.stale) {
            root.stale = false;
            running = true;
        }
    }
    property bool stale: false
}
