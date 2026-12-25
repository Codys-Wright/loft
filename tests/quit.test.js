// Unit tests for src/services/quit.js (which windows quitting an app closes):
// node tests/quit.test.js src/services/quit.js
const fs = require("fs");
const assert = require("assert");

const src = fs.readFileSync(process.argv[2], "utf8").replace(/^\.pragma library.*$/m, "");
const lib = new Function(`${src}; return { windowsOf, isShared, forceQuit };`)();
const entries = { chromium: "chromium", "Chromium-browser": "chromium", "crx-mail": "crx-mail", gimp: "gimp" };
const appOf = id => entries[id] ?? "";
const win = (id, app_id, pid) => ({ id, app_id, pid });
const ids = (ws, w) => lib.windowsOf(ws, w, appOf).map(x => x.id);

// A web app in the browser's process: each quits alone.
const web = [win(1, "chromium", 10), win(2, "crx-mail", 10), win(3, "chromium", 10), win(4, "Chromium-browser", 10), win(5, "chromium", 11)];
assert.deepStrictEqual(ids(web, web[1]), [2]);
assert.deepStrictEqual(ids(web, web[0]), [1, 3, 4]);
assert.strictEqual(lib.isShared(web, web[0], appOf), true);
assert.strictEqual(lib.isShared(web, web[1], appOf), true);
assert.strictEqual(lib.isShared(web, web[4], appOf), false);

// An app's own tool window under another name goes with it.
const gimp = [win(1, "gimp", 20), win(2, "gimp-toolbox", 20)];
assert.deepStrictEqual(ids(gimp, gimp[0]), [1, 2]);
assert.strictEqual(lib.isShared(gimp, gimp[0], appOf), false);

// No pid known: only the window itself, never every window without one.
const bare = [win(1, "x", 0), win(2, "y", 0)];
assert.deepStrictEqual(ids(bare, bare[0]), [1]);
assert.strictEqual(lib.isShared(bare, bare[0], appOf), false);

// Force Quit kills only processes that are the app's alone, and never
// `kill -1` (KWin reports -1 for a window whose process it does not know).
const force = (ws, mine) => {
    const r = lib.forceQuit(ws, mine, appOf);
    return [r.pids, r.close.map(x => x.id)];
};
assert.deepStrictEqual(force(gimp, gimp), [[20], []]);
assert.deepStrictEqual(force(web, [web[0], web[4]]), [[11], [1]]);
const unknown = [win(1, "gimp", -1), win(2, "gimp", 0), win(3, "gimp", 1), win(4, "other", -1)];
assert.deepStrictEqual(force(unknown, unknown.slice(0, 3)), [[], [1, 2, 3]]);
assert.deepStrictEqual(ids(unknown, unknown[0]), [1]);
