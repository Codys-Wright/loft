import QtQuick
import Quickshell.Io

// A JSON file Loft writes, that must never lose what it held: one that exists
// but can't be read (broken by a crash, a full disk or a hand edit) is copied
// to `<file>.broken` before anything replaces it. When that copy can't be
// made, nothing is written. Base of ConfigFile (settings) and JsonStore (data).
FileView {
    id: state

    // The last load failed on a file that is there.
    property bool unreadable: false

    // Its directory exists and a broken file was kept: write now.
    signal writable

    printErrors: false
    watchChanges: true
    onFileChanged: reload()
    onLoaded: unreadable = false
    onLoadFailed: error => unreadable = error !== FileViewError.FileNotFound

    function broken() {
        const s = unreadable ? "" : text();
        if (s.trim() === "")
            return unreadable;
        try {
            JSON.parse(s);
            return false;
        } catch (e) {
            return true;
        }
    }

    function prepare() {
        const keep = 'mkdir -p "${1%/*}" && { [ -z "$2" ] || [ ! -s "$1" ] || cp -p --backup=numbered -- "$1" "$1.broken" || mv --backup=numbered -- "$1" "$1.broken"; }';
        preparing.command = ["sh", "-c", keep, "sh", path, broken() ? "1" : ""];
        preparing.running = true;
    }

    readonly property Process preparing: Process {
        onExited: code => {
            if (code === 0)
                state.writable();
            else
                console.warn(`StateFile: ${state.path} is broken and could not be kept; not saved`);
        }
    }
}
