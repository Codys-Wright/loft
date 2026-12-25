import QtQuick
import "services"
import "guard.js" as Guard

// A theme's own lock design (docs/THEME-FORMAT-LOCK.md) in the locker or its
// preview. The properties below are the contract: a design's file resolves
// unqualified names through this object, so `lock`, `sddm`, `userModel`,
// `config`, … work in it as SDDM's context properties do in a greeter.
//
// It runs in the process that checks the password, and that process ending is
// what unlocks: only a design the user allowed gets here (LoftLock.qml).
Item {
    id: surface

    // LoftLock.qml.
    required property Item feed
    // The design's entry file, an absolute path.
    required property string main

    readonly property string dir: main.substring(0, main.lastIndexOf("/"))

    signal broken(string message)
    signal shown

    // Its theme.conf; read before the design loads.
    property var config: ({})

    readonly property QtObject lock: QtObject {
        readonly property string userName: surface.feed.host.userName
        readonly property string realName: surface.feed.realName || surface.feed.host.userName
        readonly property var avatarSources: surface.feed.avatarSources
        readonly property bool busy: surface.feed.host.busy
        readonly property string info: surface.feed.host.info
        readonly property bool capsLock: surface.feed.capsLock
        readonly property bool showInput: surface.feed.host.showInput
        readonly property var screen: surface.Window.window?.screen ?? null
        readonly property bool isGreeter: false
        readonly property var theme: Theme
        readonly property string wallpaper: surface.feed.wallpaper

        signal failed(string message)

        function tryUnlock(password) {
            surface.feed.host.tryUnlock(password);
        }
    }

    readonly property QtObject sddm: QtObject {
        readonly property string hostName: ""
        readonly property bool canPowerOff: false
        readonly property bool canReboot: false
        readonly property bool canSuspend: false
        readonly property bool canHibernate: false
        readonly property bool canHybridSleep: false

        signal loginFailed
        signal loginSucceeded
        signal informationMessage(string message)

        // A lock only ever authenticates the user who owns the session.
        function login(user, password, session) {
            surface.feed.host.tryUnlock(password);
        }
        // Power actions belong to the session, not the lock screen.
        function powerOff() {}
        function reboot() {}
        function suspend() {}
        function hibernate() {}
        function hybridSleep() {}
    }

    readonly property ListModel userModel: ListModel {
        readonly property string lastUser: surface.feed.host.userName
        readonly property int lastIndex: 0
        readonly property int disableAvatarsThreshold: 7
    }

    readonly property ListModel sessionModel: ListModel {
        readonly property int lastIndex: 0
    }

    readonly property QtObject keyboard: QtObject {
        readonly property bool capsLock: surface.feed.capsLock
        property bool numLock: false
    }

    Connections {
        target: surface.feed.host

        function onFailed(message) {
            surface.lock.failed(message);
            surface.sddm.loginFailed();
        }
    }

    Component.onCompleted: {
        userModel.append({
            name: feed.host.userName,
            realName: feed.realName || feed.host.userName,
            homeDir: feed.homeDir,
            icon: feed.avatarSources[0] ?? "",
            needsPassword: true
        });
        sessionModel.append({
            name: "Current session",
            file: "",
            exec: "",
            comment: ""
        });
        feed.read(dir + "/theme.conf", text => {
            surface.config = Guard.parseConf(text);
            surface.load();
        });
    }

    function load() {
        const url = "file://" + main.split("/").map(encodeURIComponent).join("/");
        // Made in this object's context: that's what puts the names above in scope.
        const c = Qt.createComponent(url, Component.PreferSynchronous);
        if (c.status === Component.Ready) {
            design.sourceComponent = c;
            if (design.item) {
                focusDesign();
                shown();
                return;
            }
        }
        broken(c.errorString().trim() || "it couldn't be created");
    }

    // To the field the design gave `focus: true`, else to its root. (Focusing
    // the root first would take it from a field in a root that's no FocusScope.)
    function focusDesign() {
        design.forceActiveFocus();
        if (design.Window.activeFocusItem === design)
            design.item?.forceActiveFocus();
    }

    Loader {
        id: design
        anchors.fill: parent
        focus: true
    }
}
