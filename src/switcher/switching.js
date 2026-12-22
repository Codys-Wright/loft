.pragma library
// ⌘Tab's state machine (Switcher.qml), pure so tests/switcher.test.js can run
// every order of press, release and map. A state is { open, index, count,
// windows, byKey, tracked }; `commit` on a result means: focus `index`.
//
// tracked: loft-kwin reads the keyboard's real state (held.rs) and has seen
// the modifier down, so its report decides, not the key events the surface
// happens to get.

function closed() {
    return { open: false, index: 0, count: 0, windows: false, byKey: false, tracked: false };
}

function step(st, delta, count, byKey) {
    if (!st.open) {
        if (count <= 0)
            return closed();
        // Like macOS: the first press selects the previous app.
        return { open: true, index: count > 1 ? (delta > 0 ? 1 : count - 1) : 0, count: count, windows: false, byKey: byKey, tracked: false };
    }
    return Object.assign({}, st, { index: (st.index + delta + st.count) % st.count });
}

// App Exposé: no modifier to let go of; again closes.
function windows(st, count) {
    if (st.open || count <= 0)
        return closed();
    return { open: true, index: 0, count: count, windows: true, byKey: false, tracked: false };
}

function select(st, index) {
    return st.open ? Object.assign({}, st, { index: index }) : st;
}

function commit(st) {
    return Object.assign(closed(), st.open ? { index: st.index, commit: true } : {});
}

// loft-kwin's report: held, or let go (also before the surface is mapped).
function modifiers(st, held) {
    if (!st.open || st.windows || !st.byKey)
        return st;
    return held ? Object.assign({}, st, { tracked: true }) : commit(st);
}

// loft-kwin is gone: back to what the surface sees.
function untrack(st) {
    return Object.assign({}, st, { tracked: false });
}

// The surface saw a modifier key go up.
function keyReleased(st) {
    return !st.open || st.windows || st.tracked ? st : commit(st);
}

// The surface saw the pointer move or a key: with no modifier down, the
// release was lost.
function evidence(st, modifierDown) {
    return st.byKey && !modifierDown ? keyReleased(st) : st;
}

// Something else took the keyboard: the release can't arrive any more.
function focusLost(st) {
    return st.windows || st.tracked ? st : closed();
}
