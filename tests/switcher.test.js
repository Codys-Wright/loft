// Unit tests for src/switcher/switching.js (⌘Tab: when it opens, commits and
// closes), run by `nix flake check` (switcher):
// node tests/switcher.test.js src/switcher/switching.js
const fs = require("fs");
const assert = require("assert");

const src = fs.readFileSync(process.argv[2], "utf8").replace(/^\.pragma library.*$/m, "");
const S = new Function(`${src}; return { closed, step, windows, select, commit, modifiers, untrack, keyReleased, evidence, focusLost };`)();

const press = (st, d = 1, n = 4) => S.step(st, d, n, true);
const done = (st, index) => {
    assert.equal(st.open, false);
    assert.equal(st.commit, true);
    assert.equal(st.index, index);
};
const tests = {
    "hold: stays open until the release, then commits"() {
        let st = S.modifiers(press(S.closed()), true);
        for (let i = 0; i < 100; i++)
            st = S.modifiers(st, true);
        assert.ok(st.open && !st.commit);
        done(S.modifiers(st, false), 1);
    },
    "fast tap, release before the map: loft-kwin's first report is 'let go'"() {
        done(S.modifiers(press(S.closed()), false), 1);
    },
    "a release is committed once"() {
        const st = S.modifiers(press(S.closed()), false);
        const again = S.keyReleased(S.modifiers(st, false));
        assert.equal(again.open, false);
        assert.equal(S.commit(S.closed()).commit, undefined);
    },
    "repeated tab goes on and wraps"() {
        let st = press(S.closed());
        st = press(press(st));
        assert.equal(st.index, 3);
        assert.equal(press(st).index, 0);
    },
    "shift-tab: first the last app, then backwards"() {
        let st = press(S.closed(), -1);
        assert.equal(st.index, 3);
        assert.equal(press(st, -1).index, 2);
        assert.equal(press(press(S.closed()), -1).index, 0);
    },
    "escape closes without a commit, and the later release does nothing"() {
        assert.equal(S.modifiers(S.closed(), false).commit, undefined);
        assert.equal(S.keyReleased(S.closed()).commit, undefined);
    },
    "tracked: a remapper's own Super release doesn't commit (⌘ held as Ctrl)"() {
        const st = S.keyReleased(S.modifiers(press(S.closed()), true));
        assert.ok(st.open);
        done(S.modifiers(st, false), 1);
    },
    "untracked: the surface's key release commits"() {
        done(S.keyReleased(press(S.closed())), 1);
    },
    "lost release, untracked: input without a modifier commits, with one doesn't"() {
        assert.ok(S.evidence(press(S.closed()), true).open);
        done(S.evidence(press(S.closed()), false), 1);
    },
    "lost release: another surface takes the keyboard"() {
        const st = S.focusLost(press(S.closed()));
        assert.ok(!st.open && !st.commit);
    },
    "loft-kwin dies while the key is held: key events count again"() {
        done(S.keyReleased(S.untrack(S.modifiers(press(S.closed()), true))), 1);
    },
    "App Exposé stays open without a modifier; again closes"() {
        const st = S.windows(S.closed(), 3);
        assert.ok(S.evidence(S.focusLost(S.keyReleased(S.modifiers(st, false))), false).open);
        assert.equal(S.windows(st, 3).open, false);
    },
    "opened over IPC: moving the pointer without a modifier keeps it open"() {
        assert.ok(S.evidence(S.step(S.closed(), 1, 4, false), false).open);
    },
    "no apps, one app"() {
        assert.equal(press(S.closed(), 1, 0).open, false);
        assert.equal(press(press(S.closed(), 1, 1), 1, 1).index, 0);
    },
};
for (const [name, t] of Object.entries(tests)) {
    t();
    console.log(`ok - ${name}`);
}
