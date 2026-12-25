#!/usr/bin/env bash
# The brightness a display ends on is the last one set, however slow DDC/CI is:
# tests/brightness/run.sh src/services (quickshell on PATH)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
t="$(mktemp -d)"
trap 'rm -rf "$t"' EXIT
mkdir -p "$t/shell/services" "$t/home" "$t/run"
chmod 700 "$t/run"
cp "$here/shell.qml" "$t/shell/"
cp "$1/Brightness.qml" "$t/shell/services/"
cp -r "$here/bin" "$t/bin"
chmod -R u+wx "$t/bin"
export PATH="$t/bin:$PATH" HOME="$t/home" XDG_RUNTIME_DIR="$t/run" QT_QPA_PLATFORM=offscreen T="$t"
timeout 60 quickshell --path "$t/shell" --no-color > "$t/log" 2>&1 || true
want="$(cat "$here/expected.txt")"
got="$(sed -n 's/.*GOT //p' "$t/log")"
if [ "$got" != "$want" ]; then
  diff <(echo "$want") <(echo "$got") >&2 || true
  cat "$t/log" >&2
  exit 1
fi
echo "brightness: ok"
