// Unit tests for src/services/names.js, and that no sort in src/ compares
// names without it (#109):
//   node tests/names.test.js src/services/names.js src
const fs = require("fs");
const path = require("path");
const assert = require("assert");

const src = fs.readFileSync(process.argv[2], "utf8").replace(/^\.pragma library.*$/m, "");
const names = new Function(`${src}; return { compare, prettify, ofEntry, options };`)();

assert.deepStrictEqual(["b", undefined, "a", null, ""].slice().sort(names.compare).filter(Boolean), ["a", "b"]);
assert.ok(names.compare(undefined, "a") < 0);
assert.strictEqual(names.compare(null, undefined), 0);

assert.strictEqual(names.prettify("org.gnome.Nautilus"), "Nautilus");
assert.strictEqual(names.prettify("foot"), "Foot");
assert.strictEqual(names.prettify("odd."), "Odd.");
assert.strictEqual(names.prettify(undefined), "");

// An app without a name shows as its app ID and sorts there.
const entries = [
    { id: "zed", name: "Zed" },
    { id: "org.example.Nameless" },
    { id: "empty", name: "", startupClass: "Empty-Class" },
    { id: "hidden", name: "Hidden", noDisplay: true },
    { id: "ark", name: "Ark" }
];
assert.deepStrictEqual(names.options(entries), [
    { value: "ark", label: "Ark" },
    { value: "Empty-Class", label: "Empty" },
    { value: "org.example.Nameless", label: "Nameless" },
    { value: "zed", label: "Zed" }
]);

// `x.name.localeCompare(…)` and `x.label.localeCompare(…)` throw on a
// missing name: they go through names.js. (settingsnav's pages and
// SystemStats' sensors always have a label of their own.)
const own = /(settingsnav\.js|SystemStats\.qml)$/;
function walk(dir) {
    return fs.readdirSync(dir, { withFileTypes: true }).flatMap(e => {
        const p = path.join(dir, e.name);
        return e.isDirectory() ? walk(p) : /\.(qml|js)$/.test(e.name) ? [p] : [];
    });
}
const bare = walk(process.argv[3]).filter(f => !own.test(f)).flatMap(f => fs.readFileSync(f, "utf8").split("\n")
    .map((l, i) => [`${f}:${i + 1}`, l])
    .filter(([, l]) => /(\.(name|label)|names\[\w+\]|\blabel\(\w+\))\.localeCompare\(/.test(l))
    .map(([at]) => at));
assert.deepStrictEqual(bare, [], "unguarded name sorts");
console.log("names: ok");
