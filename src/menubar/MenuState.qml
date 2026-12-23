pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

// Which bar menu is open, the app menu's contents, and the window commands
// behind it.
//
// Titles are numbered: -3 = the system menu (the NixOS logo, like the Apple
// menu), 0 = the app menu (bold app name), 1… = the focused app's global
// menus (AppMenu.titles). The open menu cascades: `path[i]` is
// the highlighted item key in panel i, and `depth` panels are shown.
//
// Items share one shape for both sources: { key, label, enabled, separator,
// toggle ("check"|"radio"), checked, shortcut ([[mods…, key]]), submenu,
// children, run() }. Global items come from the daemon (numeric `id`, no
// `run`; activated through AppMenu).
Singleton {
    id: root

    property bool open: false
    property string screen: ""
    property int current: -1
    property var path: []
    // The highlighted tile of a highlighted tile row (Arrange.tileRows).
    property int tileIndex: 0
    property int depth: 0
    // "menu" | "about" | "confirm" | "extra" (a status item's panel)
    property string mode: "menu"
    // The open status item (mode "extra"): control id, the bar item it
    // hangs from, and ⌥ details.
    property string extra: ""
    property var anchor: null
    property bool details: false
    // Per screen: the status items with panels, left to right
    // ([{ id, item }]), for hover-switching and arrow keys.
    property var extraItems: ({})
    // The focused window when the menu opened (focus moves to the menu).
    property var target: null
    // Quit waiting for confirmation: { window, count }.
    property var pendingQuit: null
    // Hidden windows: [{ id, workspace, appId }], restored by Show All.
    property var hidden: []
    // A context menu (the dock's): { items: () => [...], x, y, edge } —
    // the point (screen coordinates) on the edge of what was clicked, and
    // which screen edge that sits on (bottom/left/right; "pointer": a title
    // bar's menu, down and right from the point): the menu opens
    // away from it. `current` is -2 while it's open.
    property var context: null
    // Its items, built once on open (and on refreshContext()): rebuilding
    // them on every highlight would recreate the rows under the pointer.
    property var contextItems: []
    // Alt held while a menu is open (Quit → Force Quit, like Option on macOS).
    property bool altHeld: false
    // A generic confirmation card: { title, text, button, icon, run }.
    property var pendingAsk: null

    readonly property bool appMenuOn: Features.on("appMenu")
    readonly property int firstTitle: appMenuOn ? 0 : 1
    // The system menu's title index (before the app menu in the cycle).
    readonly property int systemTitle: -3
    readonly property bool systemMenuOn: Features.on("systemMenu")
    // Seconds left on a confirmation that goes ahead by itself (Restart…).
    property int askLeft: 0
    // Global titles that fit in each screen's bar (MenuBarTitles reports
    // them); the rest go under a "»" title right after.
    property var fits: ({})
    readonly property var window: open ? target : AppMenu.activeWindow

    onOpenChanged: {
        AppMenu.frozen = open;
        if (open)
            fading = false;
    }

    function fitOn(screenName) {
        const f = fits[screenName];
        return f === undefined ? AppMenu.titles.length : Math.min(f, AppMenu.titles.length);
    }

    function setFit(screenName, n) {
        if (fits[screenName] === n)
            return;
        const m = Object.assign({}, fits);
        m[screenName] = n;
        fits = m;
    }

    function titleCountOn(screenName) {
        const f = fitOn(screenName);
        return 1 + f + (f < AppMenu.titles.length ? 1 : 0);
    }

    function isOverflow(screenName, index) {
        return index === 1 + fitOn(screenName) && fitOn(screenName) < AppMenu.titles.length;
    }

    // ── Opening and closing ──────────────────────────────────────────────
    function openTitle(screenName, index) {
        if (index === systemTitle ? !systemMenuOn : index < firstTitle || index >= titleCountOn(screenName))
            return;
        settle();
        context = null;
        if (!open)
            target = AppMenu.activeWindow;
        if (open && current !== index)
            notifyClosed(current);
        screen = screenName;
        current = index;
        path = [];
        depth = 1;
        mode = "menu";
        extra = "";
        anchor = null;
        open = true;
        notifyOpened(index);
        if (index === 0 && (NiriSettings.bindsData.binds ?? []).length === 0)
            NiriSettings.refreshBinds();
    }

    function toggleTitle(screenName, index) {
        if (open && current === index && screen === screenName && mode === "menu")
            close();
        else
            openTitle(screenName, index);
    }

    // Hovering another title while a menu is open switches to it (macOS).
    function hoverTitle(screenName, index) {
        if (context)
            return;
        if (open && (mode === "menu" || mode === "extra") && screen === screenName && (mode === "extra" || current !== index))
            openTitle(screenName, index);
    }

    // ── Status items (extras) ────────────────────────────────────────────
    function setExtraItems(screenName, list) {
        const m = Object.assign({}, extraItems);
        m[screenName] = list;
        extraItems = m;
    }

    function anchorOf(screenName, id) {
        const l = extraItems[screenName] ?? [];
        return (l.find(e => e.id === id) ?? l.find(e => e.id === "overflow"))?.item ?? null;
    }

    function openExtra(screenName, id, anchorItem, withDetails) {
        if (open && mode === "menu")
            notifyClosed(current);
        settle();
        context = null;
        if (!open)
            target = AppMenu.activeWindow;
        screen = screenName;
        current = -1;
        path = [];
        depth = 0;
        extra = id;
        anchor = anchorItem ?? anchorOf(screenName, id);
        details = !!withDetails;
        mode = "extra";
        Nav.item = null;
        open = true;
    }

    function toggleExtra(screenName, id, anchorItem, withDetails) {
        if (open && mode === "extra" && extra === id && screen === screenName && details === !!withDetails)
            close();
        else
            openExtra(screenName, id, anchorItem, withDetails);
    }

    // Hovering another status item (or a title) while a menu is open
    // switches to it, as on macOS.
    function hoverExtra(screenName, id, anchorItem) {
        if (context)
            return;
        if (open && (mode === "menu" || mode === "extra") && screen === screenName && !(mode === "extra" && extra === id))
            openExtra(screenName, id, anchorItem, false);
    }

    function stepExtra(delta) {
        const l = (extraItems[screen] ?? []).filter(e => e.item && e.item.visible);
        const i = l.findIndex(e => e.id === extra);
        const j = i + delta;
        if (j < 0 && titleOrder(screen).length > 0) {
            // Left past the first status item: the last menu title.
            openTitle(screen, titleCountOn(screen) - 1);
            return;
        }
        if (l.length === 0)
            return;
        const e = l[(j + l.length) % l.length];
        openExtra(screen, e.id, e.item, false);
    }

    function extraKey(event) {
        switch (event.key) {
        case Qt.Key_Escape:
            if (!(Nav.root && typeof Nav.root.back === "function" && Nav.root.back()))
                close();
            break;
        case Qt.Key_Down:
            Nav.step(1);
            break;
        case Qt.Key_Up:
            Nav.step(-1);
            break;
        case Qt.Key_Left:
            stepExtra(-1);
            break;
        case Qt.Key_Right:
            stepExtra(1);
            break;
        case Qt.Key_Return:
        case Qt.Key_Enter:
        case Qt.Key_Space:
            Nav.activate();
            break;
        default:
            if (event.text && event.text.length === 1 && /\S/.test(event.text))
                Nav.typeSelect(event.text);
        }
    }

    // Title indices left to right: the system menu, then the app menu's.
    function titleOrder(screenName) {
        const l = systemMenuOn ? [systemTitle] : [];
        for (let i = firstTitle; i < titleCountOn(screenName); i++)
            l.push(i);
        return l;
    }

    function step(delta) {
        if (context)
            return;
        const order = titleOrder(screen);
        const n = order.length;
        const at = order.indexOf(current);
        // Right past the last title (or left past the first): status items.
        const extras = (extraItems[screen] ?? []).filter(e => e.item && e.item.visible);
        if (extras.length > 0 && ((delta > 0 && at === n - 1) || (delta < 0 && at === 0))) {
            const e = delta > 0 ? extras[0] : extras[extras.length - 1];
            openExtra(screen, e.id, e.item, false);
            return;
        }
        if (n <= 1)
            return;
        const next = order[((at + delta) % n + n) % n];
        openTitle(screen, next);
        // Keyboard: highlight the first item.
        const items = itemsAt(0);
        const first = nextSelectable(items, -1, 1);
        if (first >= 0)
            path = [keyOf(items[first])];
    }

    function close() {
        if (!open)
            return;
        notifyClosed(current);
        // What was open stays put while the overlay fades it out. `fading` first:
        // an overlay that unmaps for a moment comes back without its blur.
        fading = !Motion.reduce;
        open = false;
        if (fading)
            fade.restart();
        else
            clear();
    }

    // Forget the closed menu: after its fade, or before another opens.
    // (Stays true until the next one is open, for the same reason.)
    property bool fading: false
    Timer {
        id: fade
        interval: Motion.menuFade
        onTriggered: {
            root.fading = false;
            root.clear();
        }
    }
    function settle() {
        if (!fade.running)
            return;
        fade.stop();
        clear();
    }
    function clear() {
        current = -1;
        depth = 0;
        path = [];
        mode = "menu";
        extra = "";
        anchor = null;
        details = false;
        Nav.item = null;
        pendingQuit = null;
        pendingAsk = null;
        askLeft = 0;
        context = null;
        contextItems = [];
        altHeld = false;
    }

    // A context menu at a point (screen coordinates) of `screenName`, e.g.
    // the dock's: `items` is a function returning the top level, built on
    // open and again by refreshContext() (Alt). `alt`: Alt was held when it
    // opened.
    function openContext(screenName, x, y, edge, items, alt) {
        if (open)
            close();
        settle();
        target = AppMenu.activeWindow;
        context = { items: items, x: x, y: y, edge: edge ?? "bottom" };
        screen = screenName;
        current = -2;
        path = [];
        tileIndex = 0;
        depth = 1;
        mode = "menu";
        altHeld = alt === true;
        contextItems = items();
        open = true;
    }

    function refreshContext() {
        if (context)
            contextItems = context.items();
    }

    // Ask before doing something destructive (the menu's confirm card).
    function ask(screenName, spec) {
        if (open)
            close();
        settle();
        target = null;
        pendingAsk = spec;
        askLeft = spec.countdown ?? 0;
        screen = screenName;
        mode = "confirm";
        depth = 0;
        open = true;
    }

    // A countdown confirmation (Restart…) goes ahead at zero, like macOS.
    Timer {
        interval: 1000
        repeat: true
        running: root.open && root.mode === "confirm" && root.askLeft > 0
        onTriggered: {
            root.askLeft -= 1;
            if (root.askLeft <= 0)
                root.confirmQuit();
        }
    }

    function notifyOpened(index) {
        const t = index >= 1 && !isOverflow(screen, index) ? AppMenu.titles[index - 1] : null;
        if (t)
            AppMenu.open(t.id);
    }

    function notifyClosed(index) {
        const t = index >= 1 && !isOverflow(screen, index) ? AppMenu.titles[index - 1] : null;
        if (t)
            AppMenu.close(t.id);
    }

    // ── The cascade ──────────────────────────────────────────────────────
    function keyOf(item) {
        return item.key ?? `g${item.id}`;
    }

    function topItems() {
        if (context)
            return contextItems;
        if (current === systemTitle)
            return systemItems();
        if (current === 0)
            return appItems(target);
        if (isOverflow(screen, current))
            return AppMenu.titles.slice(fitOn(screen));
        const t = AppMenu.titles[current - 1];
        return t ? (t.children ?? []) : [];
    }

    function itemsAt(level) {
        let items = topItems();
        for (let i = 0; i < level; i++) {
            const parent = items.find(x => keyOf(x) === path[i]);
            items = parent && parent.submenu ? (parent.children ?? []) : [];
        }
        return items;
    }

    function selectable(item) {
        return item && !item.separator && item.enabled !== false;
    }

    function nextSelectable(items, from, delta) {
        for (let n = 1; n <= items.length; n++) {
            const i = ((from + delta * n) % items.length + items.length) % items.length;
            if (selectable(items[i]))
                return i;
        }
        return -1;
    }

    // Highlight `item` in panel `level`; a submenu opens alongside.
    function highlight(level, item, expand) {
        const p = path.slice(0, level);
        p[level] = keyOf(item);
        path = p;
        depth = level + 1 + (expand && item.submenu ? 1 : 0);
        if (expand && item.submenu && item.id !== undefined && item.key === undefined)
            AppMenu.open(item.id);
        // Items that load as they open (a tray menu's submenus).
        else if (expand && item.submenu && item.opened)
            item.opened();
    }

    function trigger(item) {
        if (!selectable(item))
            return;
        if (item.submenu)
            return;
        close();
        // Let the app get keyboard focus back before it acts (Paste…).
        pending = item;
        runLater.restart();
    }

    property var pending: null
    Timer {
        id: runLater
        interval: 80
        onTriggered: {
            const item = root.pending;
            root.pending = null;
            if (!item)
                return;
            if (item.run)
                item.run();
            else if (item.id !== undefined)
                AppMenu.activate(item.id);
        }
    }

    // ── Keyboard (MenuOverlay forwards keys) ─────────────────────────────
    function key(event) {
        if (event.key === Qt.Key_Alt) {
            altHeld = true;
            refreshContext();
            return;
        }
        if (mode === "extra") {
            extraKey(event);
            return;
        }
        if (mode !== "menu") {
            if (event.key === Qt.Key_Escape)
                close();
            else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && mode === "confirm")
                confirmQuit();
            else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && (mode === "about" || mode === "sysabout"))
                close();
            return;
        }
        const level = Math.max(0, depth - 1);
        // The deepest panel with a highlight drives arrows.
        const items = itemsAt(level);
        const i = items.findIndex(x => keyOf(x) === path[level]);
        const cur = i >= 0 ? items[i] : null;
        switch (event.key) {
        case Qt.Key_Escape:
            if (depth > 1) {
                depth -= 1;
                path = path.slice(0, depth);
            } else
                close();
            break;
        case Qt.Key_Down:
        case Qt.Key_Up:
            {
                const n = nextSelectable(items, i, event.key === Qt.Key_Down ? 1 : -1);
                if (n >= 0)
                    highlight(level, items[n], false);
                break;
            }
        case Qt.Key_Right:
            if (cur && cur.tiles) {
                tileIndex = Math.min(cur.tiles.length - 1, tileIndex + 1);
            } else if (cur && cur.submenu && selectable(cur)) {
                highlight(level, cur, true);
                const sub = itemsAt(level + 1);
                const f = nextSelectable(sub, -1, 1);
                if (f >= 0)
                    path = path.concat([keyOf(sub[f])]);
            } else
                step(1);
            break;
        case Qt.Key_Left:
            if (cur && cur.tiles && tileIndex > 0) {
                tileIndex -= 1;
            } else if (depth > 1) {
                depth -= 1;
                path = path.slice(0, depth);
            } else
                step(-1);
            break;
        case Qt.Key_Return:
        case Qt.Key_Enter:
        case Qt.Key_Space:
            if (cur && cur.submenu) {
                highlight(level, cur, true);
                const sub = itemsAt(level + 1);
                const f = nextSelectable(sub, -1, 1);
                if (f >= 0)
                    path = path.concat([keyOf(sub[f])]);
            } else if (cur && cur.tiles)
                trigger(cur.tiles[Math.min(tileIndex, cur.tiles.length - 1)]);
            else if (cur)
                trigger(cur);
            break;
        default:
            // Type to select: mnemonic first, then the first letter.
            if (event.text && event.text.length === 1 && /\S/.test(event.text)) {
                const t = event.text.toLowerCase();
                const match = x => selectable(x) && ((x.mnemonic ?? "").toLowerCase() === t || (x.label ?? "").toLowerCase().startsWith(t));
                let n = -1;
                for (let k = 1; k <= items.length; k++) {
                    const j = ((i < 0 ? -1 : i) + k + items.length) % items.length;
                    if (match(items[j])) {
                        n = j;
                        break;
                    }
                }
                if (n >= 0)
                    highlight(level, items[n], false);
            }
        }
    }

    function keyReleased(event) {
        if (event.key === Qt.Key_Alt) {
            altHeld = false;
            refreshContext();
        }
    }

    // ── The app menu ─────────────────────────────────────────────────────
    function sep(key) {
        return { key: key, separator: true, label: "", enabled: true };
    }

    // niri's bind for an action (no args), as a shortcut chord.
    function niriShortcut(action, args) {
        const binds = NiriSettings.bindsData.binds ?? [];
        const b = binds.find(x => x.action === action && !x.shadowed && JSON.stringify(x.args ?? []) === JSON.stringify(args ?? []));
        if (!b)
            return [];
        const names = { Mod: "Super", Super: "Super", Ctrl: "Control", Control: "Control", Alt: "Alt", Shift: "Shift" };
        return [(b.modifiers ?? []).map(m => names[m] ?? m).concat([b.trigger.length === 1 ? b.trigger.toUpperCase() : b.trigger])];
    }

    // Close Window's chord: niri's close-window bind, else the shell's ⌘Q
    // bind (`quit keyAt`, everyday/QuitGuard.qml), which closes it too.
    function closeShortcut() {
        const own = niriShortcut("close-window");
        if (own.length > 0)
            return own;
        const b = (NiriSettings.bindsData.binds ?? []).find(x => x.action === "spawn" && !x.shadowed && (x.args ?? []).some(a => / quit key(At)?\b/.test(String(a))) && (x.modifiers ?? []).length > 0 && x.trigger.length === 1);
        if (!b)
            return [];
        const names = { Mod: "Super", Super: "Super", Ctrl: "Control", Control: "Control", Alt: "Alt", Shift: "Shift" };
        return [(b.modifiers ?? []).map(m => names[m] ?? m).concat([b.trigger.toUpperCase()])];
    }

    function appItems(w) {
        if (!w)
            return desktopItems();
        const own = Apps.own[w.app_id] !== undefined;
        const name = Apps.name(w.app_id);
        const entry = own ? null : Apps.entry(w.app_id);
        const items = [];
        items.push({ key: "about", label: `About ${name}`, enabled: true, run: () => root.showAbout(w) });

        if (AppMenu.pref("desktopActions") && entry) {
            items.push(sep("s-new"));
            const actions = entry.actions ?? [];
            // The app's own "new window" action, if it has one, beats relaunching.
            const isNew = a => a.id === "new-window" || /^new window$/i.test(a.name);
            const newAction = actions.find(isNew);
            items.push({ key: "new", label: "New Window", enabled: true, run: () => newAction ? newAction.execute() : entry.execute() });
            for (let i = 0; i < actions.length; i++) {
                const a = actions[i];
                if (a !== newAction)
                    items.push({ key: `action-${i}`, label: a.name, enabled: true, run: () => a.execute() });
            }
        }

        if (AppMenu.pref("moveCommands")) {
            items.push(sep("s-move"));
            items.push({ key: "workspace", label: "Move to Workspace", enabled: true, submenu: true, children: workspaceItems(w) });
            if (Spaces.enabled && Spaces.byActivity)
                items.push({ key: "space", label: "Move to Space", enabled: true, submenu: true, children: spaceItems(w) });
            const displays = displayItems(w);
            items.push({ key: "display", label: "Move to Display", enabled: displays.length > 0, submenu: displays.length > 0, children: displays });
        }

        if (AppMenu.pref("windowCommands")) {
            items.push(sep("s-window"));
            if (Compositor.capabilities.floating)
                items.push({ key: "float", label: w.is_floating ? "Tile Window" : "Float Window", enabled: true, shortcut: niriShortcut("toggle-window-floating"), run: () => Compositor.toggleFloating(w.id) });
            items.push({ key: "fullscreen", label: "Toggle Full Screen", enabled: true, shortcut: niriShortcut("fullscreen-window"), run: () => Compositor.toggleFullscreen(w.id) });
            if (Compositor.capabilities.columns)
                items.push({ key: "maximize", label: "Maximize Column", enabled: !w.is_floating, shortcut: niriShortcut("maximize-column"), run: () => {
                        Compositor.maximizeColumn(w.id);
                    } });
            else
                items.push({ key: "maximize", label: "Zoom", enabled: true, run: () => Compositor.maximizeToEdges(w.id) });
            items.push({ key: "center", label: "Center", enabled: true, shortcut: niriShortcut("center-column"), run: () => Compositor.centerWindow(w.id) });
            if (Features.on("arrange"))
                items.push({ key: "arrange", label: "Arrange", enabled: true, submenu: true, children: Arrange.items(w) });
            if (!own)
                items.push({ key: "window-rules", label: "Window Rules", enabled: true, submenu: true, children: WindowRules.menuItems(w.app_id) });
        }

        if (AppMenu.pref("hideCommands")) {
            items.push(sep("s-hide"));
            items.push({ key: "hide", label: `Hide ${name}`, enabled: true, run: () => root.hideApp(w.app_id) });
            const others = Compositor.windows.filter(x => x.app_id !== w.app_id && x.workspace_id === w.workspace_id);
            items.push({ key: "hide-others", label: "Hide Others", enabled: others.length > 0, run: () => root.hideOthers(w) });
            items.push({ key: "show-all", label: "Show All", enabled: hidden.length > 0, run: () => root.showAll() });
        }

        items.push(sep("s-quit"));
        items.push({ key: "close", label: "Close Window", enabled: true, shortcut: closeShortcut(), run: () => Compositor.closeWindow(w.id) });
        items.push({ key: "quit", label: own ? `Close ${name}` : `Quit ${name}`, enabled: true, run: () => root.quit(w) });
        return items;
    }

    function desktopItems() {
        return [
            { key: "about", label: "About loft", enabled: true, run: () => root.showAbout(null) },
            sep("s1"),
            { key: "settings", label: "Settings…", enabled: true, shortcut: [["Super", ","]], run: () => Panels.settingsOpen = true },
            { key: "overview", label: "Overview", enabled: true, shortcut: niriShortcut("toggle-overview"), run: () => Compositor.toggleOverview() },
            sep("s2"),
            { key: "show-all", label: "Show All", enabled: hidden.length > 0, run: () => root.showAll() }
        ];
    }

    // ── The system menu (the NixOS logo) ──────────────────────────────────
    // Power and session commands go through Spotlight's own (the launcher's
    // `commands` provider, launcher/elephant-commands): the same command
    // lines, and in test sessions (loft-dev --session) only logged to
    // <state>/launcher-dryrun.log. The menu asks first itself, so it uses
    // the provider's "now" action (no Spotlight confirm step).
    function systemCommand(id) {
        Quickshell.execDetached(["elephant", "activate", `commands;cmd:${id};now;;`]);
    }

    function systemItems() {
        const items = [];
        items.push({ key: "sys-about", label: "About This Computer", enabled: true, run: () => root.showSystemAbout() });
        items.push(sep("sys-s1"));
        items.push({ key: "sys-settings", label: "System Settings…", enabled: true, shortcut: [["Super", ","]], run: () => Panels.settingsOpen = true });
        if (Features.on("flakeUpdates"))
            items.push({ key: "sys-updates", label: "Flake Updates…", enabled: true, run: () => Utilities.show("updates") });
        const recent = AppUsage.recentApps(10, []).filter(a => Apps.own[a] === undefined && Apps.entry(a));
        if (recent.length > 0) {
            items.push(sep("sys-s2"));
            items.push({
                key: "sys-recent",
                label: "Recent Items",
                enabled: true,
                submenu: true,
                children: [{ key: "sys-recent-h", label: "Applications", header: true, enabled: false }].concat(recent.map(a => ({
                                key: `sys-recent-${a}`,
                                label: Apps.name(a),
                                enabled: true,
                                run: () => Apps.launch(a)
                            })))
            });
        }
        if (Features.on("systemMonitor")) {
            items.push(sep("sys-s3"));
            items.push({ key: "sys-forcequit", label: "Force Quit…", enabled: true, run: () => {
                    SystemStats.monitorSection = "processes";
                    SystemStats.monitorOpen = true;
                } });
        }
        items.push(sep("sys-s4"));
        items.push({ key: "sys-sleep", label: "Sleep", enabled: true, run: () => root.askSleep() });
        items.push({ key: "sys-restart", label: "Restart…", enabled: true, run: () => root.askPower("restart") });
        items.push({ key: "sys-shutdown", label: "Shut Down…", enabled: true, run: () => root.askPower("shutdown") });
        items.push(sep("sys-s5"));
        items.push({ key: "sys-lock", label: "Lock Screen", enabled: true, run: () => LockState.requestLock() });
        items.push({ key: "sys-logout", label: SystemInfo.displayName ? `Log Out ${SystemInfo.displayName}…` : "Log Out…", enabled: true, run: () => root.askPower("logout") });
        return items;
    }

    // The output the system menu / its dialogs belong on.
    function systemScreen() {
        return open && screen !== "" ? screen : (Compositor.focusedWorkspace?.output ?? "");
    }

    // Restart / Shut Down / Log Out: the macOS dialog (countdown optional).
    function askPower(id) {
        const what = {
            restart: { title: "Are you sure you want to restart your computer now?", button: "Restart", icon: "󰜉", later: "the computer will restart" },
            shutdown: { title: "Are you sure you want to shut down your computer now?", button: "Shut Down", icon: "󰐥", later: "the computer will shut down" },
            logout: { title: "Are you sure you want to quit all applications and log out now?", button: "Log Out", icon: "󰍃", later: "you will be logged out" }
        }[id];
        if (!what)
            return;
        const countdown = AppMenu.pref("powerCountdown") ? 60 : 0;
        ask(systemScreen(), {
            title: what.title,
            text: "",
            later: what.later,
            button: what.button,
            icon: what.icon,
            countdown: countdown,
            run: () => id === "logout" ? root.logOut() : root.systemCommand(id)
        });
    }

    // Sleep doesn't ask on macOS; here only where it may not wake (NVIDIA).
    function askSleep() {
        if (!SystemInfo.nvidia) {
            systemCommand("sleep");
            return;
        }
        ask(systemScreen(), {
            title: "Sleep now?",
            text: "This computer has an NVIDIA GPU and may not wake from sleep.",
            button: "Sleep",
            icon: "󰒲",
            run: () => root.systemCommand("sleep")
        });
    }

    // Log Out: let the shell write what it has pending first (Scratchpad's
    // debounced save; Settings write at once), then quit niri.
    function logOut() {
        Scratchpad.flush();
        logOutLater.restart();
    }

    Timer {
        id: logOutLater
        interval: 400
        onTriggered: root.systemCommand("logout")
    }

    function showSystemAbout() {
        settle();
        SystemInfo.refresh();
        target = null;
        screen = systemScreen();
        mode = "sysabout";
        depth = 0;
        open = true;
    }

    function wsLabel(ws) {
        return ws.name ? `${ws.idx}  ${ws.name}` : `Workspace ${ws.idx}`;
    }

    // KWin: Spaces are Activities; the window goes to the space's (and
    // stays there: the space you're in doesn't change).
    function spaceItems(w) {
        return Spaces.spaces.map(s => ({
                    key: `space-${s.id}`,
                    label: s.name,
                    enabled: !!Spaces.activityOf[s.id],
                    toggle: "radio",
                    checked: (w.kwin_activities ?? []).includes(Spaces.activityOf[s.id]),
                    run: () => Spaces.moveWindow(s.id, w.id, false)
                }));
    }

        function workspaceItems(w) {
        const here = Compositor.workspaces.find(x => x.id === w.workspace_id);
        const out = here?.output ?? "";
        const outputs = [...new Set(Compositor.workspaces.map(x => x.output ?? ""))];
        const items = [];
        for (const o of outputs) {
            if (outputs.length > 1)
                items.push({ key: `h-${o}`, label: o, enabled: false });
            for (const ws of Compositor.workspacesOn(o)) {
                if (isParking(ws))
                    continue;
                items.push({
                    key: `ws-${ws.id}`,
                    label: wsLabel(ws),
                    enabled: true,
                    toggle: "radio",
                    checked: ws.id === w.workspace_id,
                    run: () => Compositor.moveWindowToWorkspace(w.id, ws.id, true)
                });
            }
            if (outputs.length > 1 && o !== outputs[outputs.length - 1])
                items.push(sep(`s-${o}`));
        }
        return items;
    }

    function displayItems(w) {
        const here = Compositor.workspaces.find(x => x.id === w.workspace_id)?.output ?? "";
        const outputs = [...new Set(Compositor.workspaces.map(x => x.output ?? ""))].filter(o => o !== "");
        if (outputs.length < 2)
            return [];
        return outputs.map(o => ({
                    key: `out-${o}`,
                    label: o,
                    enabled: o !== here,
                    toggle: "radio",
                    checked: o === here,
                    run: () => Compositor.moveWindowToOutput(w.id, o)
                }));
    }

    // ── Hide: niri has no minimize, so windows park on a named workspace
    // at the bottom of their output ("hidden-<output>"), and Show All
    // brings them back. The parking workspace is unnamed again once empty.
    function parkingName(output) {
        return `hidden-${output}`;
    }

    function isParking(ws) {
        return (ws.name ?? "").startsWith("hidden-");
    }

    function hideWindows(windows) {
        const moved = [];
        // KWin: real minimize (Show All / the dock bring them back).
        if (Compositor.capabilities.minimize) {
            for (const x of windows) {
                if (x.is_minimized)
                    continue;
                Compositor.setMinimized(x.id, true);
                moved.push({ id: x.id, workspace: x.workspace_id, appId: x.app_id });
            }
            hidden = hidden.filter(h => !moved.some(m => m.id === h.id)).concat(moved);
            return;
        }
        for (const x of windows) {
            const ws = Compositor.workspaces.find(s => s.id === x.workspace_id);
            if (!ws || isParking(ws))
                continue;
            const name = parkingName(ws.output ?? "");
            let park = Compositor.workspaces.find(s => s.name === name);
            if (!park) {
                // niri keeps an empty workspace last on each output: claim it.
                const last = Compositor.workspacesOn(ws.output).slice(-1)[0];
                if (!last || last.id === ws.id)
                    continue;
                Compositor.setWorkspaceName(last.id, name);
                park = last;
            }
            Compositor.moveWindowToWorkspace(x.id, park.id, false);
            moved.push({ id: x.id, workspace: x.workspace_id, appId: x.app_id });
        }
        hidden = hidden.filter(h => !moved.some(m => m.id === h.id)).concat(moved);
    }

    // The traffic lights niri draws on server-side-decorated windows: yellow
    // hides (like the menu's Hide), a held green opens the window menu there.
    Connections {
        target: Compositor
        function onWindowMinimizeRequested(id) {
            const w = Compositor.windowMap[id];
            if (w)
                root.hideWindows([w]);
        }
        function onWindowActionsMenuRequested(id, output, x, y) {
            if (Compositor.windowMap[id])
                root.openContext(output, x, y, "pointer", () => root.trafficLightItems(Compositor.windowMap[id]));
        }
    }

    // macOS 26's green-button menu: the tiling choices first, as rows of
    // tile icons (Move & Resize: halves and quarters; Fill & Arrange: fill,
    // center, and this window with the others on its workspace), then full
    // screen and zoom, then moving. niri's tiled windows keep their column
    // choices under Column ▸ (the tiles float them).
    function trafficLightItems(w) {
        if (!w)
            return [];
        const items = [];
        if (Features.on("arrange")) {
            items.push(...Arrange.tileRows(w));
            items.push(sep("s-tiles"));
        }
        items.push({ key: "fullscreen", label: "Enter Full Screen", enabled: true, shortcut: niriShortcut("fullscreen-window"), run: () => Compositor.toggleFullscreen(w.id) });
        if (Compositor.capabilities.columns)
            items.push({ key: "maximize", label: "Maximize Column", enabled: !w.is_floating, shortcut: niriShortcut("maximize-column"), run: () => {
                    Compositor.maximizeColumn(w.id);
                } });
        else
            items.push({ key: "maximize", label: "Zoom", enabled: true, run: () => Compositor.maximizeToEdges(w.id) });
        if (Compositor.capabilities.floating)
            items.push({ key: "float", label: w.is_floating ? "Tile Window" : "Float Window", enabled: true, shortcut: niriShortcut("toggle-window-floating"), run: () => Compositor.toggleFloating(w.id) });
        if (!Features.on("arrange"))
            items.push({ key: "center", label: "Center", enabled: true, shortcut: niriShortcut("center-column"), run: () => Compositor.centerWindow(w.id) });
        if (Features.on("arrange") && Compositor.capabilities.columns && !w.is_floating)
            items.push({ key: "arrange", label: "Column", enabled: true, submenu: true, children: Arrange.items(w) });
        items.push(sep("s-move"));
        const displays = displayItems(w);
        items.push({ key: "display", label: "Move to Display", enabled: displays.length > 0, submenu: displays.length > 0, children: displays });
        items.push({ key: "workspace", label: "Move to Workspace", enabled: true, submenu: true, children: workspaceItems(w) });
        if (Spaces.enabled && Spaces.byActivity)
            items.push({ key: "space", label: "Move to Space", enabled: true, submenu: true, children: spaceItems(w) });
        return items;
    }

    function hideApp(appId) {
        hideWindows(Compositor.windows.filter(x => x.app_id === appId));
    }

    function hideOthers(w) {
        hideWindows(Compositor.windows.filter(x => x.app_id !== w.app_id && x.workspace_id === w.workspace_id));
    }

    function showAll() {
        if (Compositor.capabilities.minimize) {
            for (const w of Compositor.windows)
                if (w.is_minimized)
                    Compositor.setMinimized(w.id, false);
            hidden = [];
            return;
        }
        for (const h of hidden) {
            if (!Compositor.windowMap[h.id])
                continue;
            const back = Compositor.workspaceMap[h.workspace] ? h.workspace : (Compositor.focusedWorkspace?.id ?? 0);
            Compositor.moveWindowToWorkspace(h.id, back, false);
        }
        hidden = [];
        for (const ws of Compositor.workspaces)
            if (isParking(ws))
                Compositor.unsetWorkspaceName(ws.id);
    }

    // ── Quit: close every window of the process; if it outlives them,
    // SIGTERM after forceQuitDelay (only when the pid is this app's alone).
    function quit(w) {
        const count = Compositor.windows.filter(x => x.pid && x.pid === w.pid).length;
        if (count > 1 && AppMenu.pref("confirmQuit")) {
            settle();
            target = w;
            pendingQuit = { window: w, count: count };
            screen = Compositor.workspaces.find(x => x.id === w.workspace_id)?.output ?? screen;
            mode = "confirm";
            depth = 0;
            open = true;
            return;
        }
        doQuit(w);
    }

    function confirmQuit() {
        const q = pendingQuit;
        const a = pendingAsk;
        close();
        if (a)
            a.run();
        else if (q && q.appId)
            doQuitApp(q.appId);
        else if (q)
            doQuit(q.window);
    }

    // Quit an app (the dock): every window with its app id, whichever
    // process owns it; confirms when several are open.
    function quitApp(appId) {
        const ws = Compositor.windows.filter(x => x.app_id === appId);
        if (ws.length === 0)
            return;
        if (ws.length > 1 && AppMenu.pref("confirmQuit")) {
            settle();
            target = ws[0];
            pendingQuit = { window: ws[0], count: ws.length, appId: appId };
            screen = Compositor.workspaces.find(x => x.id === ws[0].workspace_id)?.output ?? screen;
            mode = "confirm";
            depth = 0;
            open = true;
            return;
        }
        doQuitApp(appId);
    }

    function doQuitApp(appId) {
        const ws = Compositor.windows.filter(x => x.app_id === appId);
        const pids = [];
        for (const w of ws) {
            if (!w.pid)
                Compositor.closeWindow(w.id);
            else if (!pids.includes(w.pid)) {
                pids.push(w.pid);
                doQuit(w);
            }
        }
    }

    function doQuit(w) {
        const own = Apps.own[w.app_id] !== undefined;
        const windows = w.pid ? Compositor.windows.filter(x => x.pid === w.pid) : [w];
        for (const x of windows)
            Compositor.closeWindow(x.id);
        const shared = windows.some(x => x.app_id !== w.app_id);
        const delay = AppMenu.pref("forceQuitDelay");
        if (own || shared || !w.pid || delay <= 0)
            return;
        // Same process (comm unchanged) still alive after the delay → TERM.
        Quickshell.execDetached(["sh", "-c", 'c=$(cat /proc/$1/comm 2>/dev/null) || exit 0; sleep "$2"; [ "$(cat /proc/$1/comm 2>/dev/null)" = "$c" ] && kill -TERM "$1"', "loft-quit", String(w.pid), String(delay)]);
    }

    // ── About ────────────────────────────────────────────────────────────
    function showAbout(w) {
        // trigger() closed the menu; reopen as the About card.
        settle();
        target = w;
        screen = (w ? Compositor.workspaces.find(x => x.id === w.workspace_id)?.output : Compositor.focusedWorkspace?.output) ?? screen;
        mode = "about";
        depth = 0;
        open = true;
    }

    // Status items: open one on the focused output (no arguments: the ipc
    // CLI can't pass them together with --path).
    IpcHandler {
        target: "extras"

        function show(id: string, withDetails: bool): void {
            // The status area lives on one display (Displays.activeName).
            const out = Displays.activeName || (Compositor.focusedWorkspace?.output ?? "");
            root.openExtra(out, id, null, withDetails);
        }
        function wifi(): void {
            show("wifi", false);
        }
        function wifiDetails(): void {
            show("wifi", true);
        }
        function bluetooth(): void {
            show("bluetooth", false);
        }
        function bluetoothDetails(): void {
            show("bluetooth", true);
        }
        function sound(): void {
            show("sound", false);
        }
        function soundDetails(): void {
            show("sound", true);
        }
        function nowPlaying(): void {
            show("nowPlaying", false);
        }
        function focus(): void {
            show("focus", false);
        }
        function display(): void {
            show("display", false);
        }
        function battery(): void {
            show("battery", false);
        }
        function clock(): void {
            show("clock", false);
        }
        function camera(): void {
            show("camera", false);
        }
        function inputSource(): void {
            show("inputSource", false);
        }
        function overflow(): void {
            show("overflow", false);
        }
        function details(): void {
            if (root.open && root.mode === "extra")
                root.details = !root.details;
        }
        function close(): void {
            root.close();
        }
        function down(): void {
            root.key({ key: Qt.Key_Down, text: "" });
        }
        function up(): void {
            root.key({ key: Qt.Key_Up, text: "" });
        }
        function left(): void {
            root.key({ key: Qt.Key_Left, text: "" });
        }
        function right(): void {
            root.key({ key: Qt.Key_Right, text: "" });
        }
        function enter(): void {
            root.key({ key: Qt.Key_Return, text: "" });
        }
        function esc(): void {
            root.key({ key: Qt.Key_Escape, text: "" });
        }
    }

    // The system menu (the NixOS logo) on the focused output; its power
    // dialogs straight away (a power key, tests).
    IpcHandler {
        target: "systemmenu"

        function open(): void {
            const out = Compositor.focusedWorkspace?.output ?? "";
            root.openTitle(out, root.systemTitle);
        }
        function close(): void {
            root.close();
        }
        function toggle(): void {
            if (root.open && root.current === root.systemTitle)
                root.close();
            else
                open();
        }
        function about(): void {
            root.showSystemAbout();
        }
        function restart(): void {
            root.askPower("restart");
        }
        function shutdown(): void {
            root.askPower("shutdown");
        }
        function logout(): void {
            root.askPower("logout");
        }
        // The open confirmation: what Enter / the default button does.
        function confirm(): void {
            if (root.open && root.mode === "confirm")
                root.confirmQuit();
        }
        function down(): void {
            root.key({ key: Qt.Key_Down, text: "" });
        }
        function up(): void {
            root.key({ key: Qt.Key_Up, text: "" });
        }
        function right(): void {
            root.key({ key: Qt.Key_Right, text: "" });
        }
        function left(): void {
            root.key({ key: Qt.Key_Left, text: "" });
        }
        function enter(): void {
            root.key({ key: Qt.Key_Return, text: "" });
        }
        function esc(): void {
            root.key({ key: Qt.Key_Escape, text: "" });
        }
    }

    IpcHandler {
        target: "appmenu"

        // Mod+F10: the app menu on the focused output.
        function toggle(): void {
            const out = Compositor.focusedWorkspace?.output ?? "";
            if (root.open)
                root.close();
            else {
                root.openTitle(out, root.firstTitle);
                const items = root.itemsAt(0);
                const f = root.nextSelectable(items, -1, 1);
                if (f >= 0)
                    root.path = [root.keyOf(items[f])];
            }
        }

        // The first global menu (File), keyboard-highlighted.
        function global(): void {
            if (AppMenu.titles.length > 0)
                root.openTitle(Compositor.focusedWorkspace?.output ?? "", 1);
        }

        function close(): void {
            root.close();
        }

        // ⌘H (Super+H, niri/shell-binds.kdl.in): hide the focused app, like
        // the menu's Hide. ⌘M: niri has no minimize, so the focused window
        // alone hides (the dock or Show All brings it back).
        function hide(): void {
            const w = Compositor.focusedWindow;
            if (w)
                root.hideApp(w.app_id);
        }
        function minimize(): void {
            const w = Compositor.focusedWindow;
            if (w)
                root.hideWindows([w]);
        }

        // Debugging / screenshots: arrow keys without a keyboard.
        function right(): void {
            root.key({ key: Qt.Key_Right, text: "" });
        }
        function left(): void {
            root.key({ key: Qt.Key_Left, text: "" });
        }
        function down(): void {
            root.key({ key: Qt.Key_Down, text: "" });
        }
        function up(): void {
            root.key({ key: Qt.Key_Up, text: "" });
        }
        function enter(): void {
            root.key({ key: Qt.Key_Return, text: "" });
        }
    }
}
