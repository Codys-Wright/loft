.pragma library

// What Keep Awake asks systemd-logind to block (KeepAwake.qml), besides the
// PowerDevil inhibition loft-kwin holds; tested by tests/keepawake.test.js.
//
// PowerDevil's inhibition stops idle: dimming, displays off, idle lock, idle
// sleep. It doesn't stop sleep someone asks for, and PowerDevil counts
// closing the lid as asking (HandleButtonEvents never checks inhibitions).
// It also owns logind's lid switch, so a `handle-lid-switch` lock changes
// nothing. A `sleep` lock does: logind then refuses PowerDevil's Suspend.
//
// That one lock covers both settings, so they can't differ on one machine:
// on a laptop only "lid closed" takes it (never the default-on "block
// suspend", or a closed laptop would stay awake in a bag), elsewhere "block
// suspend" does.
function logindLocks(s) {
    if (!s.active)
        return "";
    return (s.laptop ? s.lidClosed : s.blockSleep) ? "sleep" : "";
}

// Holds the locks until its stdin closes: `cat` ends with the shell, however
// that ends, and systemd-inhibit lets go when `cat` does.
function inhibitCommand(what, reason) {
    return ["systemd-inhibit", `--what=${what}`, "--who=Loft", `--why=Keep Awake (${reason})`, "--mode=block", "cat"];
}
