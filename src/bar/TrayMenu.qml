pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Services.SystemTray
import qs.menubar

// A tray icon's menu (com.canonical.dbusmenu), shown by the shell's own
// cascade (MenuState.openContext → MenuPanel) instead of a toolkit popup, so
// it looks and behaves like every other menu. Submenus load when they open;
// the rows follow the app's changes while the menu is up.
Singleton {
    id: root

    // The tray item whose menu is open.
    property var item: null
    // Submenu entries opened so far, each with its own opener.
    property var openers: []
    readonly property bool shown: item !== null && MenuState.open && MenuState.context?.tray === true

    // An opener's entries arrive later (over D-Bus), in a model that is
    // itself replaced then: follow the values, not the model.
    component Opener: QsMenuOpener {
        readonly property var entries: children?.values ?? []
        onEntriesChanged: root.refresh()
    }

    Opener {
        id: top
        menu: root.item?.menu ?? null
    }

    Component {
        id: opener
        Opener {}
    }

    // Reset once the menu is gone (the entries die with their openers, so
    // not before a picked one was sent).
    Connections {
        target: MenuState
        function onOpenChanged() {
            if (!MenuState.open)
                forget.restart();
        }
    }
    Timer {
        id: forget
        interval: 500
        onTriggered: if (!root.shown)
            root.reset(null)
    }

    function reset(trayItem) {
        forget.stop();
        for (const o of openers)
            o.destroy();
        openers = [];
        item = trayItem;
    }

    function toggle(screenName, trayItem, x, y) {
        if (shown && item === trayItem) {
            MenuState.close();
            return;
        }
        reset(trayItem);
        MenuState.openContext(screenName, x, y, "pointer", () => root.entries(top));
        MenuState.context = Object.assign({ tray: true }, MenuState.context);
    }

    function refresh() {
        if (shown)
            MenuState.refreshContext();
    }

    function openerOf(entry) {
        return openers.find(o => o.menu === entry) ?? null;
    }

    function entries(from) {
        return from.entries.map((e, i) => {
            const sub = e.hasChildren ? openerOf(e) : null;
            return {
                key: `tray-${i}-${e.text}`,
                label: e.text,
                enabled: e.enabled,
                separator: e.isSeparator,
                toggle: e.buttonType === QsMenuButtonType.None ? undefined : e.buttonType === QsMenuButtonType.RadioButton ? "radio" : "check",
                checked: e.checkState === Qt.Checked,
                submenu: e.hasChildren,
                children: sub ? entries(sub) : [],
                opened: () => {
                    if (root.openerOf(e))
                        return;
                    root.openers = root.openers.concat([opener.createObject(root, { menu: e })]);
                    root.refresh();
                },
                run: () => e.triggered()
            };
        });
    }
}
