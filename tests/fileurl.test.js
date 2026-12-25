// Unit tests for src/services/fileurl.js, and that files go to other apps
// and into pictures through it:
//   node tests/fileurl.test.js src/services/fileurl.js src
const fs = require("fs");
const path = require("path");
const assert = require("assert");

const src = fs.readFileSync(process.argv[2], "utf8").replace(/^\.pragma library.*$/m, "");
const urls = new Function(`${src}; return { source, path, uri };`)();

for (const p of ["/a/Song #1.wav", "/a/who?.png", "/a/100%.png", "/a/50%23.png", "/a/plain b/ö.png"]) {
    assert.strictEqual(decodeURIComponent(new URL(urls.uri(p)).pathname), p);
    assert.strictEqual(decodeURIComponent(new URL(urls.source(p)).pathname), p);
    assert.strictEqual(urls.path(urls.source(p)), p);
}
assert.strictEqual(urls.uri("/a/Song #1.wav"), "file:///a/Song%20%231.wav");
// Without those characters a source is the path as it is (it is compared as text).
assert.strictEqual(urls.source("/a/plain b/ö.png"), "file:///a/plain b/ö.png");
assert.strictEqual(urls.path("/a/b%23.png"), "/a/b%23.png");

// encodeURI leaves "#" and "?" as they are: never for a file.
const files = fs.readdirSync(process.argv[3], { recursive: true }).filter(f => /\.(qml|js)$/.test(f));
const bad = files.filter(f => /\bencodeURI\(/.test(fs.readFileSync(path.join(process.argv[3], f), "utf8")));
assert.deepStrictEqual(bad, [], "use fileurl.js");
console.log("fileurl: ok");
