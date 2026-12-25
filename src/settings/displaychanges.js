.pragma library

// What Settings → Displays sends when Apply is pressed; tests:
// tests/displaychanges.test.js.

// outs: Displays.outputs; pending: the staged changes by connector.
// → { changes, previous, needsConfirm }: what to set, what puts it back
// (Displays.setOutputs), and whether the page asks "keep these settings?".
// All by connector: two monitors of one model without a serial number have
// the same identity.
function plan(outs, pending) {
    const changes = {}, previous = {};
    let needsConfirm = false;
    for (const name in pending) {
        const o = outs.find(o => o.name === name);
        if (!o)
            continue;
        const p = pending[name];
        const c = {}, prev = {};
        if (p.off !== undefined) {
            c.off = p.off;
            prev.off = !o.enabled;
            needsConfirm = true;
        }
        for (const k of ["mode", "scale", "transform"])
            if (p[k] !== undefined) {
                c[k] = p[k];
                prev[k] = o[k];
                needsConfirm = true;
            }
        if (p.position !== undefined) {
            c.position = p.position;
            if (o.logical)
                prev.position = { x: o.logical.x, y: o.logical.y };
        }
        if (p.vrr !== undefined) {
            c.vrr = p.vrr;
            // KScreen: the policy it had (never / automatic / always).
            prev.vrr = o.vrr_policy ?? o.vrr_enabled;
        }
        if (p.hdr !== undefined) {
            c.hdr = p.hdr;
            prev.hdr = o.hdr_enabled;
            needsConfirm = true;
        }
        if (p.primary === true && !o.primary) {
            c.primary = true;
            // Reverting makes the old primary display primary again.
            const was = outs.find(x => x.primary);
            if (was)
                previous[was.name] = Object.assign({}, previous[was.name], { primary: true });
        }
        // Turning it back off needs nothing else restored.
        previous[name] = prev.off === true ? { off: true } : Object.assign({}, previous[name], prev);
        changes[name] = c;
    }
    return { changes, previous, needsConfirm };
}
