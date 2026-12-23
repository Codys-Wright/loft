.pragma library

// v1 ptt = Ready. Wake is a detector, not an alternative to the keyboard.
const modes = ["off", "ptt", "conversation", "wake"];
const states = ["idle", "listening", "transcribing", "thinking", "working", "speaking", "error"];

function subscribe() {
    return '{"v":1,"cmd":"subscribe","fullReply":true}\n';
}

function parse(line, previous) {
    if (typeof line !== "string" || line.length > 1048576) return null;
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
    if ([s.active, s.busy, s.controls, s.wakeArmed, s.working, s.result].some(x => x !== undefined && typeof x !== "boolean") ||
        [s.engine, s.agent, s.task, s.notice].some(x => x !== undefined && typeof x !== "string"))
        return null;
    return s;
}

function detail(s) {
    switch (s.state) {
    case "error": return s.error;
    case "working": return s.tool || "Working…";
    case "idle":
    case "speaking": return s.reply.trim();
    default: return s.transcript || s.reply;
    }
}

function command(s, cmd, value) {
    if (!s) return "";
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
    case "stopTask":
        if (!s.controls || !s.working || !s.task) return "";
        return JSON.stringify({ v: 1, owner: s.owner, cmd, task: s.task }) + "\n";
    case "dismiss":
        if (!s.controls) return "";
        value = undefined;
        break;
    case "hangup":
        if (!s.controls) return command(s, "mode", "ptt");
        value = undefined;
        break;
    case "cancel":
        value = undefined;
        break;
    default: return "";
    }
    return JSON.stringify({ v: 1, owner: s.owner, cmd: cmd, value: value }) + "\n";
}

function reason(s) {
    if (!s) return "Desktop offline";
    if (s.mode === "conversation") return ""; // a tap can always hang up
    if (s.mode === "off") return "Voice is off";
    if (s.muted) return "Microphone muted";
    if (s.busy) return "Composer busy";
    if (s.mode === "wake") return "Older Desktop: select Ready";
    return "";
}

// The gesture belongs to the same composer until release. Never suppress
// the up edge because the composer became busy while the key was down.
function key(g, s, down, now) {
    if (!s || (g.owner && g.owner !== s.owner)) {
        g.down = g.held = g.armed = false;
        g.tap = g.owner = undefined;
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
    if (g.down) return "";
    if (reason(s)) { g.tap = undefined; return ""; }
    g.owner = s.owner;
    g.down = true;
    g.start = now;
    const twice = g.tap !== undefined && now >= g.tap && now - g.tap <= 340;
    g.tap = undefined;
    g.armed = s.mode === "ptt" && !twice;
    if (s.mode === "conversation") return command(s, "hangup");
    if (twice) return command(s, "mode", "conversation");
    return "";
}

function hold(g, s) {
    if (!g.down || !g.armed || !s || g.owner !== s.owner || reason(s) || s.mode !== "ptt") return "";
    g.armed = false;
    g.held = true;
    return command(s, "ptt", true);
}
