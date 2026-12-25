import QtQuick
import Quickshell.Io

// A JSON document kept in a file: `value` is its parsed content (`fallback`
// while the file is missing or was broken from the start), save(v) writes it
// (creating the directory). Edits made outside the shell are picked up.
// Used for data the user builds up — clipboard pins, snippets, the shelf,
// scratchpad notes — as opposed to settings (ClipboardConfig, Settings).
StateFile {
    id: store

    property var fallback: null
    property var value: fallback
    property bool ready: false

    atomicWrites: true
    onLoaded: {
        // Older than what is about to be written.
        if (preparing.running)
            return;
        try {
            value = JSON.parse(text());
        } catch (e) {
            // Read half-written, or broken: keep what was there before.
            console.warn(`JsonStore: ${path} is not valid JSON: ${e}`);
        }
        ready = true;
    }
    onLoadFailed: error => {
        if (!preparing.running && error === FileViewError.FileNotFound)
            value = fallback;
        ready = true;
    }

    property string pending: ""

    function save(v) {
        value = v;
        pending = JSON.stringify(v, null, 2) + "\n";
        prepare();
    }

    onWritable: setText(pending)
}
