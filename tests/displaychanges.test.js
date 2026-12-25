// Unit tests for src/settings/displaychanges.js (what Settings → Displays
// applies and how it puts it back):
// node tests/displaychanges.test.js src/settings/displaychanges.js
const fs = require("fs");
const assert = require("assert");

const src = fs.readFileSync(process.argv[2], "utf8").replace(/^\.pragma library.*$/m, "");
const { plan, closeGaps, makeRoom } = new Function(`${src}; return { plan, closeGaps, makeRoom };`)();
const out = (name, x, more) => Object.assign({
    name, identity: "Dell Inc. U2720Q Unknown", enabled: true, mode: "3840x2160@60.000", scale: 1.5, transform: "normal",
    logical: { x, y: 0, width: 2560, height: 1440 }, vrr_policy: "automatic", vrr_enabled: true, hdr_enabled: false, primary: x === 0
}, more);

// Two monitors of one model, no serial number: each keeps its own change.
const twins = [out("DP-1", 0), out("DP-2", 2560)];
assert.deepStrictEqual(plan(twins, { "DP-2": { scale: 2 } }), {
    changes: { "DP-2": { scale: 2 } },
    previous: { "DP-2": { scale: 1.5 } },
    needsConfirm: true
});
assert.deepStrictEqual(plan(twins, { "DP-1": { position: { x: 2560, y: 0 } }, "DP-2": { position: { x: 0, y: 0 } } }), {
    changes: { "DP-1": { position: { x: 2560, y: 0 } }, "DP-2": { position: { x: 0, y: 0 } } },
    previous: { "DP-1": { position: { x: 0, y: 0 } }, "DP-2": { position: { x: 2560, y: 0 } } },
    needsConfirm: false
});

// Left of the main display: KWin refuses a negative position, so both move.
assert.deepStrictEqual(plan(twins, { "DP-2": { position: { x: -2560, y: 0 } } }), {
    changes: { "DP-2": { position: { x: 0, y: 0 } }, "DP-1": { position: { x: 2560, y: 0 } } },
    previous: { "DP-2": { position: { x: 2560, y: 0 } }, "DP-1": { position: { x: 0, y: 0 } } },
    needsConfirm: false
});
// Above, and lower than its neighbour: the same shift for each.
assert.deepStrictEqual(plan(twins, { "DP-2": { position: { x: 100, y: -1440 } } }).changes, {
    "DP-2": { position: { x: 100, y: 0 } }, "DP-1": { position: { x: 0, y: 1440 } }
});
// Moved away from the corner (DP-1 under DP-2): back to it.
assert.deepStrictEqual(plan(twins, { "DP-1": { position: { x: 2560, y: 1440 } } }).changes, {
    "DP-1": { position: { x: 0, y: 1440 } }, "DP-2": { position: { x: 0, y: 0 } }
});
// To the right, nothing else moves; one that is off or goes off doesn't count.
assert.deepStrictEqual(plan(twins, { "DP-2": { position: { x: 3000, y: 0 } } }).changes, { "DP-2": { position: { x: 3000, y: 0 } } });
assert.deepStrictEqual(plan([twins[0], out("DP-2", -900, { enabled: false, logical: null })], { "DP-1": { position: { x: -5, y: 0 } } }).changes, { "DP-1": { position: { x: 0, y: 0 } } });

// A new primary display: the old one gets it back, whichever is planned first.
for (const pending of [{ "DP-1": { off: true }, "DP-2": { primary: true } }, { "DP-2": { primary: true }, "DP-1": { off: true } }])
    assert.deepStrictEqual(plan(twins, pending).previous, { "DP-1": { off: false, primary: true }, "DP-2": {} });

// The primary display turned off, and nothing said about another.
assert.deepStrictEqual(plan(twins, { "DP-1": { off: true } }).previous, { "DP-1": { off: false, primary: true } });
assert.deepStrictEqual(plan(twins, { "DP-2": { off: true } }).previous, { "DP-2": { off: false } });

// One that was off goes off again, with nothing else to restore.
const off = [twins[0], out("DP-2", 2560, { enabled: false, logical: null })];
assert.deepStrictEqual(plan(off, { "DP-2": { off: false, scale: 1 } }).previous, { "DP-2": { off: true } });

// Adaptive sync goes back to the policy it had; HDR asks first.
assert.deepStrictEqual(plan(twins, { "DP-1": { vrr: false } }), { changes: { "DP-1": { vrr: false } }, previous: { "DP-1": { vrr: "automatic" } }, needsConfirm: false });
assert.strictEqual(plan(twins, { "DP-1": { hdr: true } }).needsConfirm, true);

// Dropped apart from the others: pulled up to the nearest, along the shortest way.
const box = (name, x, y, w = 100, h = 100) => ({ name, x, y, w, h });
const a = box("A", 0, 0);
assert.deepStrictEqual(closeGaps([a, box("B", -130, 20)], "B"), [{ name: "B", x: -100, y: 20 }]);
assert.deepStrictEqual(closeGaps([box("B", 10, 140), a], "B"), [{ name: "B", x: 10, y: 100 }]);
// Corner to corner isn't an edge.
assert.deepStrictEqual(closeGaps([a, box("B", 100, 100)], "B"), [{ name: "B", x: 100, y: 0 }]);
// Sharing one, however little of it, it stays; so does a single display.
assert.deepStrictEqual(closeGaps([a, box("B", 100, 99)], "B"), []);
assert.deepStrictEqual(closeGaps([a], "A"), []);
// The middle one taken out to the right: the others close up, and it follows.
assert.deepStrictEqual(closeGaps([a, box("B", 300, 0), box("C", 200, 0)], "B"), [{ name: "C", x: 100, y: 0 }, { name: "B", x: 200, y: 0 }]);

// Over each other (mirrored): left alone.
assert.deepStrictEqual(closeGaps([a, box("B", 0, 0), box("C", 100, 0)], "C"), []);

// A display that shrinks (rotated, scaled) or grows takes its neighbours along.
const row = [a, box("B", 100, 0), box("C", 200, 0), box("D", 0, 100)];
assert.deepStrictEqual(makeRoom(row, "A", 60, 100), [{ name: "B", x: 60, y: 0 }, { name: "C", x: 160, y: 0 }]);
assert.deepStrictEqual(makeRoom(row, "A", 150, 120), [{ name: "B", x: 150, y: 0 }, { name: "C", x: 250, y: 0 }, { name: "D", x: 0, y: 120 }]);
// Nothing beyond its edges, nothing moves.
assert.deepStrictEqual(makeRoom(row, "C", 50, 50), []);

// Unplugged since it was staged.
assert.deepStrictEqual(plan(twins, { "DP-9": { scale: 1 } }), { changes: {}, previous: {}, needsConfirm: false });
console.log("displaychanges: ok");
