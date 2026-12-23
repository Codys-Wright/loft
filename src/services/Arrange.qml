pragma Singleton

import QtQuick
import Quickshell

// Arrange (Rectangle-style snapping): the app menu's and the dock's
// "Arrange ▸", the held green button's tiles, and a keyboard palette
// (Mod+Ctrl+A, `arrange open`, everyday/Everyday.qml) at the focused window.
//
// Windows snap like on macOS — halves, thirds, two thirds, quarters, fill,
// center — as proportions of the working area; plus full screen, maximize
// and move to display.
Singleton {
    id: root

    // ── Presets ──────────────────────────────────────────────────────────
    // [x, y, w, h] in % of the working area.
    readonly property var presets: ({
            leftHalf: { label: "Left Half", rect: [0, 0, 50, 100] },
            rightHalf: { label: "Right Half", rect: [50, 0, 50, 100] },
            topHalf: { label: "Top Half", rect: [0, 0, 100, 50] },
            bottomHalf: { label: "Bottom Half", rect: [0, 50, 100, 50] },
            leftThird: { label: "Left Third", rect: [0, 0, 100 / 3, 100] },
            centerThird: { label: "Center Third", rect: [100 / 3, 0, 100 / 3, 100] },
            rightThird: { label: "Right Third", rect: [200 / 3, 0, 100 / 3, 100] },
            leftTwoThirds: { label: "Left Two Thirds", rect: [0, 0, 200 / 3, 100] },
            rightTwoThirds: { label: "Right Two Thirds", rect: [100 / 3, 0, 200 / 3, 100] },
            topLeft: { label: "Top Left", rect: [0, 0, 50, 50] },
            topRight: { label: "Top Right", rect: [50, 0, 50, 50] },
            bottomLeft: { label: "Bottom Left", rect: [0, 50, 50, 50] },
            bottomRight: { label: "Bottom Right", rect: [50, 50, 50, 50] },
            fill: { label: "Fill", rect: [0, 0, 100, 100] }
        })

    // Arranging several windows at once (macOS's Fill & Arrange): this
    // window takes the first rect, the most recently focused others on its
    // workspace the rest.
    readonly property var groupLayouts: ({
            leftRight: { label: "Arrange Left & Right", places: ["leftHalf", "rightHalf"] },
            topBottom: { label: "Arrange Top & Bottom", places: ["topHalf", "bottomHalf"] },
            quarters: { label: "Arrange in Quarters", places: ["topLeft", "topRight", "bottomLeft", "bottomRight"] }
        })

    // Apply a preset by name to window `w` (default: the focused one).
    // False for a name it doesn't know (a shortcut saved for a dropped preset).
    function apply(name, w) {
        w = w ?? Compositor.focusedWindow;
        if (!w)
            return false;
        const f = presets[name];
        if (f) {
            const [x, y, width, height] = f.rect;
            Compositor.setWindowWidthPercent(w.id, width);
            Compositor.setWindowHeightPercent(w.id, height);
            Compositor.moveFloatingWindowPercent(w.id, x, y);
            return true;
        }
        switch (name) {
        case "center":
            Compositor.centerWindow(w.id);
            return true;
        case "fullscreen":
            Compositor.toggleFullscreen(w.id);
            return true;
        case "maximizeEdges":
            Compositor.maximizeToEdges(w.id);
            return true;
        }
        return false;
    }

    // The other windows on `w`'s workspace, most recently focused first.
    function others(w) {
        const ts = x => x.focus_timestamp ? x.focus_timestamp.secs * 1e9 + x.focus_timestamp.nanos : 0;
        return Compositor.windows.filter(x => x.id !== w.id && x.workspace_id === w.workspace_id && !x.is_minimized).sort((a, b) => ts(b) - ts(a) || b.id - a.id);
    }

    // Apply a group layout: `w` first, then others(w).
    function arrange(name, w) {
        const g = groupLayouts[name];
        if (!g || !w)
            return false;
        const ws = [w].concat(others(w)).slice(0, g.places.length);
        if (ws.length < g.places.length)
            return false;
        ws.forEach((x, i) => apply(g.places[i], x));
        Compositor.focusWindow(w.id);
        return true;
    }

    // ── Tile rows (macOS 26's green-button menu) ─────────────────────────
    // A row of small screen icons, each showing where the window goes:
    // { key, tiles: [{ key, label, rects: [[x, y, w, h] %, …] (the first is
    // this window's, the rest other windows'), enabled, run }] }.
    function tile(w, name) {
        const f = presets[name];
        return { key: `tile-${name}`, label: f.label, rects: [f.rect], enabled: true, run: () => root.apply(name, w) };
    }

    function tileRows(w) {
        if (!w)
            return [];
        const n = others(w).length + 1;
        const group = name => {
            const g = groupLayouts[name];
            return { key: `tile-${name}`, label: g.label, rects: g.places.map(p => presets[p].rect), enabled: n >= g.places.length, run: () => root.arrange(name, w) };
        };
        return [
            { key: "tiles-h-move", label: "Move & Resize", enabled: false, header: true, tipGroup: "move" },
            { key: "tiles-halves", tipGroup: "move", enabled: true, tiles: ["leftHalf", "rightHalf", "topHalf", "bottomHalf"].map(x => tile(w, x)) },
            { key: "tiles-quarters", tipGroup: "move", enabled: true, tiles: ["topLeft", "topRight", "bottomLeft", "bottomRight"].map(x => tile(w, x)) },
            { key: "tiles-h-fill", label: "Fill & Arrange", enabled: false, header: true, tipGroup: "fill" },
            { key: "tiles-fill", tipGroup: "fill", enabled: true, tiles: [tile(w, "fill"), { key: "tile-center", label: "Center", rects: [[20, 15, 60, 70]], enabled: true, run: () => root.apply("center", w) }, group("leftRight"), group("topBottom"), group("quarters")] }
        ];
    }

    // ── Menu items (MenuState's shape) ───────────────────────────────────
    function item(key, label, w, name) {
        return { key: `arr-${key}`, label: label, enabled: true, run: () => root.apply(name, w) };
    }

    function sep(key) {
        return { key: `arr-s-${key}`, separator: true, label: "", enabled: true };
    }

    function presetItems(w, names) {
        return names.map(n => item(n, presets[n].label, w, n));
    }

    function items(w) {
        if (!w)
            return [];
        const out = [];
        out.push(...presetItems(w, ["leftHalf", "rightHalf", "topHalf", "bottomHalf"]));
        out.push(sep("thirds"));
        out.push(...presetItems(w, ["leftThird", "centerThird", "rightThird", "leftTwoThirds", "rightTwoThirds"]));
        out.push(sep("quarters"));
        out.push({ key: "arr-quarters", label: "Quarters", enabled: true, submenu: true, children: presetItems(w, ["topLeft", "topRight", "bottomLeft", "bottomRight"]) });
        out.push(sep("fill"));
        out.push(item("fill", "Fill", w, "fill"));
        out.push(item("center", "Center", w, "center"));
        out.push(sep("screen"));
        out.push(item("maximizeEdges", "Maximize to Edges", w, "maximizeEdges"));
        out.push(item("fullscreen", "Full Screen", w, "fullscreen"));
        const here = Compositor.workspaces.find(x => x.id === w.workspace_id)?.output ?? "";
        const outputs = [...new Set(Compositor.workspaces.map(x => x.output ?? ""))].filter(o => o !== "");
        if (outputs.length > 1)
            out.push({
                key: "arr-display",
                label: "Move to Display",
                enabled: true,
                submenu: true,
                children: outputs.map(o => ({ key: `arr-out-${o}`, label: o, enabled: o !== here, toggle: "radio", checked: o === here, run: () => Compositor.moveWindowToOutput(w.id, o) }))
            });
        return out;
    }
}
