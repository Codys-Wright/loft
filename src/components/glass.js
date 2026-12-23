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
