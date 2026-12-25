#!/usr/bin/env bash
# Two changes right after each other both count, also when the command for the
# first still runs: tests/quick-changes/run.sh src/services (quickshell on PATH)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
t="$(mktemp -d)"
trap 'rm -rf "$t"' EXIT
mkdir -p "$t/shell" "$t/home" "$t/run"
chmod 700 "$t/run"
cp -r "$here/shell.qml" "$here/services" "$t/shell/"
chmod -R u+w "$t/shell"
cp "$1"/{Cleaner,KdeInput,LoginItems,MediaTools}.qml "$t/shell/services/"
cp -r "$here/bin" "$t/bin"
chmod -R u+wx "$t/bin"
export PATH="$t/bin:$PATH" HOME="$t/home" XDG_RUNTIME_DIR="$t/run" QT_QPA_PLATFORM=offscreen T="$t"
timeout 60 quickshell --path "$t/shell" --no-color > "$t/log" 2>&1 || true
want="$(cat "$here/expected.txt")"
got="$(sed -n 's/.*GOT //p' "$t/log"; echo "saved schedule $(cat "$t/schedule")"; echo "saved repeat $(cat "$t/RepeatDelay") $(cat "$t/RepeatRate")"; echo "saved login $(ls "$t/login")")"
if [ "$got" != "$want" ]; then
  diff <(echo "$want") <(echo "$got") >&2 || true
  cat "$t/log" >&2
  exit 1
fi
echo "quick-changes: ok"
