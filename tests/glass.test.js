// The neutral glass's contrast arithmetic (src/components/glass.js).
//   node tests/glass.test.js src/components/glass.js
"use strict";
const fs = require("fs"), vm = require("vm"), assert = require("assert");
const file = process.argv[2];
const G = {};
vm.runInNewContext(fs.readFileSync(file, "utf8").replace(".pragma library", ""), G);

const lum = v => G.linear(v) + 0.05;
const contrast = (a, b) => Math.max(lum(a), lum(b)) / Math.min(lum(a), lum(b));
const materials = [
    { dark: true, tint: 0x18 / 255, text: 0xdc / 255 },
    { dark: false, tint: 1, text: 0x3c / 255 }
];
const near = (a, b, e) => assert(Math.abs(a - b) <= e, `${a} is not ${b}`);

for (const { dark, tint, text } of materials) {
    // The limit is where the target is met exactly, just over 4.5:1.
    assert(G.READABLE >= 4.5);
    near(contrast(text, G.limit(text, dark)), G.READABLE, 0.01);

    // Lift never takes the text below 4.5:1, and shrinks to nothing as the
    // glass gets as clear as it may.
    for (let a = 0; a <= 1.0001; a += 0.01) {
        const w = G.worst(tint, a, dark), v = G.lift(tint, a, text, dark, 0);
        assert(v >= 0 && v <= 0.08);
        if (v > 0)
            assert(contrast(text, w + (1 - w) * v) >= 4.5, `lift at ${a}`);
    }
    if (dark) {
        assert.strictEqual(G.lift(tint, 0.5, text, dark, 0), 0);
        assert(G.lift(tint, 0.8, text, dark, 0) > 0.02);
    }

    // Text on a card over the worst wallpaper, at the floor for cards.
    for (const veil of [0.04, 0.08, 0.12]) {
        const a = G.floorUnderCards(tint, text, dark, veil), w = G.worst(tint, a, dark);
        near(contrast(text, dark ? w + (1 - w) * veil : w * (1 - veil)), G.READABLE, 0.01);
        assert(a > 0.6 && a < 0.85, `floor ${a}`);
        // Lift leaves the cards their share, at the floor and above it.
        for (let d = a; d <= 1; d += 0.01) {
            const g = G.worst(tint, d, dark), v = G.lift(tint, d, text, dark, veil), lit = g + (1 - g) * v;
            assert(contrast(text, dark ? lit + (1 - lit) * veil : lit * (1 - veil)) >= 4.5, `card on lifted glass at ${d}`);
        }
    }
}
console.log("glass: ok");
