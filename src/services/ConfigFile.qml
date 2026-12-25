import QtQuick
import Quickshell.Io

// Settings kept in `file` through a JsonAdapter: changes are saved at once,
// edits made outside are picked up, and the first run creates the file.
StateFile {
    id: config

    required property string file
    // False: changes are not saved (yet).
    property bool saving: true

    onAdapterUpdated: {
        if (!saving)
            return;
        if (broken())
            prepare();
        else
            writeAdapter();
    }
    onLoadFailed: error => {
        if (saving && error === FileViewError.FileNotFound)
            prepare();
    }
    onWritable: {
        writeAdapter();
        // The watch can't attach to a file that didn't exist; re-point the
        // view now that it does, so later edits are picked up.
        path = "";
        path = file;
    }
    // Only now: the adapter has its defaults.
    Component.onCompleted: path = file
}
