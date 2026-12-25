pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Loft's own keyboard shortcuts, window rules and spaces, through the Rust
// helper `bin`. Every call to it goes through `bin`.
//
//   binds   every shortcut, with source and shadowing, and `shortcuts`: the
//           rows of Settings → Keyboard Shortcuts (the defaults with the
//           user's changes, bindOps)
//
// Setters send one JSON batch to `<bin> apply`, answered with { ok, error }:
// { bind_ops } (here), { window_rules, window_glass, reset_window_rules }
// (WindowRules, DockData). Batches run one at a time, in order.
Singleton {
    id: root

    readonly property string bin: "loft-config"

    property var bindsData: ({ binds: [], files: [], conflicts: [], errors: [] })
    // Shortcut rows: { id, combo, modifiers, trigger, default_combo, label,
    // action, args, action_text, category, origin, file, line, state,
    // replaced_by, also_defined, record, loft }.
    readonly property var shortcuts: bindsData.shortcuts ?? []

    // The last change's error ("" when it went through).
    property string error: ""
    readonly property bool busy: runner.running || queue.length > 0
    property var queue: []

    function refreshBinds() {
        bindsProc.running = true;
    }

    // done(result): { ok, error? }.
    function apply(batch, done) {
        queue = queue.concat([{ batch: batch, done: done ?? null }]);
        if (!runner.running)
            next();
    }

    // Settings → Keyboard Shortcuts: [{ op: set|disable|enable|reset|add|reset_all,
    // id, combo, record }]. A rejected change leaves the previous shortcuts.
    function bindOps(ops, done) {
        apply({ bind_ops: ops }, done);
    }

    function next() {
        if (queue.length === 0)
            return;
        const [job, ...rest] = queue;
        queue = rest;
        runner.job = job;
        runner.command = [bin, "--json", "apply", JSON.stringify(job.batch)];
        runner.running = true;
    }

    Process {
        id: runner
        property var job: null
        stdout: StdioCollector {
            onStreamFinished: {
                let r = null;
                try {
                    r = JSON.parse(text);
                } catch (e) {
                    r = { ok: false, error: text.trim() || `${e}` };
                }
                root.error = r.ok ? "" : (r.error ?? `${root.bin} failed`);
                const done = runner.job?.done;
                if (done)
                    done(r);
            }
        }
        onExited: code => {
            if (code !== 0 && root.error === "")
                root.error = `${root.bin} exited with ${code}`;
            if (runner.job?.batch?.bind_ops) {
                root.refreshBinds();
                if (code === 0)
                    reloadLater.restart();
            }
            root.next();
        }
    }

    // KWin has the shortcuts as a script it loads (docs/KWIN.md §4.5): load
    // it again with the change. Several changes in a row make one reload.
    property string keysError: ""
    readonly property string keysScript: Quickshell.env("LOFT_PLASMA_SHORTCUTS") ?? ""

    Timer {
        id: reloadLater
        interval: 300
        onTriggered: {
            if (root.keysScript === "")
                return;
            if (keysProc.running) // it may have read the file already
                restart();
            else
                keysProc.running = true;
        }
    }

    Process {
        id: keysProc
        command: [root.keysScript, "reload"]
        stderr: StdioCollector {
            id: keysErr
        }
        onExited: code => root.keysError = code === 0 ? "" : `The change is saved, but KWin didn't take it: ${keysErr.text.trim() || code}`
    }

    Process {
        id: bindsProc
        command: [root.bin, "--json", "binds"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const r = JSON.parse(text);
                    if (r.ok === false) {
                        root.error = r.error;
                        return;
                    }
                    root.bindsData = r;
                } catch (e) {
                    console.warn(`LoftConfig: bad binds: ${e}`);
                }
            }
        }
    }
}
