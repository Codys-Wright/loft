.pragma library

// Names for lists: every sort by name in the shell goes through here, so an
// app, device or stream without one can't break the sort (#109).
// Tests: tests/names.test.js.

// A–Z; a missing name counts as "".
function compare(a, b) {
    return String(a ?? "").localeCompare(String(b ?? ""));
}

// "org.gnome.Nautilus" → "Nautilus", "foot" → "Foot"
function prettify(appId) {
    if (!appId)
        return "";
    const last = appId.split(".").pop() || appId;
    return last.charAt(0).toUpperCase() + last.slice(1);
}

// A desktop entry's name, else one made from its app ID.
function ofEntry(e) {
    return e.name || prettify(e.id);
}

// Installed apps as picker options, A–Z: { value: app id (StartupWMClass,
// else the entry id), label }.
function options(entries) {
    return entries.filter(e => e && !e.noDisplay).map(e => ({
                value: e.startupClass || e.id,
                label: ofEntry(e)
            })).sort((a, b) => compare(a.label, b.label));
}
