// lock/plasma/contents/lockscreen/guard.js: which design the locker uses.
//   node tests/lock-guard.test.js lock/plasma/contents/lockscreen/guard.js
const assert = require("node:assert");
const fs = require("node:fs");
const vm = require("node:vm");

const code = fs.readFileSync(process.argv[2], "utf8").replace(/^\.pragma library$/m, "");
const load = () => {
    const ctx = vm.createContext({});
    vm.runInContext(code, ctx);
    return ctx;
};

const g = load();
const main = "/home/me/Packs/a b/lock/Main.qml";
assert.equal(g.parseDesign(JSON.stringify({ design: { main, name: "x" } })).main, main);
for (const bad of ["", "nonsense", "null", "[]", "{}", '{"design":null}', '{"design":{"main":3}}', '{"design":{"main":"Main.qml"}}', '{"design":{"main":"http://x/Main.qml"}}', '{"design":{"main":"/etc/passwd"}}'])
    assert.equal(g.parseDesign(bad), null, bad);

assert.deepEqual({ ...g.parseConf("[General]\n# c\ntype = image\nurl=a=b\n\nnothing\n=x\n") }, { type: "image", url: "a=b" });
assert.deepEqual({ ...g.parseConf(undefined) }, {});

// The last greeter died showing a design: every screen hears it, though the
// first one has written its own note by the time the second asks.
let note = main;
assert.equal(g.lastDeath(() => note), main);
note = "";
assert.equal(g.lastDeath(() => note), main);

// It ended well: what this greeter's own first screen writes isn't a death.
const h = load();
note = "";
assert.equal(h.lastDeath(() => note), "");
note = main;
assert.equal(h.lastDeath(() => note), "");

console.log("lock-guard: ok");
