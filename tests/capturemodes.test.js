// Unit tests for src/capture/capturemodes.js (the capture selector's saved mode, capture and export names).
// node tests/capturemodes.test.js src/capture/capturemodes.js
const assert = require("assert");
const fs = require("fs");
const os = require("os");
const path = require("path");
const { spawnSync } = require("child_process");

const src = fs.readFileSync(process.argv[2], "utf8").replace(/^\.pragma library$/m, "");
const { MODES, saved, nextStamp, exportScript } = new Function(`${src}\nreturn { MODES, saved, nextStamp, exportScript };`)();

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

// Two clips of one recording are two files, and a failed export leaves none.
const dir = fs.mkdtempSync(path.join(os.tmpdir(), "export"));
fs.writeFileSync(path.join(dir, "ffmpeg"), `#!/bin/sh
for last; do :; done
echo "$*" > "$last"
case "$*" in *broken*) exit 1;; esac
`, { mode: 0o755 });
const run = (base, ...args) => spawnSync("sh", ["-c", exportScript, "sh", base, "mp4", ...args], { env: { PATH: `${dir}:${process.env.PATH}` }, encoding: "utf8" });
const base = path.join(dir, "a clip-trimmed");
assert.strictEqual(run(base, "-i", "first").stdout, `${base}.mp4`);
assert.strictEqual(run(base, "-i", "second").stdout, `${base}-2.mp4`);
assert.strictEqual(run(base, "-i", "broken").status, 1);
assert.strictEqual(run(path.join(dir, "gone", "x"), "-i", "first").status, 1);
assert.ok(fs.readFileSync(`${base}.mp4`, "utf8").includes("-i first"));
assert.deepStrictEqual(fs.readdirSync(dir).sort(), ["a clip-trimmed-2.mp4", "a clip-trimmed.mp4", "ffmpeg"]);
fs.rmSync(dir, { recursive: true });

console.log("capturemodes: ok");
