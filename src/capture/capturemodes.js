.pragma library

// The ⌘⇧5 selector's modes. The last one used is saved in capture.json.
const MODES = ["shot", "scroll", "record", "text", "color"];

// A saved mode as the selector can show it: an older Loft may have saved one
// that is gone ("panorama", the whole-workspace shot).
function saved(mode) {
    return MODES.includes(mode) ? mode : "shot";
}
