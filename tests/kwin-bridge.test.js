// Unit tests for crates/loft-kwin/src/bridge.js (the KWin script feeding the
// shell) against a fake `workspace`, run by `nix flake check` (kwin-bridge):
// node tests/kwin-bridge.test.js crates/loft-kwin/src/bridge.js
const fs = require("fs");
const assert = require("assert");

const src = fs.readFileSync(process.argv[2], "utf8");

function signal() {
    const fns = [];
    return {
        connect: f => fns.push(f),
        disconnect: f => fns.splice(fns.indexOf(f), 1),
        emit: (...a) => fns.slice().forEach(f => f(...a))
    };
}

// The script in a fresh fake KWin: two desktops, two Activities, one 1000x800
// screen whose work area starts below a 40 px bar.
function load() {
    const screen = { name: "WL-0", geometry: { x: 0, y: 0, width: 1000, height: 840 } };
    const desktops = [{ id: "d1", name: "Desktop 1" }, { id: "d2", name: "Side Work" }];
    const windows = [];
    const workspace = {
        windowList: () => windows, stackingOrder: windows,
        desktops, currentDesktop: desktops[0],
        screens: [screen], activeScreen: screen, activeWindow: null,
        activities: ["a1", "a2"], currentActivity: "a1",
        isEffectActive: () => false,
        clientArea: () => ({ x: 0, y: 40, width: 1000, height: 800 })
    };
    for (const s of ["windowAdded", "windowRemoved", "windowActivated", "currentDesktopChanged",
        "screensChanged", "currentActivityChanged", "activitiesChanged", "desktopsChanged"])
        workspace[s] = signal();
    const calls = [], printed = [];
    function QTimer() {
        this.timeout = signal();
        this.start = () => {};
    }
    const names = ["rect", "tracked", "windowRecord", "snapshot", "compile", "normName", "activityFor",
        "desktopFor", "dim", "beadAnchor", "apply", "setWindowRules", "expectWindow"];
    const api = new Function("workspace", "callDBus", "QTimer", "KWin", "print",
        `${src}\nreturn { ${names.join(", ")} };`)(
        workspace, (...a) => calls.push(a), QTimer, { MaximizeArea: 0 }, m => printed.push(m));
    const win = (id, extra) => Object.assign({
        internalId: id, normalWindow: true, caption: id, desktopFileName: "", resourceClass: id, pid: 1,
        desktops: [desktops[0]], activities: ["a1"], output: screen, maximizeMode: 0,
        frameGeometry: { x: 10, y: 50, width: 400, height: 300 }
    }, extra);
    const open = w => {
        windows.push(w);
        workspace.windowAdded.emit(w);
        return w;
    };
    return { api, workspace, calls, printed, win, open };
}

