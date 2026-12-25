// Unit tests for src/capture/capturemodes.js (the capture selector's saved mode, capture names).
// node tests/capturemodes.test.js src/capture/capturemodes.js
const assert = require("assert");
const fs = require("fs");

const src = fs.readFileSync(process.argv[2], "utf8").replace(/^\.pragma library$/m, "");
const { MODES, saved, nextStamp } = new Function(`${src}\nreturn { MODES, saved, nextStamp };`)();

for (const m of MODES)
    assert.strictEqual(saved(m), m);
// The workspace panorama went with niri; a capture.json that remembers it opens on Screenshot.
assert.strictEqual(saved("panorama"), "shot");
assert.strictEqual(saved(""), "shot");
assert.strictEqual(saved(undefined), "shot");

// Captures in the same second each keep their file.
const at = "2026-12-24_21-05-09";
const names = [];
for (let i = 0, last = ""; i < 11; i++)
    names.push(last = nextStamp(at, last));
assert.deepStrictEqual([names[0], names[1], names[10]], [at, `${at}-2`, `${at}-11`]);
assert.strictEqual(new Set(names).size, 11);
assert.strictEqual(nextStamp("2026-12-24_21-05-10", `${at}-2`), "2026-12-24_21-05-10");

console.log("capturemodes: ok");
