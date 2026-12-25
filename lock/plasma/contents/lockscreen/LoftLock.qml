import QtQuick
import QtCore
import "services"
import "design"
import "guard.js" as Guard

// The lock design under Plasma's locker: the one chosen in Settings → Lock
// Screen (ThemeDesign.qml), else Loft's own (src/lock/design/MacLock.qml, copied
// in by nix/lock.nix). `host` is LockScreen.qml, or Preview.qml: it owns
// authentication; this file only picks, colors and feeds the design.
//
// There's always a way in. A theme's design that is missing, broken or slow to
// load, or that was on screen when the last greeter died, is replaced by Loft's
// own; and on any theme's design F1 or the button in the corner switches to it.
//
// Colors and wallpaper come from the user's rendered Loft theme, read fresh at
// every lock: <XDG_STATE_HOME>/loft/current/{theme.json,wallpapers.json}.
// Reading files from QML needs QML_XHR_ALLOW_FILE_READ=1 in the greeter's
// environment (set next to PLASMA_DEFAULT_SHELL, see nix/modules/home.nix);
// without it the bundled default theme and the theme gradient are used.
FocusScope {
    id: root

    required property Item host

    readonly property string stateDir: {
        const s = String(StandardPaths.writableLocation(StandardPaths.GenericStateLocation) ?? "");
        const home = String(StandardPaths.writableLocation(StandardPaths.HomeLocation) ?? "");
        return (s !== "" ? s : home + "/.local/state").replace(/^file:\/\//, "") + "/loft";
    }

    property string realName: ""
    property string homeDir: ""
    property string wallpaper: ""

    // ── Which design ─────────────────────────────────────────────────────
    // The theme's design to show, "" = Loft's own; null until it's known.
    property var themeMain: null
    readonly property bool own: themeMain === "" || gaveUp
    property bool gaveUp: false
    // The preview passes its design in; the locker reads the shell's choice.
    readonly property bool preview: host.preview ?? false

    // Kept in the user's state for the next greeter and for Settings: which
    // design is on screen but not proven yet, and why one wasn't used.
    Settings {
        id: report
        location: "file://" + root.stateDir.split("/").map(encodeURIComponent).join("/") + "/lock-report.ini"
    }

    function note(key, value) {
        if (preview)
            return;
        report.setValue(key, value);
        report.sync();
    }

    function choose(design) {
        if (themeMain !== null)
            return;
        const main = design?.main ?? "";
        if (main !== "" && !preview) {
            if (Guard.lastDeath(() => String(report.value("onScreen", ""))) === main) {
                note("onScreen", "");
                refuse(main, "the lock screen stopped while showing it");
                return;
            }
            note("onScreen", main);
        }
        themeMain = main;
    }

    function refuse(main, why) {
        console.warn(`Loft lock screen: ${main}: ${why}; using Loft's own design`);
        note("design", main);
        note("error", why.slice(0, 600));
        note("onScreen", "");
        themeMain = "";
        host.designRefused?.(why);
    }

    // Loft's own design instead, for the rest of this lock.
    function useOwn() {
        if (own)
            return;
        gaveUp = true;
        note("onScreen", "");
    }

    // Reading the choice never takes this long; the screen must not stay empty.
    Timer {
        interval: 1500
        running: root.themeMain === null
        onTriggered: root.choose(null)
    }

    // A design that has been up this long isn't the reason the greeter ends.
    Timer {
        id: proven
        interval: 20000
        onTriggered: root.note("onScreen", "")
    }

    Connections {
        target: Qt.application
        function onAboutToQuit() {
            root.note("onScreen", "");
        }
    }

    // Caps Lock from Plasma's key-state helper, created at runtime so a
    // missing module can never take the design down with it.
    property QtObject capsState: null
    readonly property bool capsLock: capsState?.locked ?? false

    // Same order as Loft's own lock: ~/.face, AccountsService, then the
    // picture the greeter found.
    readonly property var avatarSources: {
        const s = [];
        if (homeDir !== "")
            s.push("file://" + homeDir + "/.face");
        if (host.userName !== "")
            s.push("file:///var/lib/AccountsService/icons/" + host.userName);
        if (host.userImage !== "")
            s.push(host.userImage);
        return s;
    }

    function read(path, done) {
        const xhr = new XMLHttpRequest();
        xhr.onreadystatechange = () => {
            if (xhr.readyState === XMLHttpRequest.DONE)
                done(xhr.responseText || "");
        };
        try {
            xhr.open("GET", "file://" + path);
            xhr.send();
        } catch (e) {
            done("");
        }
    }

    // The desktop's wallpaper for this screen, as `loft greeter sync` picks it
    // (cli/loft/greeter.py): this display's, else the arrangement's, else the
    // theme's default. Displays are keyed "<make> <model> <serial>".
    function pickWallpaper(json) {
        let w = {};
        try {
            w = JSON.parse(json);
        } catch (e) {
            return "";
        }
        const arr = w.arrangement ?? {};
        const scr = root.Window.window?.screen;
        const id = scr ? [scr.manufacturer, scr.model, scr.serialNumber || "Unknown"].join(" ") : "";
        const cands = [(arr.displays ?? {})[id], arr.wallpaper, w["default"]];
        for (const c of cands)
            if (typeof c === "string" && c !== "")
                return "file://" + c.split("/").map(encodeURIComponent).join("/");
        return "";
    }

    Component.onCompleted: {
        Theme.load([root.stateDir + "/current/theme.json", Qt.resolvedUrl("default/theme.json")]);
        read(root.stateDir + "/current/wallpapers.json", text => root.wallpaper = root.pickWallpaper(text));
        // The GECOS name, as Loft's own lock shows it (the greeter only knows
        // the login), then the design, which may read the name only once.
        read("/etc/passwd", text => {
            const f = text.split("\n").map(l => l.split(":")).find(f => f[0] === root.host.userName && f.length >= 6);
            if (f) {
                root.realName = (f[4] ?? "").split(",")[0];
                root.homeDir = f[5];
            }
            if (root.preview)
                root.choose(root.host.design);
            else
                root.read(root.stateDir + "/lockscreen.json", json => root.choose(Guard.parseDesign(json)));
        });
        try {
            capsState = Qt.createQmlObject("import org.kde.plasma.private.keyboardindicator as K; K.KeyState { key: Qt.Key_CapsLock }", root, "capsLock");
        } catch (e) {
            console.warn(`Loft lock screen: no Caps Lock indicator: ${e}`);
        }
    }

    Rectangle {
        anchors.fill: parent
        color: Theme.bg
    }

    Loader {
        anchors.fill: parent
        focus: root.own
        active: root.own
        onLoaded: item.forceActiveFocus()
        sourceComponent: MacLock {
            id: lock
            focus: true
            userName: root.host.userName
            realName: root.realName
            avatarSources: root.avatarSources
            wallpaper: root.wallpaper
            busy: root.host.busy
            info: root.host.info
            capsLock: root.capsLock
            showInput: root.host.showInput
            onSubmitted: password => root.host.tryUnlock(password)

            Connections {
                target: root.host
                function onFailed(message) {
                    lock.fail(message);
                }
            }
        }
    }

    Loader {
        id: themed
        anchors.fill: parent
        focus: !root.own
        active: root.themeMain !== null && !root.own
        sourceComponent: ThemeDesign {
            feed: root
            main: root.themeMain
            onShown: {
                proven.restart();
                if (String(report.value("design", "")) === main) {
                    root.note("design", "");
                    root.note("error", "");
                }
            }
            // After this handler returns: it's inside the object being replaced.
            onBroken: message => Qt.callLater(root.refuse, main, message)
        }
    }

    // ── The way back to Loft's own design ────────────────────────────────
    Item {
        id: wayBack
        anchors.fill: parent
        visible: !root.own && root.themeMain !== null
        z: 1

        property bool hinted: false

        Shortcut {
            sequences: ["F1", "Ctrl+Esc"]
            enabled: wayBack.visible
            onActivated: root.useOwn()
        }

        HoverHandler {
            onPointChanged: {
                wayBack.hinted = true;
                hide.restart();
            }
        }

        Connections {
            target: root.host
            function onFailed() {
                wayBack.hinted = true;
                hide.restart();
            }
        }

        Timer {
            id: hide
            interval: 4000
            onTriggered: wayBack.hinted = false
        }

        Rectangle {
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            anchors.margins: 20
            width: label.implicitWidth + 28
            height: 32
            radius: 16
            color: "#b0000000"
            opacity: wayBack.hinted ? 1 : 0
            visible: opacity > 0
            Behavior on opacity {
                NumberAnimation {
                    duration: 160
                }
            }

            Text {
                id: label
                anchors.centerIn: parent
                text: "Loft’s lock screen  F1"
                color: "#ffffff"
                font.family: Theme.fontUi
                font.pixelSize: 13
            }

            TapHandler {
                onTapped: root.useOwn()
            }
        }
    }

    // Unlocked without a prompt (passwordless account): Return or a click.
    Item {
        id: unlockNow
        anchors.fill: parent
        visible: root.host.readyToUnlock
        onVisibleChanged: if (visible)
            forceActiveFocus()
        Keys.onPressed: event => {
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                root.host.tryUnlock("");
                event.accepted = true;
            }
        }
        TapHandler {
            onTapped: root.host.tryUnlock("")
        }
    }
}
