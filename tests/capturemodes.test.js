// Unit tests for src/capture/capturemodes.js (the capture selector's saved mode).
// node tests/capturemodes.test.js src/capture/capturemodes.js
const assert = require("assert");
const fs = require("fs");

const src = fs.readFileSync(process.argv[2], "utf8").replace(/^\.pragma library$/m, "");
const { MODES, saved } = new Function(`${src}\nreturn { MODES, saved };`)();

for (const m of MODES)
    assert.strictEqual(saved(m), m);
// The workspace panorama went with niri; a capture.json that remembers it opens on Screenshot.
assert.strictEqual(saved("panorama"), "shot");
assert.strictEqual(saved(""), "shot");
assert.strictEqual(saved(undefined), "shot");

console.log("capturemodes: ok");
