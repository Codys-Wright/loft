pragma Singleton

import QtQuick
import Quickshell
import "../components/glass.js" as Glass

// What a glass surface has behind it, as far as the shell can tell: the
// darkest and brightest level of the wallpaper there (WallpaperTone's grid,
// blurred as KWin blurs it). null is unknown, the worst: where a window or a
// playing video could be anything, a wallpaper isn't sampled yet, or nothing
// blurs it. GlassSurface is as clear as this allows (glass.js adapt).
// Wayland has no way to read the real backdrop.
Singleton {
    id: root

    // Windows on screen: name → [Qt.rect], in the screen's coordinates.
    readonly property var windows: {
        const shown = {}, out = {};
        for (const ws of Compositor.workspaces)
            if (ws.is_active)
                shown[ws.id] = ws.output;
        for (const w of Compositor.windows) {
            const screen = shown[w.workspace_id];
            if (screen === undefined || w.is_minimized)
                continue;
            const p = w.layout?.tile_pos_in_workspace_view, s = w.layout?.tile_size;
            // No place: anywhere on its screen.
            out[screen] = (out[screen] ?? []).concat([p && s ? Qt.rect(p[0], p[1], s[0], s[1]) : null]);
        }
        return out;
    }

    // Where a layer surface's window sits, from its anchors; null for windows
    // the compositor places.
    function origin(win) {
        if (!win?.screen || win.anchors === undefined || win.margins === undefined || win.exclusionMode === undefined)
            return null;
        const a = win.anchors, m = win.margins, s = win.screen;
        return Qt.point(a.left ? m.left : a.right ? s.width - win.width - m.right : (s.width - win.width) / 2, a.top ? m.top : a.bottom ? s.height - win.height - m.bottom : (s.height - win.height) / 2);
    }

    // A control's fill on the glass, `strength` 0..1 like a veil of the text's
    // color. Mid grey on dark glass: as visible over a dark backdrop, and it
    // hardly brightens glass over a bright one, where text has no contrast to
    // spare (native apps: look.py veil()).
    function veil(strength) {
        return Theme.dark ? Theme.withAlpha("#8a8a8a", Math.min(1, 2 * strength)) : Theme.withAlpha(Theme.menuText, strength);
    }

    // A text field on the glass. Away from the text's color, so a placeholder
    // reads there at the clearest setting too (Spotlight: loft_menu_field).
    readonly property color field: Theme.dark ? Theme.withAlpha("#000000", 0.24) : Theme.withAlpha("#ffffff", 0.6)

    // { lo, hi } levels behind `item`, or null.
    function under(item) {
        if (!item.visible)
            return null;
        const win = item.QsWindow.window;
        const at = win?.visible ? origin(win) : null;
        if (!at || WallpaperTone.blurSigma <= 0 || !Compositor.available || Compositor.overviewOpen)
            return null;
        const name = win.screen.name;
        const grid = WallpaperTone.toneOf(name)?.grid;
        if (!grid || VideoWallpapers.playerList.some(p => p.screen === name))
            return null;
        // Where it is laid out: a panel's place, not where it is while it
        // slides or scales in (transforms, which nothing here follows).
        let px = 0, py = 0;
        for (let i = item; i; i = i.parent) {
            px += i.x;
            py += i.y;
        }
        // Other panels' exclusive zones can push a window that heeds them.
        const slack = win.exclusionMode === ExclusionMode.Ignore ? 0 : 80;
        const x = at.x + px - slack, y = at.y + py - slack, w = item.width + 2 * slack, h = item.height + 2 * slack;
        // The nearest window: behind the glass, or close enough to blur in.
        let gap = Infinity;
        for (const r of windows[name] ?? []) {
            if (!r)
                return null;
            gap = Math.min(gap, Math.max(r.x - x - w, x - r.x - r.width, r.y - y - h, y - r.y - r.height));
        }
        if (gap <= 0)
            return null;
        const range = Glass.range(grid, x / win.screen.width, y / win.screen.height, w / win.screen.width, h / win.screen.height);
        return gap === Infinity ? range : Glass.beside(range, gap, WallpaperTone.blurSigma);
    }
}