const tests = {
    "starts by pushing a snapshot, then polls for commands"() {
        const { calls } = load();
        assert.deepStrictEqual(calls.map(c => c[3]), ["Push", "NextCommands"]);
        const s = JSON.parse(calls[0][4]);
        assert.strictEqual(s.current_desktop, "d1");
        assert.strictEqual(s.active_window, "");
        assert.deepStrictEqual(s.screens[0].geometry, [0, 0, 1000, 840]);
    },
    "snapshot leaves out panels and skip-taskbar windows"() {
        const { api, win, open } = load();
        open(win("app"));
        open(win("panel", { normalWindow: false }));
        open(win("hidden", { skipTaskbar: true }));
        assert.deepStrictEqual(api.snapshot().windows.map(w => w.uuid), ["app"]);
    },
    "a window whose process KWin does not know has pid 0, never -1"() {
        const { api, win, open } = load();
        open(win("known", { pid: 42 }));
        open(win("unknown", { pid: -1 }));
        assert.deepStrictEqual(api.snapshot().windows.map(w => w.pid), [42, 0]);
    },
    "window records: app id fallback, all desktops, maximized"() {
        const { api, win } = load();
        const r = api.windowRecord(win("x", { onAllDesktops: true, maximizeMode: 3 }));
        assert.strictEqual(r.app_id, "x");
        assert.deepStrictEqual(r.desktops, []);
        assert.strictEqual(r.maximized, true);
        assert.strictEqual(api.windowRecord(win("x", { desktopFileName: "org.x" })).app_id, "org.x");
        assert.strictEqual(api.windowRecord(win("x", { maximizeMode: 1 })).maximized, false);
    },
    "desktops resolve by number, id, loose name; unknown is null"() {
        const { api } = load();
        const id = d => (api.desktopFor(d) || {}).id;
        assert.deepStrictEqual([2, "2", "d2", "side-work"].map(id), ["d2", "d2", "d2", "d2"]);
        for (const d of [null, undefined, "", 0, 3, "nope"])
            assert.strictEqual(api.desktopFor(d), null);
    },
    "Activities resolve by id and by loose name"() {
        const { api } = load();
        api.setWindowRules({ activityNames: { a2: "Deep Work" } });
        assert.strictEqual(api.activityFor({ activity: "a2" }), "a2");
        assert.strictEqual(api.activityFor({ activityName: "deep_work" }), "a2");
        assert.strictEqual(api.activityFor({ activityName: "gone" }), "");
        assert.strictEqual(api.activityFor({}), "");
    },
    "sizes: pixels, shares, unset"() {
        const { api } = load();
        assert.strictEqual(api.dim({ px: 300 }, 1000), 300);
        assert.strictEqual(api.dim({ share: 0.5 }, 1000), 500);
        assert.strictEqual(api.dim(null, 1000), null);
    },
    "a bad rule pattern is reported and dropped"() {
        const { api, printed } = load();
        assert.strictEqual(api.compile("(", ""), null);
        assert.strictEqual(printed.length, 1);
    },
    "rules merge, later ones winning; excluded titles are left alone"() {
        const { api, win, open } = load();
        api.setWindowRules({ rules: [
            { appId: "^term$", excludeTitle: "scratch", desktop: 1, size: { w: { share: 0.5 }, h: { px: 400 } } },
            { appId: "term", excludeTitle: "scratch", desktop: 2 }
        ] });
        const w = open(win("term"));
        assert.deepStrictEqual(w.desktops.map(d => d.id), ["d2"]);
        assert.deepStrictEqual(w.frameGeometry, { x: 250, y: 240, width: 500, height: 400 });
        assert.deepStrictEqual(open(win("term", { caption: "scratch" })).desktops.map(d => d.id), ["d1"]);
    },
    "an expected window is placed once, before any rule"() {
        const { api, win, open } = load();
        api.setWindowRules({ rules: [{ appId: "app", desktop: 1 }] });
        api.expectWindow({ pid: 42, desktop: 2 });
        assert.strictEqual(open(win("app", { pid: 42 })).desktops[0].id, "d2");
        assert.strictEqual(open(win("app2", { pid: 42 })).desktops[0].id, "d1");
    },
    "a window sent to another desktop doesn't take the focus"() {
        const { api, workspace, win, open } = load();
        const here = open(win("here"));
        workspace.activeWindow = here;
        workspace.windowActivated.emit(here);
        api.expectWindow({ pid: 42, desktop: 2 });
        const away = win("away", { pid: 42 });
        workspace.activeWindow = away;
        open(away);
        assert.strictEqual(workspace.activeWindow, here);
    },
    "focusWindow unminimizes and goes to the window's Activity and desktop"() {
        const { api, workspace, win, open } = load();
        const w = open(win("w", { minimized: true, activities: ["a2"], desktops: [workspace.desktops[1]] }));
        api.apply({ cmd: "focusWindow", window: "w" });
        assert.strictEqual(w.minimized, false);
        assert.strictEqual(workspace.currentActivity, "a2");
        assert.strictEqual(workspace.currentDesktop.id, "d2");
        assert.strictEqual(workspace.activeWindow, w);
    },
    "relative desktop focus stops at the ends"() {
        const { api, workspace } = load();
        const go = delta => {
            api.apply({ cmd: "focusDesktopRelative", delta });
            return workspace.currentDesktop.id;
        };
        assert.deepStrictEqual([go(-1), go(1), go(1)], ["d1", "d2", "d2"]);
    }
};

for (const [name, run] of Object.entries(tests)) {
    try {
        run();
    } catch (e) {
        console.error(`FAIL ${name}`);
        throw e;
    }
}
console.log(`kwin-bridge: ${Object.keys(tests).length} tests passed`);
