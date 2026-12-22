pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// niri settings for the Settings app, through the `loft-niri` backend
// (crates/loft-niri). Runtime changes are stored in
// $LOFT_STATE_DIR/overrides/niri.json and rendered into overrides/niri.kdl,
// which the session includes; the user's own KDL is never edited (PLAN §4.1).
//
//   keys      every managed setting: { value, source: override|config|default,
//             config, default, file, line, kind, min, max, options }
//   binds     every keybind in the config tree, with source and shadowing,
//             and `shortcuts`: the rows of Settings → Keyboard Shortcuts
//             (the config's binds with the user's changes, bind_ops)
//
// Setters send one JSON batch to `loft-niri apply`, which records, renders,
// validates with `niri validate`, swaps the fragment in and reloads niri.
Singleton {
    id: root

    property var keys: ({})
    property string configPath: ""
    property var bindsData: ({ binds: [], files: [], conflicts: [], errors: [] })

    property string error: ""
    readonly property bool busy: runner.running || queue.length > 0
    property var queue: []

    readonly property bool hasOverrides: Object.values(keys).some(k => k.source === "override")

    function value(key) {
        return keys[key]?.value;
    }

    function overridden(key) {
        return keys[key]?.source === "override";
    }

    function anyOverridden(prefix) {
        return Object.keys(keys).some(k => k.startsWith(prefix) && keys[k].source === "override");
    }

    function refresh() {
        showProc.running = true;
    }

    function refreshBinds() {
        bindsProc.running = true;
    }

    // ── Setters ─────────────────────────────────────────────────────────
    // A batch: { set: {key: value}, unset: [key], outputs: {identity: change},
    //            reset_outputs: [identity], live, record, render }
    function apply(batch, done) {
        queue = queue.concat([{ batch: batch, done: done ?? null }]);
        if (!runner.running)
            next();
    }

    function set(key, v) {
        const s = {};
        s[key] = v;
        apply({ set: s });
    }

    function unset(keyOrSection) {
        apply({ unset: [keyOrSection] });
    }

    function unsetAll(list) {
        apply({ unset: list });
    }

    // Settings → Keyboard Shortcuts: [{ op: set|disable|enable|reset|add|reset_all,
    // id, combo, record }] (crates/loft-niri/src/shortcuts.rs). Validated with
    // `niri validate`; a rejected change leaves the previous shortcuts.
    function bindOps(ops, done) {
        apply({ bind_ops: ops }, done);
    }

    // Shortcut rows: { id, combo, modifiers, trigger, default_combo, label,
    // action, args, action_text, category, origin, file, line, state,
    // replaced_by, also_defined, record, loft }.
    readonly property var shortcuts: bindsData.shortcuts ?? []

    function next() {
        if (queue.length === 0)
            return;
        const [job, ...rest] = queue;
        queue = rest;
        runner.job = job;
        runner.command = ["loft-niri", "--json", "apply", JSON.stringify(job.batch)];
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
                root.error = r.ok ? "" : (r.error ?? "loft-niri failed");
                const done = runner.job?.done;
                if (done)
                    done(r);
            }
        }
        onExited: code => {
            if (code !== 0 && root.error === "")
                root.error = `loft-niri exited with ${code}`;
            root.refresh();
            if (runner.job?.batch?.bind_ops)
                root.refreshBinds();
            root.next();
        }
    }

    Process {
        id: showProc
        command: ["loft-niri", "--json", "show"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const r = JSON.parse(text);
                    if (r.ok === false) {
                        root.error = r.error;
                        return;
                    }
                    root.keys = r.keys ?? {};
                    root.configPath = r.config ?? "";
                } catch (e) {
                    console.warn(`NiriSettings: bad show: ${e}`);
                }
            }
        }
    }

    Process {
        id: bindsProc
        command: ["loft-niri", "--json", "binds"]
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
                    console.warn(`NiriSettings: bad binds: ${e}`);
                }
            }
        }
    }

    // Re-read when the set of outputs or the screens change.
    Connections {
        target: Compositor
        function onOutputsChanged() {
            root.refresh();
        }
    }

    Connections {
        target: Quickshell
        function onScreensChanged() {
            root.refresh();
        }
    }
}
