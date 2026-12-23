// Unit tests for src/components/menuitems.js (what a menu row draws,
// MenuRow.qml), run by `nix flake check` (menu-items):
// node tests/menuitems.test.js src/components/menuitems.js
const fs = require("fs");
const assert = require("assert");

const src = fs.readFileSync(process.argv[2], "utf8").replace(/^\.pragma library.*$/m, "");
const lib = new Function(`${src}; return { glyph, columns, common };`)();
const gear = String.fromCodePoint(0xF0493);

// A glyph is drawn as it is; an icon name never as text.
assert.strictEqual(lib.glyph(gear), gear);
assert.strictEqual(lib.glyph("configure"), gear);
assert.strictEqual(lib.glyph("document-save-as-template"), "");
assert.strictEqual(lib.glyph("org.kde.kwrite"), "");
for (const none of ["", null, undefined])
    assert.strictEqual(lib.glyph(none), "");
for (const [name, g] of Object.entries(lib.common)) {
    assert.match(name, /^[a-z-]+$/);
    assert.ok(g.codePointAt(0) >= 0xF0001 && g.codePointAt(0) <= 0xF1AF0, `not nf-md: ${name}`);
    assert.strictEqual([...g].length, 1);
}

// Labels sit at the inset until something needs a column before them.
const label = { label: "Open" };
assert.deepStrictEqual(lib.columns([label], 11), { lead: 0, leadX: 11, labelX: 11 });
assert.deepStrictEqual(lib.columns([], 11), { lead: 0, leadX: 11, labelX: 11 });
assert.deepStrictEqual(lib.columns(null, 11), { lead: 0, leadX: 11, labelX: 11 });

// One toggle, icon, swatch or thumbnail moves every label alike.
assert.strictEqual(lib.columns([label, { toggle: "check" }], 11).labelX, 24);
assert.strictEqual(lib.columns([label, { icon: "configure" }], 11).labelX, 35);
assert.strictEqual(lib.columns([label, { toggle: "check" }, { icon: gear }], 11).labelX, 48);
assert.strictEqual(lib.columns([{ swatch: ["#000"] }, { icon: gear }], 11).lead, 28);
assert.strictEqual(lib.columns([{ thumb: "a.png" }, { swatch: ["#000"] }], 11).lead, 44);
// An icon that isn't drawn takes no room.
assert.strictEqual(lib.columns([{ icon: "document-print-preview" }], 11).labelX, 11);

console.log("menuitems: ok");
