// Unit tests for src/services/keepawake.js (which logind locks Keep Awake
// takes): node tests/keepawake.test.js src/services/keepawake.js
const fs = require("fs");
const os = require("os");
const path = require("path");
const assert = require("assert");
const { spawn } = require("child_process");

const src = fs.readFileSync(process.argv[2], "utf8").replace(/^\.pragma library.*$/m, "");
const lib = new Function(`${src}; return { logindLocks, inhibitCommand };`)();
const locks = o => lib.logindLocks(Object.assign({ active: true, laptop: false, blockSleep: false, lidClosed: false }, o));

// Off: nothing, whatever is set.
assert.strictEqual(locks({ active: false, blockSleep: true, lidClosed: true }), "");
assert.strictEqual(locks({ active: false, laptop: true, blockSleep: true, lidClosed: true }), "");

// A desktop follows "block suspend"; its lid setting means nothing.
assert.strictEqual(locks({ blockSleep: true }), "sleep");
assert.strictEqual(locks({}), "");
assert.strictEqual(locks({ lidClosed: true }), "");

// A laptop follows "lid closed" only: with the defaults (blockSleep on,
// lidClosed off) closing the lid still sleeps.
assert.strictEqual(locks({ laptop: true, blockSleep: true }), "");
assert.strictEqual(locks({ laptop: true, lidClosed: true }), "sleep");
assert.strictEqual(locks({ laptop: true, blockSleep: true, lidClosed: true }), "sleep");

const cmd = lib.inhibitCommand("sleep", "timer");
assert.deepStrictEqual(cmd, ["systemd-inhibit", "--what=sleep", "--who=Loft", "--why=Keep Awake (timer)", "--mode=block", "cat"]);

// The lock ends when the shell's end of stdin closes. A stand-in for
// systemd-inhibit (no logind here): runs its command, as the real one does.
const dir = fs.mkdtempSync(path.join(os.tmpdir(), "loft-keepawake-"));
fs.writeFileSync(path.join(dir, "systemd-inhibit"), '#!/bin/sh\nwhile [ "${1#--}" != "$1" ]; do shift; done\n"$@"\necho released\n', { mode: 0o755 });
const p = spawn("sh", ["-c", 'exec "$@"', "sh", ...cmd], { env: { PATH: `${dir}:${process.env.PATH}` }, stdio: ["pipe", "pipe", "inherit"] });
let out = "";
let closed = false;
p.stdout.on("data", d => (out += d));
const stuck = setTimeout(() => p.kill("SIGKILL"), 5000);
setTimeout(() => {
    assert.strictEqual(p.exitCode, null, "held while stdin is open");
    closed = true;
    p.stdin.end();
}, 150);
p.on("exit", () => clearTimeout(stuck));
p.on("close", () => {
    fs.rmSync(dir, { recursive: true });
    assert.ok(closed, "ended before stdin closed");
    assert.strictEqual(out, "released\n");
    console.log("keepawake: ok");
});
