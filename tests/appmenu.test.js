// Unit tests for src/services/appmenu.js (what loft-appmenu is told about the
// focused window): node tests/appmenu.test.js src/services/appmenu.js
const fs = require("fs");
const assert = require("assert");

const src = fs.readFileSync(process.argv[2], "utf8").replace(/^\.pragma library.*$/m, "");
const { focusMessage } = new Function(`${src}; return { focusMessage };`)();
const win = (id, pid) => ({ id, pid });

const ws = [win(3, 10), win(1, 10), win(2, 20), win(4, 20), win(5, -1), win(6, 0)];
assert.deepStrictEqual(focusMessage(ws, ws[0]), { cmd: "focus", pid: 10, index: 1, count: 2, exclude: [20] });
assert.deepStrictEqual(focusMessage(ws, null), { cmd: "focus" });

// Unknown process, or a window that closed before the message was made.
assert.deepStrictEqual(focusMessage(ws, ws[4]), { cmd: "focus" });
assert.deepStrictEqual(focusMessage(ws, win(9, 10)), { cmd: "focus" });
assert.deepStrictEqual(focusMessage(ws, win(9, 99)), { cmd: "focus" });
