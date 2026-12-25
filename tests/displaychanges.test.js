// Unit tests for src/settings/displaychanges.js (what Settings → Displays
// applies and how it puts it back):
// node tests/displaychanges.test.js src/settings/displaychanges.js
const fs = require("fs");
const assert = require("assert");

const src = fs.readFileSync(process.argv[2], "utf8").replace(/^\.pragma library.*$/m, "");
const { plan } = new Function(`${src}; return { plan };`)();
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

// A new primary display: the old one gets it back, whichever is planned first.
for (const pending of [{ "DP-1": { off: true }, "DP-2": { primary: true } }, { "DP-2": { primary: true }, "DP-1": { off: true } }])
    assert.deepStrictEqual(plan(twins, pending).previous, { "DP-1": { off: false, primary: true }, "DP-2": {} });

// One that was off goes off again, with nothing else to restore.
const off = [twins[0], out("DP-2", 2560, { enabled: false, logical: null })];
assert.deepStrictEqual(plan(off, { "DP-2": { off: false, scale: 1 } }).previous, { "DP-2": { off: true } });

// Adaptive sync goes back to the policy it had; HDR asks first.
assert.deepStrictEqual(plan(twins, { "DP-1": { vrr: false } }), { changes: { "DP-1": { vrr: false } }, previous: { "DP-1": { vrr: "automatic" } }, needsConfirm: false });
assert.strictEqual(plan(twins, { "DP-1": { hdr: true } }).needsConfirm, true);

// Unplugged since it was staged.
assert.deepStrictEqual(plan(twins, { "DP-9": { scale: 1 } }), { changes: {}, previous: {}, needsConfirm: false });
console.log("displaychanges: ok");
