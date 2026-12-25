.pragma library

// What this greeter process knows about the theme's design (LoftLock.qml).
// One engine draws every screen, so the screens share it: the first one asks
// whether the last greeter died with a theme's design on screen, before any of
// them writes that a design is loading.
let asked = false;
let died = "";

// The design the last greeter was showing when it ended without saying so, or "".
function lastDeath(read) {
    if (!asked) {
        asked = true;
        died = read() || "";
    }
    return died;
}

// `<state>/lockscreen.json`, written by the shell (src/lock/Lock.qml):
// { "design": { "main": "/…/Main.qml", "name": … } | null }.
function parseDesign(text) {
    try {
        const d = JSON.parse(text)?.design;
        return d && typeof d.main === "string" && d.main.startsWith("/") && d.main.endsWith(".qml") ? d : null;
    } catch (e) {
        return null;
    }
}

// A design's theme.conf (SDDM's format) as a flat key → value map.
function parseConf(text) {
    const out = {};
    for (const line of (text || "").split("\n")) {
        const t = line.trim();
        const eq = t.indexOf("=");
        if (eq > 0 && !t.startsWith("#") && !t.startsWith("["))
            out[t.slice(0, eq).trim()] = t.slice(eq + 1).trim();
    }
    return out;
}
