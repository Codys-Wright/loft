.pragma library

// The ⌘⇧5 selector's modes. The last one used is saved in capture.json.
const MODES = ["shot", "scroll", "record", "text", "color"];

// A saved mode as the selector can show it: an older Loft may have saved one
// that is gone ("panorama", the whole-workspace shot).
function saved(mode) {
    return MODES.includes(mode) ? mode : "shot";
}

// The name for a capture made at `stamp` (to the second), given the last one
// handed out: two in one second get different names, or the second would
// replace the first.
function nextStamp(stamp, last) {
    const m = /^(.*?)(?:-(\d+))?$/.exec(last.startsWith(stamp) ? last.slice(stamp.length) : "?");
    return m[1] !== "" ? stamp : `${stamp}-${+(m[2] ?? 1) + 1}`;
}

// sh -c exportScript BASE EXT FFMPEG-ARGS…: ffmpeg into BASE.EXT, or BASE-2.EXT,
// BASE-3.EXT … when that exists (an earlier clip of the same recording), and
// print the path. A failed export leaves no half file.
const exportScript = `base="$1" ext="$2"; shift 2
out="$base.$ext" n=1
# Taking the name and checking it is one step (noclobber).
until (set -C; : > "$out") 2>/dev/null; do
  [ -e "$out" ] || { echo "can't write $out" >&2; exit 1; }
  n=$((n + 1)); out="$base-$n.$ext"
done
ffmpeg -v error -y "$@" "$out" </dev/null || { rm -f "$out"; exit 1; }
printf %s "$out"`;
