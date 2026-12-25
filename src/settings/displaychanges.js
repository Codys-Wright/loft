.pragma library

// What Settings → Displays sends when Apply is pressed; tests:
// tests/displaychanges.test.js.

// outs: Displays.outputs; pending: the staged changes by connector.
// → { changes, previous, needsConfirm }: what to set, what puts it back
// (Displays.setOutputs), and whether the page asks "keep these settings?".
// KWin takes no negative positions, so moving a display left of or above the
// others moves them all: the layout's top left corner is at 0, 0.
// All by connector: two monitors of one model without a serial number have
// the same identity.
function plan(outs, pending) {
    const changes = {}, previous = {};
    let needsConfirm = false;
    pending = atOrigin(outs, pending);
    for (const name in pending) {
        const o = outs.find(o => o.name === name);
        if (!o)
            continue;
        const p = pending[name];
        const c = {}, prev = {};
        if (p.off !== undefined) {
            c.off = p.off;
            prev.off = !o.enabled;
            // While it is off another one is primary.
            if (p.off && o.primary)
                prev.primary = true;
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

// `pending` with every display's position, shifted to the origin, once one of
// them is moved. Those that stay where they are get none.
function atOrigin(outs, pending) {
    const at = {};
    let moved = false;
    for (const o of outs) {
        const p = pending[o.name] ?? {};
        moved = moved || p.position !== undefined;
        if (p.off !== undefined ? !p.off : o.enabled)
            at[o.name] = p.position ?? (o.logical ? { x: o.logical.x, y: o.logical.y } : undefined);
    }
    const all = Object.values(at).filter(r => r !== undefined);
    if (!moved || all.length === 0)
        return pending;
    const left = Math.min(...all.map(r => r.x)), top = Math.min(...all.map(r => r.y));
    const res = Object.assign({}, pending);
    for (const o of outs) {
        const r = at[o.name];
        if (r === undefined)
            continue;
        const to = { x: r.x - left, y: r.y - top };
        if (pending[o.name]?.position !== undefined || to.x !== o.logical.x || to.y !== o.logical.y)
            res[o.name] = Object.assign({}, pending[o.name], { position: to });
    }
    return res;
}

function over(a, aw, b, bw) {
    return a < b + bw && b < a + aw;
}

// The displays ({ name, x, y, w, h }) without gaps, as the pointer only
// crosses where two share an edge: each one that shares none is moved up to
// the nearest. `held` was just dropped, so the others come first.
// → [{ name, x, y }], those that move.
function closeGaps(rects, held) {
    // The shortest way for r to share an edge with o. Over each other
    // (mirrored) they stay.
    const reach = (r, o) => {
        const inX = over(r.x, r.w, o.x, o.w), inY = over(r.y, r.h, o.y, o.h);
        if (inX && inY)
            return { x: r.x, y: r.y, way: 0 };
        const besideX = r.x < o.x ? o.x - r.w : o.x + o.w, besideY = r.y < o.y ? o.y - r.h : o.y + o.h;
        const to = inX ? { x: r.x, y: besideY } : inY ? { x: besideX, y: r.y } : { x: besideX, y: r.y < o.y ? o.y : o.y + o.h - r.h };
        return { x: to.x, y: to.y, way: Math.abs(to.x - r.x) + Math.abs(to.y - r.y) };
    };
    const left = rects.filter(r => r.name !== held).concat(rects.filter(r => r.name === held));
    const done = left.splice(0, 1), moves = [];
    while (left.length > 0) {
        let best = null;
        for (const r of left)
            for (const o of done) {
                const to = reach(r, o);
                const free = to.way === 0 || done.every(d => !(over(to.x, r.w, d.x, d.w) && over(to.y, r.h, d.y, d.h)));
                if (free && (best === null || to.way < best.way))
                    best = { r: r, x: to.x, y: to.y, way: to.way };
            }
        if (best === null)
            break;
        left.splice(left.indexOf(best.r), 1);
        done.push(Object.assign({}, best.r, { x: best.x, y: best.y }));
        if (best.way > 0)
            moves.push({ name: best.r.name, x: best.x, y: best.y });
    }
    return moves;
}

// `name` gets another size (mode, scale, rotation): what is right of it or
// below it goes along with its edge, so no gap opens and nothing overlaps.
// → [{ name, x, y }], those that move.
function makeRoom(rects, name, w, h) {
    const o = rects.find(r => r.name === name);
    if (!o)
        return [];
    // Beside (below) it, or beside (below) one that is.
    const behind = after => {
        const res = [o];
        for (let i = 0; i < res.length; i++)
            res.push(...rects.filter(r => !res.includes(r) && after(r, res[i])));
        return res.slice(1);
    };
    const right = behind((r, s) => r.x >= s.x + s.w && over(r.y, r.h, s.y, s.h));
    const below = behind((r, s) => r.y >= s.y + s.h && over(r.x, r.w, s.x, s.w));
    const at = rects.map(r => r === o ? Object.assign({}, r, { w: w, h: h }) : Object.assign({}, r, {
        x: right.includes(r) ? r.x + w - o.w : r.x,
        y: below.includes(r) ? r.y + h - o.h : r.y
    }));
    for (const m of closeGaps(at, ""))
        Object.assign(at.find(r => r.name === m.name), { x: m.x, y: m.y });
    return at.filter((r, i) => r.x !== rects[i].x || r.y !== rects[i].y).map(r => ({ name: r.name, x: r.x, y: r.y }));
}
