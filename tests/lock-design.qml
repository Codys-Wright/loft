import QtQuick

// Does a lock or login package's design really load where it's used, without
// the shell's modules? Creates each file given (absolute paths) and exits 1 if
// one can't be. Run by the package builds (nix/lock.nix):
//   QT_QPA_PLATFORM=offscreen qml tests/lock-design.qml -- /…/design/MacLock.qml
Window {
    width: 800
    height: 600
    visible: true

    Item {
        id: stage
        anchors.fill: parent
        // What LockScreen.qml gives LoftLock.qml.
        property string userName: "someone"
        property string userImage: ""
        property string info: ""
        property bool busy: false
        property bool showInput: true
        property bool readyToUnlock: false
        signal failed(string message)
        function tryUnlock(password) {}
    }

    Component.onCompleted: {
        const args = Qt.application.arguments;
        const files = args.slice(args.lastIndexOf("--") + 1).filter(f => f.startsWith("/") && f.endsWith(".qml") && !f.endsWith("lock-design.qml"));
        let bad = files.length === 0 ? 1 : 0;
        for (const f of files) {
            const c = Qt.createComponent("file://" + f, Component.PreferSynchronous);
            const item = c.status === Component.Ready ? c.createObject(stage, f.endsWith("/LoftLock.qml") ? { host: stage } : {}) : null;
            if (item) {
                console.log("loads: " + f);
            } else {
                bad = 1;
                console.error("doesn't load: " + f + "\n" + c.errorString());
            }
        }
        Qt.exit(bad);
    }
}
