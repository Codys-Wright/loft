import QtQuick
import Quickshell
import Quickshell.Io
import qs.menubar
import qs.palette
import qs.services

// The everyday window and power modules in one place for shell.qml:
// Cleaning Mode, Keep Awake rules, Quit on close, Quit protection (hold
// ⌘Q) and the Arrange palette. Each is gated by its feature (Features.qml).
Scope {
    id: root

    // Lazy singletons that must run from startup (they watch windows / power).
    readonly property var services: [KeepAwake, QuitOnClose, Cleaning]

    LazyLoader {
        // Kept while it runs, so switching the feature off doesn't drop the
        // block mid-clean.
        active: Features.on("cleaningMode") || Cleaning.wanted
        CleaningMode {}
    }

    Variants {
        model: Features.on("quitProtection") ? Quickshell.screens : []
        QuitPill {}
    }

    // ── Spotlight: "Cleaning Mode" as an app ─────────────────────────────
    // A desktop entry Spotlight's app search finds, calling this shell's IPC
    // (its path changes with every package build, so it's rewritten at
    // startup and removed when the feature is off). Not in dev sessions:
    // they share $HOME with the real desktop.
    readonly property string appsDir: `${Quickshell.env("XDG_DATA_HOME") || Quickshell.env("HOME") + "/.local/share"}/applications`
    readonly property string cleaningEntry: `${appsDir}/loft-cleaning-mode.desktop`
    readonly property bool writeEntries: Quickshell.env("LOFT_DEV") !== "1"

    function syncEntries() {
        if (!writeEntries)
            return;
        if (Features.on("cleaningMode")) {
            const exec = `quickshell ipc --any-display --path ${Quickshell.shellDir} call cleaning start`;
            mkApps.text = ["[Desktop Entry]", "Type=Application", "Name=Cleaning Mode", "Comment=Lock the keyboard and mouse while you clean them", "Keywords=clean;wipe;keyboard;screen;lock;", "Icon=edit-clear-all", `Exec=${exec}`, "Categories=Utility;", "X-Loft-Generated=true", ""].join("\n");
            mkApps.running = true;
        } else
            Quickshell.execDetached(["rm", "-f", cleaningEntry]);
    }

    Component.onCompleted: syncEntries()
    Connections {
        target: Settings
        function onFeaturesChanged() {
            root.syncEntries();
        }
    }

    Process {
        id: mkApps
        property string text: ""
        command: ["mkdir", "-p", root.appsDir]
        onExited: entryFile.setText(text)
    }
    FileView {
        id: entryFile
        path: root.writeEntries ? root.cleaningEntry : ""
        printErrors: false
        blockLoading: false
    }

    // ⌘Q under KWin: press, repeats and release from KWin itself
    // (docs/KWIN.md §4.13), so a tap cancels as soon as the key is let go.
    Connections {
        target: Compositor
        function onShortcutKey(id, state) {
            if (id !== "quit")
                return;
            if (state !== "repeated")
                heard.setText(`${Date.now()}\n`);
            if (state === "pressed" && Shortcuts.skip("⌘Q"))
                return;
            QuitGuard.shortcut(state);
        }
    }

    // Tells the bind's command that the shell has this keypress, however late
    // the command itself is: else it would close the next window as well.
    FileView {
        id: heard
        path: `${Quickshell.env("XDG_RUNTIME_DIR")}/loft/quit-heard`
        preload: false
        printErrors: false
    }

    // ── IPC ──────────────────────────────────────────────────────────────
    // The ⌘Q bind (shortcuts/shell-binds.kdl.in), a kglobalaccel shortcut.
    // Always answers, so its fallback, KWin's own "Window Close"
    // (cli/loft/kwinkeys.py), only runs without a shell.
    IpcHandler {
        target: "quit"

        function key(): void {
            // KWin reported this keypress itself (press/release,
            // onShortcutKey below): this is its slower twin, seconds late
            // when the machine is busy.
            if (Compositor.shortcutRecent("quit", 10000))
                return;
            // An app left alone (Settings → Keyboard Shortcuts): ⌘Q does
            // nothing rather than closing the game / VM / remote desktop.
            if (!Shortcuts.skip("⌘Q"))
                QuitGuard.key(false);
        }
        // The bind's form: `sent` = when the key was pressed (epoch ms). The
        // bind gives up after 0.6 s and closes the window itself, so a press
        // the shell only gets to later (it was busy) is dropped: acting on it
        // would close whatever is focused by then.
        function keyAt(sent: string): void {
            const age = Date.now() - Number(sent);
            if (!(age < 550))
                return;
            key();
        }
        function status(): string {
            return QuitGuard.phase || "idle";
        }
    }

    // Custom shortcuts (Settings → Keyboard Shortcuts) that run a Quick
    // Panel action: `action run <id>` (palette/Actions.qml ids). Window and
    // text actions skip apps left alone.
    IpcHandler {
        target: "action"

        function run(id: string): void {
            const e = Actions.entry(id);
            if (!e)
                return;
            if (["Windows", "Clipboard & text", "Snippets"].includes(e.group) && Shortcuts.skip(e.label))
                return;
            Actions.run(id, {});
        }
        function list(): string {
            return Actions.all().map(e => `${e.id}\t${e.label}`).join("\n");
        }
    }

    IpcHandler {
        target: "arrange"

        // The palette: the Arrange menu at the focused window's centre.
        function open(): void {
            if (!Shortcuts.skip("Arrange"))
                root.openPalette();
        }
        // A preset by name on the focused window (Arrange.presets,
        // or center, fullscreen, maximizeEdges).
        function apply(name: string): bool {
            return Arrange.apply(name, null);
        }
    }

    function openPalette() {
        if (!Features.on("arrange"))
            return;
        const w = AppMenu.activeWindow;
        if (!w)
            return;
        const out = Compositor.workspaceMap[w.workspace_id]?.output ?? Compositor.focusedWorkspace?.output ?? "";
        const screen = Quickshell.screens.find(s => s.name === out);
        if (!screen)
            return;
        let x = screen.width / 2;
        let y = screen.height / 2;
        const pos = w.layout?.tile_pos_in_workspace_view;
        const size = w.layout?.tile_size;
        if (pos && size) {
            x = pos[0] + size[0] / 2;
            y = pos[1] + size[1] / 2;
        }
        MenuState.openContext(out, x, y, "center", () => Arrange.items(w));
        MenuState.target = w;
        const items = MenuState.itemsAt(0);
        const f = MenuState.nextSelectable(items, -1, 1);
        if (f >= 0)
            MenuState.path = [MenuState.keyOf(items[f])];
    }
}
