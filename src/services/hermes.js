.pragma library

// Desktop voice v1. Never infer mic state from a key or a pending command.
const modes = ["off", "ptt", "conversation", "wake"];
const states = ["idle", "listening", "transcribing", "thinking", "working", "speaking", "error"];

function subscribe() {
    return '{"v":1,"cmd":"subscribe"}\n';
}

function parse(line, previous) {
    if (typeof line !== "string" || line.length > 8192)
        return null;
    let s;
    try {
        s = JSON.parse(line);
    } catch (_) {
        return null;
    }
    if (!s || s.v !== 1 || !Number.isSafeInteger(s.seq) || s.seq < 0 || (previous && s.seq <= previous.seq))
        return null;
    if (typeof s.owner !== "string" || !s.owner || !states.includes(s.state) || !modes.includes(s.mode))
        return null;
    if (![s.mic, s.muted, s.voice, s.thread].every(x => typeof x === "boolean"))
        return null;
    if (![s.transcript, s.reply, s.tool, s.error].every(x => typeof x === "string"))
        return null;
    if ((s.active !== undefined && typeof s.active !== "boolean") ||
        [s.engine, s.agent].some(x => x !== undefined && typeof x !== "string"))
        return null;
    return s;
}

function detail(s) {
    switch (s.state) {
    case "error": return s.error;
    case "working": return s.tool;
    case "idle":
    case "speaking": return s.reply.trim();
    default: return s.transcript || s.reply;
    }
}

function command(s, cmd, value) {
    if (!s)
        return "";
    switch (cmd) {
    case "mode":
        if (!modes.includes(value)) return "";
        break;
    case "mute":
    case "voice":
    case "ptt":
        if (typeof value !== "boolean") return "";
        break;
    case "open":
        if (!s.thread) return "";
        value = undefined;
        break;
    case "cancel":
        value = undefined;
        break;
    default: return "";
    }
    return JSON.stringify({ v: 1, owner: s.owner, cmd: cmd, value: value }) + "\n";
}

// The gesture belongs to the same composer until release. Double-tap
// switches on the second press so a held second press works too.
function key(g, s, down, now) {
    if (!s || (g.owner && g.owner !== s.owner)) {
        g.down = g.held = false;
        g.tap = undefined;
        g.owner = undefined;
        return "";
    }
    if (!down) {
        if (!g.down) return "";
        g.down = false;
        if (g.held) {
            g.held = false;
            return command(s, "ptt", false);
        }
        if (g.armed && now - g.start < 220) g.tap = now;
        g.armed = false;
        return "";
    }
    if (g.down || s.muted || !["ptt", "conversation"].includes(s.mode)) return "";
    g.owner = s.owner;
    g.down = true;
    g.start = now;
    const twice = g.tap !== undefined && now >= g.tap && now - g.tap <= 340;
    g.tap = undefined;
    g.armed = s.mode === "ptt" && !twice;
    if (s.mode === "conversation") return command(s, "mode", "ptt");
    if (twice) return command(s, "mode", "conversation");
    return "";
}

function hold(g, s) {
    if (!g.down || !g.armed || !s || g.owner !== s.owner || s.muted || s.mode !== "ptt") return "";
    g.armed = false;
    g.held = true;
    return command(s, "ptt", true);
}
