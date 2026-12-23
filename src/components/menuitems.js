.pragma library

// What a menu's items need drawn (components/MenuRow.qml); tested by
// tests/menuitems.test.js.

// Golden Gate: icons only on a few common actions. Apps put one on nearly
// every item of their exported menus, as an icon name: these are the ones
// kept (Nerd Font glyphs).
var common = {
    "document-new": "\u{F0752}",
    "document-open": "\u{F0770}",
    "document-save": "\u{F0193}",
    "document-share": "\u{F0496}",
    "edit-cut": "\u{F0190}",
    "edit-copy": "\u{F018F}",
    "edit-paste": "\u{F0192}",
    "configure": "\u{F0493}",
    "preferences-system": "\u{F0493}"
};

// The glyph to draw for an item's `icon`: a glyph as it is, an icon name
// only when it is one of the common actions.
function glyph(icon) {
    return !icon ? "" : /^[\x20-\x7e]+$/.test(icon) ? (common[icon] || "") : icon;
}

// The columns a menu needs so that its labels line up: the toggle column
// and the width of its pictures. `inset`: text from the row's edge.
function columns(items, inset) {
    const rows = items || [];
    const lead = rows.some(i => i.thumb) ? 44 : rows.some(i => i.swatch) ? 28 : rows.some(i => glyph(i.icon) !== "") ? 16 : 0;
    const x = inset + (rows.some(i => i.toggle) ? 13 : 0);
    return { lead: lead, leadX: x, labelX: x + (lead > 0 ? lead + 8 : 0) };
}
