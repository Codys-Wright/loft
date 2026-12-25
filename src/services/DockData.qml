pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import "fileurl.js" as FileUrl

// What the dock knows beyond the windows: recent files per app (recently-used.xbel
// + editor workspaces, via `loft dock recents`), Open at Login (XDG
// autostart, `loft dock autostart`), Assign To (a window rule, written
// through LoftConfig), docked folders and the
// Trash (DockFolder), and which stack popup is open.
Singleton {
    id: root

    readonly property string stateDir: Quickshell.env("LOFT_STATE_DIR") || `${Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state"}/loft`
    readonly property string dataHome: Quickshell.env("XDG_DATA_HOME") || Quickshell.env("HOME") + "/.local/share"

    // ── Same app? Pins may be desktop ids, windows carry niri app ids ─────
    function entryId(appId) {
        if (Apps.own[appId] !== undefined)
            return appId;
        return Apps.entry(appId)?.id ?? appId;
    }

    function sameApp(a, b) {
        return a === b || (a && b && entryId(a) === entryId(b));
    }

    function windowsOf(appId) {
        return Compositor.windows.filter(w => w.app_id && sameApp(w.app_id, appId));
    }

    function isPinned(appId) {
        return Array.from(Settings.dock.pinned).some(p => sameApp(p, appId));
    }

    function setPinned(appId, on) {
        const l = Array.from(Settings.dock.pinned).filter(p => !sameApp(p, appId));
        if (on)
            l.push(appId);
        Settings.dock.pinned = l;
    }

    // ── Dock profiles ────────────────────────────────────────────────────
    // Everything a dock shows and how it behaves, in one shape:
    //   { pinned, folders, trash, recentCount, iconSize, magnification,
    //     bounce, indicators, enabled, autoHide, position, hidden }
    // Read it through profileFor(screen), never Settings.dock directly.
    // The layers: Settings.dock (defaults) ← the active space's `dock`
    // (Spaces.dock, SPACES §5: pinned replace / prepend / append, visible
    // show / autohide / hidden) ← the display's own prefs (enabled /
    // position; its visibility — show / auto-hide / hidden — only while
    // the space says nothing).
    function profileFor(screen) {
        const d = Settings.dock;
        const disp = displayPrefs(screen);
        const sp = Spaces.dock;
        let pinned = Array.from(d.pinned);
        if (sp && Array.isArray(sp.pinned)) {
            const own = Array.from(sp.pinned);
            const rest = pinned.filter(p => !own.some(o => sameApp(o, p)));
            pinned = sp.mode === "append" ? rest.concat(own) : sp.mode === "prepend" ? own.concat(rest) : own;
        }
        const visible = sp?.visible ?? "";
        return {
            pinned: pinned,
            folders: Array.from(d.folders),
            trash: d.trash,
            recentCount: d.recentCount,
            iconSize: d.iconSize,
            magnification: d.magnification,
            bounce: d.bounce,
            indicators: d.indicators,
            enabled: disp.enabled,
            autoHide: visible === "show" ? "never" : visible === "autohide" ? "always" : disp.autoHide,
            // `visible: "hidden"` (the space's, else the display's own): no
            // dock, no edge to summon it. A space that says show / autohide
            // brings back a display's hidden dock.
            hidden: visible !== "" ? visible === "hidden" : disp.hidden,
            position: disp.position
        };
    }

    // ── Per display ──────────────────────────────────────────────────────
    function displayKey(screen) {
        return Displays.identity(screen.name);
    }

    // Auto-hide modes: "never", "always", or "whenWindows" (shown while
    // the display's workspace is empty, hidden once a window is open there).
    // Booleans from older settings mean always / never.
    function hideMode(v) {
        if (v === true)
            return "always";
        if (v === false || v === undefined || v === null)
            return "never";
        return ["never", "always", "whenWindows"].includes(v) ? v : "never";
    }

    // { enabled, autoHide (mode), hidden, visibility, own, position } for a
    // screen: its own entry in Settings.dock.displays, else the dock-wide
    // defaults (defaultHideMode). visibility: "show" | "autohide" |
    // "hidden" — the display's choice in the same words as a space's
    // `dock.visible` (SPACES §5). Hidden keeps the dock (unlike enabled:
    // false), so a space can still show it. own: the display has its own
    // visibility; false = it follows the dock-wide setting.
    function displayPrefs(screen) {
        const all = Settings.dock.displays ?? {};
        const p = all[displayKey(screen)] ?? all[screen.name] ?? {};
        const pos = p.position ?? Settings.dock.position;
        const autoHide = hideMode(p.autoHide ?? defaultHideMode(screen));
        const hidden = p.hidden === true;
        return {
            enabled: p.enabled ?? true,
            autoHide: autoHide,
            hidden: hidden,
            visibility: hidden ? "hidden" : autoHide === "never" ? "show" : "autohide",
            own: p.hidden !== undefined || p.autoHide !== undefined,
            position: pos === "left" || pos === "right" ? pos : "bottom"
        };
    }

    // What a display without its own choice does: Settings.dock.autoHide,
    // and while that says never, an ultrawide (≥ 2.2:1) hides when
    // windows are open.
    function defaultHideMode(screen) {
        const d = Settings.dock.autoHide;
        if (d !== false && d !== "never" && d !== undefined && d !== null)
            return hideMode(d);
        return screen.width / Math.max(1, screen.height) >= 2.2 ? "whenWindows" : "never";
    }

    // Settings → Dock: Show / Automatically Hide / Hidden for one display.
    // Auto-hide keeps the display's mode (always / with windows).
    function setDisplayVisibility(screen, v) {
        const cur = displayPrefs(screen);
        const all = Object.assign({}, Settings.dock.displays ?? {});
        const k = displayKey(screen);
        const e = Object.assign({}, all[k] ?? all[screen.name] ?? {});
        delete all[screen.name];
        e.hidden = v === "hidden";
        if (v === "show")
            e.autoHide = "never";
        else if (v === "autohide")
            e.autoHide = cur.autoHide !== "never" ? cur.autoHide : "always";
        all[k] = e;
        Settings.dock.displays = all;
    }

    // Back to the dock-wide visibility ("Default"); position and on/off stay.
    function resetDisplayVisibility(screen) {
        const all = Object.assign({}, Settings.dock.displays ?? {});
        const k = displayKey(screen);
        const e = Object.assign({}, all[k] ?? all[screen.name] ?? {});
        delete all[screen.name];
        delete e.hidden;
        delete e.autoHide;
        if (Object.keys(e).length > 0)
            all[k] = e;
        else
            delete all[k];
        Settings.dock.displays = all;
    }

    // "show" | "autohide" | "hidden", or "default" (resetDisplayVisibility):
    // what the desktop menu and IPC set.
    function chooseDisplayVisibility(screen, v) {
        if (v === "default")
            resetDisplayVisibility(screen);
        else
            setDisplayVisibility(screen, v);
    }

    // A display by connector ("DP-1") or niri identity; "" = the focused one.
    function screenNamed(name) {
        const n = name || Compositor.focusedWorkspace?.output || "";
        return Quickshell.screens.find(s => s.name === n || displayKey(s) === n) ?? null;
    }

    function setDisplayPref(screen, key, value) {
        const all = Object.assign({}, Settings.dock.displays ?? {});
        const k = displayKey(screen);
        const cur = Object.assign({}, all[k] ?? all[screen.name] ?? {});
        delete all[screen.name];
        cur[key] = value;
        all[k] = cur;
        Settings.dock.displays = all;
    }

    // "MPG491CX OLED (center)" — model and where it sits, left to right.
    function displayLabel(screen) {
        const model = Displays.models[screen.name] ?? screen.name;
        const xs = Quickshell.screens.map(s => s.x).sort((a, b) => a - b);
        if (xs.length < 2)
            return model;
        const i = xs.indexOf(screen.x);
        const where = i === 0 ? "left" : i === xs.length - 1 ? "right" : xs.length === 3 ? "center" : `${i + 1} of ${xs.length}`;
        return `${model} (${where})`;
    }

    // ── Recent files ─────────────────────────────────────────────────────
    // desktop id → [{ path, name, dir, mime, icon, generic, source }]
    property var recents: ({})

    function recentFor(appId) {
        return recents[entryId(appId)] ?? recents[appId] ?? [];
    }

    function refreshRecents() {
        if (recentsProc.running)
            return;
        recentsProc.running = true;
    }

    Process {
        id: recentsProc
        command: ["loft", "dock", "recents", "--limit", "10"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    root.recents = JSON.parse(text).byApp ?? {};
                } catch (e) {
                    console.warn(`dock: bad recents: ${e}`);
                }
            }
        }
    }

    FileView {
        path: `${root.dataHome}/recently-used.xbel`
        watchChanges: true
        printErrors: false
        // Only the change matters (the helper parses it); reloading keeps
        // the watch on the file GTK replaces by renaming.
        onFileChanged: {
            reload();
            recentsDebounce.restart();
        }
    }

    Timer {
        id: recentsDebounce
        interval: 1500
        onTriggered: root.refreshRecents()
    }

    // ── Open at Login ────────────────────────────────────────────────────
    property var loginItems: []

    function openAtLogin(appId) {
        return loginItems.includes(entryId(appId));
    }

    function setOpenAtLogin(appId, on) {
        Quickshell.execDetached(["sh", "-c", 'loft dock autostart set "$1" "$2" >/dev/null; true', "loft-dock", entryId(appId), on ? "on" : "off"]);
        // Optimistic; re-read shortly.
        const l = loginItems.filter(i => i !== entryId(appId));
        if (on)
            l.push(entryId(appId));
        loginItems = l;
        loginRefresh.restart();
    }

    Process {
        id: loginList
        command: ["loft", "dock", "autostart", "list"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    root.loginItems = JSON.parse(text).enabled ?? [];
                } catch (e) {}
            }
        }
    }

    Timer {
        id: loginRefresh
        interval: 700
        onTriggered: loginList.running = true
    }

    // Start the Open-at-Login apps once per session (unless systemd's
    // xdg-desktop-autostart.target already does).
    Process {
        id: autostartRun
        command: ["loft", "dock", "autostart", "run", "--once", "session"]
    }

    // ── Assign To (a window rule) ────────────────────────────────────────
    // The user's rules, as LoftConfig stores them: overrides/desktop.json,
    // else niri.json (before the move to desktop.json).
    property var savedRules: null
    property var legacyRules: null
    readonly property var rules: savedRules ?? legacyRules ?? ({})

    function parseRules(text) {
        try {
            return JSON.parse(text)["window-rules"] ?? {};
        } catch (e) {
            return {};
        }
    }

    FileView {
        id: rulesFile
        path: `${root.stateDir}/overrides/desktop.json`
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.savedRules = root.parseRules(text())
        onLoadFailed: root.savedRules = null
    }

    FileView {
        id: legacyRulesFile
        path: `${root.stateDir}/overrides/niri.json`
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.legacyRules = root.parseRules(text())
        onLoadFailed: root.legacyRules = null
    }

    // The workspace name the app is assigned to, or "".
    function assignedTo(appId) {
        return rules[appId]?.["open-on-workspace"] ?? "";
    }

    function wsName(ws) {
        if (ws.name)
            return ws.name;
        const clash = Compositor.workspaces.some(x => x.id !== ws.id && x.idx === ws.idx);
        return clash ? `Desktop ${ws.idx} (${ws.output})` : `Desktop ${ws.idx}`;
    }

    // Assign the app to a workspace (open-on-workspace, which goes
    // by the workspace's name), or null for none. An unnamed workspace is named
    // "Desktop N" (+ " (OUTPUT)" when N is ambiguous) now, and again by
    // ensureNamed() whenever the session starts without it.
    function assign(appId, ws) {
        const batch = { window_rules: {} };
        if (!ws) {
            // Fields merge per app (window_rules): drop only this one.
            batch.window_rules[appId] = { "open-on-workspace": null };
        } else {
            const name = wsName(ws);
            if (!ws.name)
                Compositor.setWorkspaceName(ws.id, name);
            batch.window_rules[appId] = { "open-on-workspace": name };
        }
        LoftConfig.apply(batch, () => {
            // The first change creates the file.
            rulesFile.reload();
            legacyRulesFile.reload();
        });
    }

    // Rules point at "Desktop N" names that may not exist (a new session):
    // name the matching unnamed workspace again.
    function ensureNamed() {
        const wanted = [...new Set(Object.values(rules).map(r => r["open-on-workspace"]).filter(n => n))];
        for (const name of wanted) {
            if (Compositor.workspaces.some(w => w.name === name))
                continue;
            const m = /^Desktop (\d+)(?: \((.+)\))?$/.exec(name);
            if (!m)
                continue;
            const output = m[2] ?? Compositor.focusedWorkspace?.output;
            const ws = Compositor.workspaces.find(w => w.output === output && w.idx === Number(m[1]) && !w.name);
            if (ws)
                Compositor.setWorkspaceName(ws.id, name);
        }
    }

    Timer {
        id: ensureTimer
        interval: 1500
        onTriggered: root.ensureNamed()
    }
    onRulesChanged: ensureTimer.restart()
    Connections {
        target: Compositor
        function onWorkspaceMapChanged() {
            ensureTimer.restart();
        }
    }

    // ── Folders and the Trash ────────────────────────────────────────────
    readonly property bool stacksOn: Features.on("dockStacks")

    Variants {
        id: folderSources
        model: root.stacksOn ? Settings.dock.folders : []

        DockFolder {
            required property var modelData
            spec: modelData.path ?? ""
            sort: modelData.sort ?? "added"
        }
    }

    function folder(spec) {
        return folderSources.instances.find(f => f.spec === spec) ?? null;
    }

    function setFolder(index, patch) {
        const l = Array.from(Settings.dock.folders).map(f => Object.assign({}, f));
        if (index < 0 || index >= l.length)
            return;
        l[index] = Object.assign(l[index], patch);
        Settings.dock.folders = l;
    }

    function removeFolder(index) {
        const l = Array.from(Settings.dock.folders).filter((_, i) => i !== index);
        Settings.dock.folders = l;
    }

    function addFolder(path) {
        const p = (path ?? "").trim();
        if (p === "" || Array.from(Settings.dock.folders).some(f => f.path === p))
            return;
        Settings.dock.folders = Array.from(Settings.dock.folders).concat([{ path: p, sort: "added", display: "stack", view: "auto" }]);
    }

    LazyLoader {
        id: trashLoader
        active: root.stacksOn && Settings.dock.trash
        DockFolder {
            trash: true
        }
    }

    readonly property var trash: trashLoader.item
    readonly property bool trashFull: (trash?.count ?? 0) > 0

    function emptyTrash() {
        // The home trash only (`loft dock trash --empty`), never other volumes'.
        Quickshell.execDetached(["loft", "dock", "trash", "--empty"]);
    }

    function trashFiles(urls) {
        const paths = urls.map(u => decodeURIComponent(String(u).replace(/^file:\/\//, ""))).filter(p => p.startsWith("/"));
        if (paths.length > 0)
            Quickshell.execDetached(["gio", "trash", "--"].concat(paths));
    }

    function openTrash() {
        Quickshell.execDetached(["sh", "-c", 'gio open trash:/// 2>/dev/null || xdg-open "$1"', "loft-dock", trash?.path || `${root.dataHome}/Trash/files`]);
    }

    // Icon candidates for a listed file (AppIcon.sources): its thumbnail,
    // its MIME icon, the generic one for its kind, then a glyph.
    function fileIcons(item, thumbs) {
        const out = [];
        if (thumbs !== false && item.thumb)
            out.push(FileUrl.source(item.thumb));
        for (const n of [item.icon, item.generic, item.dir ? "folder" : "text-x-generic", "unknown"]) {
            const p = n ? Apps.themed(n) : "";
            if (p && !out.includes(p))
                out.push(p);
        }
        out.push("");
        return out;
    }

    // A docked folder's own icon (Display as Folder).
    function folderIcons(spec) {
        const special = { "xdg:DOWNLOAD": "folder-download", "xdg:DOCUMENTS": "folder-documents", "xdg:PICTURES": "folder-pictures", "xdg:MUSIC": "folder-music", "xdg:VIDEOS": "folder-videos", "xdg:DESKTOP": "user-desktop" };
        const out = [];
        for (const n of [special[spec], "folder"]) {
            const p = n ? Apps.themed(n) : "";
            if (p && !out.includes(p))
                out.push(p);
        }
        out.push("");
        return out;
    }

    // ── Opening things ───────────────────────────────────────────────────
    function openFile(path) {
        Quickshell.execDetached(["xdg-open", path]);
    }

    // Open `path` with the app (its desktop entry); else the default app.
    function openWith(appId, path) {
        const e = Apps.entry(appId);
        if (e)
            Quickshell.execDetached(["sh", "-c", 'loft dock open "$1" "$2" >/dev/null 2>&1 || xdg-open "$2"', "loft-dock", e.id, path]);
        else
            openFile(path);
    }

    function showInFiles(pathOrId) {
        Quickshell.execDetached(["loft", "dock", "show", pathOrId]);
    }

    // Which stack popup is open: { screen, index, x, y, edge } or null.
    property var openStack: null

    // One display's dock, the choices of Settings → Dock and the desktop
    // menu's Dock ▸. OUTPUT: connector or niri identity, "" = focused.
    IpcHandler {
        target: "dock"

        // show | autohide | hidden | default (the dock-wide setting).
        function visibility(output: string, value: string): string {
            const s = root.screenNamed(output);
            if (!s)
                return `no display “${output}”`;
            if (!["show", "autohide", "hidden", "default"].includes(value))
                return "show | autohide | hidden | default";
            root.chooseDisplayVisibility(s, value);
            return root.displayPrefs(s).visibility;
        }
        // An auto-hiding display's mode: always | whenWindows.
        function autohide(output: string, mode: string): string {
            const s = root.screenNamed(output);
            if (!s || !["always", "whenWindows"].includes(mode))
                return "dock autohide OUTPUT always|whenWindows";
            root.setDisplayPref(s, "autoHide", mode);
            return mode;
        }
        function position(output: string, side: string): string {
            const s = root.screenNamed(output);
            if (!s || !["left", "bottom", "right"].includes(side))
                return "dock position OUTPUT left|bottom|right";
            root.setDisplayPref(s, "position", side);
            return side;
        }
        function enable(output: string, on: bool): string {
            const s = root.screenNamed(output);
            if (!s)
                return `no display “${output}”`;
            root.setDisplayPref(s, "enabled", on);
            return String(on);
        }
        // Every display: its choice, and what its dock does now (a space's
        // `dock.visible` included).
        function state(): string {
            return JSON.stringify(Quickshell.screens.map(s => {
                const p = root.displayPrefs(s);
                const prof = root.profileFor(s);
                return {
                    output: s.name,
                    key: root.displayKey(s),
                    enabled: p.enabled,
                    visibility: p.visibility,
                    own: p.own,
                    autoHide: p.autoHide,
                    position: p.position,
                    now: prof.hidden ? "hidden" : prof.autoHide
                };
            }));
        }
    }

    Component.onCompleted: {
        refreshRecents();
        loginList.running = true;
        autostartRun.running = true;
    }
}
