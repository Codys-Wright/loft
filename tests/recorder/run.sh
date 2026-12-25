#!/usr/bin/env bash
# Runs src/services/Recorder.qml in Quickshell, offscreen, with fake recorders:
# tests/recorder/run.sh src/services/Recorder.qml (quickshell on PATH)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
t="$(mktemp -d)"
trap 'rm -rf "$t"' EXIT
mkdir -p "$t/shell" "$t/home" "$t/run"
chmod 700 "$t/run"
cp -r "$here/shell.qml" "$here/services" "$t/shell/"
chmod -R u+w "$t/shell"
cp "$1" "$t/shell/services/Recorder.qml"
cp -r "$here/bin" "$t/bin"
chmod -R u+wx "$t/bin"
export PATH="$t/bin:$PATH" HOME="$t/home" XDG_RUNTIME_DIR="$t/run" QT_QPA_PLATFORM=offscreen
timeout 60 quickshell --path "$t/shell" --no-color > "$t/log" 2>&1 || true
got="$(grep -c 'FINISHED .* true' "$t/log" || true)"
names="$(sed -n 's/.*FINISHED \(.*\) true.*/\1/p' "$t/log" | sort -u | wc -l)"
files="$(find "$t/home/Videos/Recordings" -name '*.mp4' | wc -l)"
parts="$(find "$t/home/Videos/Recordings" -name '*.part*' | wc -l)"
if [ "$got $names $files $parts" != "2 2 2 0" ]; then
  echo "recorder: finished $got (names $names), files $files, unjoined parts $parts; expected 2 (2), 2, 0" >&2
  cat "$t/log" >&2
  ls -R "$t/home/Videos" >&2
  exit 1
fi
if ! grep -q 'NOTICE Recording failed: no element x264enc$' "$t/log"; then
  echo "recorder: a failed recording doesn't say why" >&2
  cat "$t/log" >&2
  exit 1
fi
echo "recorder: ok"
