.pragma library
// How much of the glass the text can spare: the neutral material's fill
// (Theme.menuFill) already keeps secondary text at 4.5:1 over any wallpaper;
// these spend what is left, or say how dense a surface has to be when it
// carries more. Levels are greys, 0..1 in sRGB. Tests: tests/glass.test.js.

// 4.5:1 and a little: the screen rounds every level.
var READABLE = 4.6;

function linear(v) {
    return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
}
function encoded(l) {
    return l <= 0.0030353 ? l * 12.92 : 1.055 * Math.pow(l, 1 / 2.4) - 0.055;
}

// The brightest background a light text reads on; the darkest for a dark one.
function limit(text, dark) {
    const l = linear(text) + 0.05;
    return dark ? Math.max(0, encoded(Math.max(0, l / READABLE - 0.05))) : Math.min(1, encoded(Math.min(1, l * READABLE - 0.05)));
}

// The glass over the worst wallpaper: white behind dark glass, black behind
// light glass.
function worst(tint, alpha, dark) {
    return tint * alpha + (dark ? 1 - alpha : 0);
}

// White to lay on dark glass so it reads as graphite, not black: 90% of what
// the text leaves. None on light glass. `veil` is what the cards on the
// surface add on top (0: no cards).
function lift(tint, alpha, text, dark, veil) {
    if (!dark)
        return 0;
    const w = worst(tint, alpha, dark);
    return Math.max(0, Math.min(0.08, 0.9 * (limitUnder(text, dark, veil) - w) / (1 - w)));
}

// The limit for the glass itself when its text sits on a card (a veil of
// `veil`, white on dark glass and black on light).
function limitUnder(text, dark, veil) {
    const l = limit(text, dark);
    return dark ? (l - veil) / (1 - veil) : l / (1 - veil);
}

// The least dense fill whose text still reads on a card.
function floorUnderCards(tint, text, dark, veil) {
    const under = limitUnder(text, dark, veil);
    return Math.max(0, Math.min(1, dark ? (1 - under) / (1 - tint) : under / tint));
}

// ── What is behind ──────────────────────────────────────────────────────
// A pixel's level: the grey as bright as it, once KWin's blur has saturated
// it (150%, its default). A color is brighter than its weighted average.
function level(r, g, b) {
    const y = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    const lin = v => linear(Math.max(0, Math.min(1, y + 1.5 * (v - y))));
    return encoded(0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b));
}

// How far KWin's blur reaches, from its kwinrc: the sigma of about the same
// gaussian, in device pixels (measured on 6.8 at strengths 1, 4, 8 and 15);
// 0 with the effect off. The strengths are its own table (blur.cpp
// initBlurStrengthValues): downsampling passes and the offset of each.
function kwinBlur(kwinrc) {
    const key = (group, name) => {
        const at = kwinrc.indexOf(`[${group}]\n`);
        if (at < 0)
            return "";
        const body = kwinrc.slice(at + group.length + 3).split(/^\[/m)[0];
        return (body.match(new RegExp(`^${name}=(.*)$`, "m")) ?? ["", ""])[1].trim();
    };
    if (key("Plugins", "blurEnabled") === "false")
        return 0;
    const n = Math.max(1, Math.min(15, parseInt(key("Effect-blur", "BlurStrength")) || 15));
    const [pass, first, step, from] = n <= 2 ? [1, 1, 0.5, 0] : n <= 4 ? [2, 2, 0.5, 2] : n <= 9 ? [3, 2, 0.6, 4] : [4, 3, 5 / 6, 9];
    return 0.66 * Math.pow(2, pass) * (first + step * (n - from));
}

// The darkest and brightest level of `grid` ({ cols, rows, levels }) under a
// rectangle in fractions of the screen. Blur mixes in what is around it, and
// only averages: one more cell each way, and a little to spare.
function range(grid, x, y, w, h) {
    const at = (v, n) => Math.max(0, Math.min(n - 1, Math.floor(v * n)));
    const x0 = Math.max(0, at(x, grid.cols) - 1), x1 = Math.min(grid.cols - 1, at(x + w, grid.cols) + 1);
    const y0 = Math.max(0, at(y, grid.rows) - 1), y1 = Math.min(grid.rows - 1, at(y + h, grid.rows) + 1);
    let lo = 1, hi = 0;
    for (let r = y0; r <= y1; r++)
        for (let c = x0; c <= x1; c++) {
            const v = grid.levels[r * grid.cols + c];
            lo = Math.min(lo, v);
            hi = Math.max(hi, v);
        }
    return { lo: Math.max(0, lo - 0.03), hi: Math.min(1, hi + 0.03) };
}

// `behind` with something unknown `gap` px beside the glass: blur of `sigma`
// px pulls this much of it in at the nearest edge, black or white.
function beside(behind, gap, sigma) {
    const f = 1 / (1 + Math.exp(1.7 * gap / sigma));
    return { lo: behind.lo * (1 - f), hi: behind.hi + (1 - behind.hi) * f };
}

// The clearest glass is, whatever is behind: it keeps some body.
var CLEAREST = 0.42;

// How dense a fill of `alpha` has to be over a known backdrop to come out no
// brighter (dark glass) or darker (light glass) than it would over the worst
// one. So text reads as well, and the rest of the wallpaper shows through.
// `behind` null: unknown, the worst.
function adapt(tint, alpha, dark, behind) {
    if (!behind || alpha <= CLEAREST)
        return alpha;
    const w = worst(tint, alpha, dark), v = dark ? behind.hi : behind.lo;
    const inside = dark ? v <= w : v >= w;
    return inside ? CLEAREST : Math.max(CLEAREST, Math.min(alpha, (v - w) / (v - tint)));
}
