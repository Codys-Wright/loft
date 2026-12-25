.pragma library

// file:// links for paths. "#" and "?" in a name ("Song #1.wav") would end
// the path there, and "%" would start a code.
// Tests: tests/fileurl.test.js.

// For an Image or MediaPlayer source: only those three are written as codes,
// so it stays the text Qt gives back for it.
function source(path) {
    return "file://" + path.replace(/[%#?]/g, encodeURIComponent);
}

// The path of a source().
function path(url) {
    return url.startsWith("file://") ? url.slice(7).replace(/%(25|23|3F)/g, decodeURIComponent) : url;
}

// For other apps (text/uri-list): everything that needs a code has one.
function uri(path) {
    return "file://" + path.split("/").map(encodeURIComponent).join("/");
}
