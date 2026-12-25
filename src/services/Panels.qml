pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Which popup panels are open, and on which screen. Bar buttons and IPC
// (`qs ipc call controlcenter toggle`, bindable) drive it.
// Kept across hot reloads (PersistentProperties), so editing a panel's QML
// doesn't close it or lose the Settings page you're designing.
Singleton {
    id: root

    property alias controlCenterOpen: persist.controlCenterOpen
    property alias wallpaperPickerOpen: persist.wallpaperPickerOpen
    property alias settingsOpen: persist.settingsOpen
    property alias settingsSection: persist.settingsSection
    // A card to scroll to once the page shows (its objectName); cleared
    // after the scroll. Pages link to each other with openSettings().
    property string settingsAnchor: ""
    function openSettings(section, anchor) {
        settingsAnchor = anchor ?? "";
        settingsSection = section;
        settingsOpen = true;
    }
    property alias doNotDisturb: persist.doNotDisturb
    // Inhibit idle (screen blank / lock) — applied by the bar's IdleInhibitor.
    property alias caffeine: persist.caffeine
    // Output name the panel opens on; empty = the focused one.
    property alias controlCenterScreen: persist.controlCenterScreen
    // The Control Center's expanded module ("" = the grid) and Edit mode.
    property alias ccExpanded: persist.ccExpanded
    property alias ccEditing: persist.ccEditing

    PersistentProperties {
        id: persist
        reloadableId: "panels"

        property bool controlCenterOpen: false
        property bool wallpaperPickerOpen: false
        property bool settingsOpen: false
        property string settingsSection: "appearance"
        property bool doNotDisturb: false
        property bool caffeine: false
        property string controlCenterScreen: ""
        property string ccExpanded: ""
        property bool ccEditing: false

        onControlCenterOpenChanged: root.closeDisabled()
        onWallpaperPickerOpenChanged: root.closeDisabled()
    }

    // A panel whose module is off (Settings → Features) can't stay "open": it
    // would pop up when the module is switched on again.
    readonly property bool controlCenterOn: Features.on("controlcenter")
    readonly property bool wallpaperPickerOn: Features.on("wallpaperPicker")
    onControlCenterOnChanged: closeDisabled()
    onWallpaperPickerOnChanged: closeDisabled()
    function closeDisabled() {
        if (!controlCenterOn)
            controlCenterOpen = false;
        if (!wallpaperPickerOn)
            wallpaperPickerOpen = false;
    }

    function toggleControlCenter(screenName) {
        if (controlCenterOpen && (screenName ?? "") === controlCenterScreen) {
            controlCenterOpen = false;
            return;
        }
        controlCenterScreen = screenName ?? (Compositor.focusedWorkspace?.output ?? "");
        controlCenterOpen = true;
    }

    IpcHandler {
        target: "controlcenter"

        function toggle(): void {
            root.toggleControlCenter(Displays.activeName || (Compositor.focusedWorkspace?.output ?? ""));
        }

        function close(): void {
            root.controlCenterOpen = false;
        }

        // Open with a module expanded (or in Edit mode) — keyboard
        // shortcuts and screenshots.
        function expand(panel: string): void {
            if (!root.controlCenterOpen)
                root.toggleControlCenter(Displays.activeName || (Compositor.focusedWorkspace?.output ?? ""));
            root.ccEditing = false;
            root.ccExpanded = panel;
        }
        function wifi(): void {
            expand("wifi");
        }
        function bluetooth(): void {
            expand("bluetooth");
        }
        function sound(): void {
            expand("sound");
        }
        function display(): void {
            expand("display");
        }
        function focus(): void {
            expand("focus");
        }
        function nowPlaying(): void {
            expand("nowPlaying");
        }
        function back(): void {
            root.ccExpanded = "";
        }
        // Spotlight's Do Not Disturb command.
        function toggleDnd(): void {
            NotificationConfig.toggleDnd();
        }
        function edit(): void {
            if (!root.controlCenterOpen)
                root.toggleControlCenter(Displays.activeName || (Compositor.focusedWorkspace?.output ?? ""));
            root.ccExpanded = "";
            root.ccEditing = !root.ccEditing;
        }
    }
}
