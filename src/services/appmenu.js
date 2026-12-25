.pragma library

// The line loft-appmenu gets when the focused window changes (AppMenu.qml);
// tests: tests/appmenu.test.js. The daemon rejects a whole line with a
// negative number in it, and the bar then keeps the previous app's menus.

// `windows`: every window; `w`: the one whose menus to show, or null.
function focusMessage(windows, w) {
    // Gone meanwhile, or of a process KWin does not know: no menus.
    if (!w || !(w.pid > 0) || !windows.some(x => x.id === w.id))
        return { cmd: "focus" };
    const same = windows.filter(x => x.pid === w.pid).sort((a, b) => a.id - b.id);
    const others = windows.filter(x => x.pid > 0 && x.pid !== w.pid).map(x => x.pid);
    return {
        cmd: "focus",
        pid: w.pid,
        index: same.findIndex(x => x.id === w.id),
        count: same.length,
        exclude: [...new Set(others)]
    };
}
