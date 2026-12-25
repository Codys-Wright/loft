.pragma library

// Which windows quitting an app closes (MenuState, DockMenu); tests:
// tests/quit.test.js. One process can hold several apps: a browser with its
// web apps, a terminal server. `appOf(app_id)` is the app's desktop entry id,
// "" when it has none.

// The processes to kill for an app's windows, and the windows to close
// instead: those in a process that holds another app too, or in an unknown
// one (KWin's pid -1, which to `kill` means every process there is).
function forceQuit(windows, mine, appOf) {
    const close = mine.filter(w => !(w.pid > 1) || isShared(windows, w, appOf));
    const pids = mine.filter(w => !close.includes(w)).map(w => w.pid);
    return { pids: [...new Set(pids)], close: close };
}

// Windows of w's process that are w's app: the same app id or entry, or an
// app id without an entry (a tool window or dialog under a name of its own).
function windowsOf(windows, w, appOf) {
    if (!(w.pid > 0))
        return [w];
    const app = appOf(w.app_id);
    return windows.filter(x => x.pid === w.pid && (x.app_id === w.app_id || app === "" || appOf(x.app_id) === "" || appOf(x.app_id) === app));
}

// w's process holds windows of several apps: ending it would end them all.
function isShared(windows, w, appOf) {
    return w.pid > 0 && new Set(windows.filter(x => x.pid === w.pid).map(x => appOf(x.app_id)).filter(a => a !== "")).size > 1;
}
