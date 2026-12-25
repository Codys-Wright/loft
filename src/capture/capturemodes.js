.pragma library

// The ⌘⇧5 selector's modes. The last one used is saved in capture.json.
const MODES = ["shot", "scroll", "record", "text", "color"];

// A saved mode as the selector can show it: an older Loft may have saved one
// that is gone ("panorama", the whole-workspace shot).
function saved(mode) {
    return MODES.includes(mode) ? mode : "shot";
}

// The name for a capture made at `stamp` (to the second), given the last one
// handed out: two in one second get different names, or the second would
// replace the first.
function nextStamp(stamp, last) {
    const m = /^(.*?)(?:-(\d+))?$/.exec(last.startsWith(stamp) ? last.slice(stamp.length) : "?");
    return m[1] !== "" ? stamp : `${stamp}-${+(m[2] ?? 1) + 1}`;
}
