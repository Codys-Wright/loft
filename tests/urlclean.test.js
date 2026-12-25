// Unit tests for src/services/urlclean.js (Clean URL), run by `nix flake check`
// (clipboard-urlclean): node tests/urlclean.test.js src/services/urlclean.js
const fs = require("fs");
const assert = require("assert");

// The QML library is plain JS behind a `.pragma library` line.
const src = fs.readFileSync(process.argv[2], "utf8").replace(/^\.pragma library.*$/m, "");
const lib = new Function(`${src}; return { clean, isUrl, isTracked, forgetScript };`)();

const cases = [
    ["https://example.com/a?utm_source=x&utm_medium=y", "https://example.com/a"],
    ["https://example.com/a?id=7&utm_campaign=z#top", "https://example.com/a?id=7#top"],
    ["https://shop.example.com/i/42?color=red&fbclid=IwAR1&gclid=abc", "https://shop.example.com/i/42?color=red"],
    ["https://www.youtube.com/watch?v=dQw4w9WgXcQ&si=abc&t=42", "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=42"],
    ["https://youtu.be/dQw4w9WgXcQ?si=abc", "https://youtu.be/dQw4w9WgXcQ"],
    ["https://open.spotify.com/track/1?si=abc", "https://open.spotify.com/track/1"],
    ["https://x.com/user/status/1?s=20&t=abc", "https://x.com/user/status/1"],
    // `si`, `s`, `t` mean something elsewhere: kept.
    ["https://example.com/search?s=shoes&t=1&si=2", "https://example.com/search?s=shoes&t=1&si=2"],
    ["https://example.com/page?id=7", "https://example.com/page?id=7"],
    ["  https://example.com/?UTM_Source=x  ", "https://example.com/"],
    // Not a lone URL: untouched.
    ["see https://example.com/?utm_source=x", "see https://example.com/?utm_source=x"],
    ["plain text", "plain text"]
];

for (const [input, want] of cases)
    assert.strictEqual(lib.clean(input), want, `clean(${JSON.stringify(input)})`);

assert.strictEqual(lib.isTracked("https://example.com/?fbclid=1"), true);
assert.strictEqual(lib.isTracked("https://example.com/?id=1"), false);
assert.strictEqual(lib.isUrl("ftp://example.com"), false);

// The original link leaves the history alone, against the real cliphist (the
// flake check has it): `node tests/urlclean.test.js src/… /path/to/cliphist`.
if (process.argv[3]) {
    const path = require("path");
    const { execFileSync } = require("child_process");
    const dir = fs.mkdtempSync(path.join(require("os").tmpdir(), "urlclean-"));
    const env = Object.assign({}, process.env, { CLIPHIST_DB_PATH: path.join(dir, "db"), PATH: `${path.dirname(process.argv[3])}:${process.env.PATH}` });
    const cliphist = (args, input) => execFileSync("cliphist", args, { env, input, encoding: "utf8" });
    const long = `https://example.com/${"a".repeat(300)}?utm_source=x`;
    const link = "https://example.com/a\\b?utm_source=x";
    const keep = [`Notes: see ${link} by Friday`, `${link}&id=7`, `see ${long}`, "https://example.com/a"];
    for (const c of [...keep, link, long])
        cliphist(["store"], c);
    for (const l of [link, long, "https://example.com/never-copied"])
        execFileSync("sh", ["-c", lib.forgetScript, "sh", l], { env });
    const left = cliphist(["-preview-width", "1000", "list"]).trim().split("\n").map(l => l.replace(/^\d+\t/, ""));
    assert.deepStrictEqual(left.sort(), keep.sort());
    fs.rmSync(dir, { recursive: true });
}
console.log(`urlclean: ${cases.length} cases ok`);
