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
// The level of a grey is itself; a color is as bright as the eye sees it.
near(G.level(0.5, 0.5, 0.5), 0.5, 0.001);
assert(G.level(1, 0, 0) > 0.3 && G.level(1, 0, 0) < 0.7);
assert(G.level(0, 0, 0) === 0 && G.level(1, 1, 1) > 0.999);

// KWin's blur, against what was measured: 85, 23.5, 8.5 and 1 px or so.
const rc = n => `[Compositing]\nx=1\n\n[Effect-blur]\nBlurStrength=${n}\n\n[Windows]\na=b\n`;
near(G.kwinBlur(""), 84.5, 1);
near(G.kwinBlur(rc(15)), 84.5, 1);
near(G.kwinBlur(rc(8)), 23.5, 1);
near(G.kwinBlur(rc(4)), 8.5, 1);
near(G.kwinBlur(rc(1)), 1.5, 1);
assert.strictEqual(G.kwinBlur("[Plugins]\nblurEnabled=false\n"), 0);
assert(G.kwinBlur("[Plugins]\nblurEnabled=true\n[Other]\nblurEnabled=false\n") > 80);
for (let n = 2; n <= 15; n++)
    assert(G.kwinBlur(rc(n)) > G.kwinBlur(rc(n - 1)), `strength ${n}`);

// The range under a rectangle, one cell more each way, clamped to the screen.
const grid = { cols: 4, rows: 2, levels: [0.1, 0.1, 0.1, 0.9, 0.2, 0.2, 0.2, 0.2] };
near(G.range(grid, 0, 0, 0.2, 0.4).hi, 0.23, 0.001);
near(G.range(grid, 0.5, 0, 0.1, 0.4).hi, 0.93, 0.001);
near(G.range(grid, -1, -1, 9, 9).lo, 0.07, 0.001);
near(G.range({ cols: 1, rows: 1, levels: [0.99] }, 0, 0, 1, 1).hi, 1, 0);

// A window beside the glass: half of it at the very edge, nothing far away.
const dim = { lo: 0.2, hi: 0.4 };
near(G.beside(dim, 0, 85).hi, 0.7, 0.001);
near(G.beside(dim, 0, 85).lo, 0.1, 0.001);
near(G.beside(dim, 500, 85).hi, 0.4, 0.001);
assert(G.beside(dim, 40, 85).hi > G.beside(dim, 120, 85).hi);

for (const { dark, tint } of materials) {
    for (let a = 0.6; a <= 1.0001; a += 0.02) {
        const w = G.worst(tint, a, dark);
        // Unknown, or the worst itself: as dense as asked.
        assert.strictEqual(G.adapt(tint, a, dark, null), a);
        near(G.adapt(tint, a, dark, { lo: 0, hi: 1 }), a, 1e-9);
        // Anything else: never denser, never past the worst case, for every
        // level in the range.
        for (let v = 0; v <= 1.0001; v += 0.05) {
            const b = dark ? { lo: 0, hi: v } : { lo: v, hi: 1 }, c = G.adapt(tint, a, dark, b);
            assert(c <= a + 1e-9 && c >= G.CLEAREST, `adapt ${a} over ${v}: ${c}`);
            for (let u = b.lo; u <= b.hi; u += 0.05) {
                const out = tint * c + u * (1 - c);
                assert(dark ? out <= w + 1e-9 : out >= w - 1e-9, `${dark} ${a} over ${v}: ${out} past ${w}`);
            }
        }
    }
}
// A dim wallpaper leaves a lot of room.
assert(G.adapt(0.063, 0.66, true, { lo: 0, hi: 0.5 }) === G.CLEAREST);
console.log("glass: ok");
