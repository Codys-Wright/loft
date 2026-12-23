#!/usr/bin/env bash
# Exercise the real drop-in installation and removal without a user bus.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export HOME="$tmp/home" XDG_RUNTIME_DIR="$tmp/run"
# Load definitions only; never dispatch a verb or contact the session.
# shellcheck disable=SC1090
source <(sed '/^case "${1:-}" in/,$d' "$here/loft-test-build.sh")
sctl() { [[ "$*" = daemon-reload ]]; }
: "${backup:?}" "${units:?}" "${conf:?}"
[[ "$backup" == "$HOME/"* && "$units" == "$XDG_RUNTIME_DIR/"* ]]
files="$tmp/files"
keys=loft-plasma-keys.service
saved="$backup/dropins/$keys.d/99-atlas-voice.conf"
mkdir -p "$files/dropins" "$files/bin" "$(dirname "$saved")"
touch "$files/bin/loft"
printf '[Service]\nExecStart=\nExecStart=/example/xremap config.json\n' > "$files/dropins/$keys"
install_test
cmp "$files/dropins/$keys" "$units/$keys.d/$conf"
[[ ! -e "$units/$keys.d/zzz-atlas-voice.conf" ]]
remove_test
printf '[Service]\nExecStart=\nExecStart=/example/xremap config.json remap.json\n' > "$saved"
install_test
cmp "$saved" "$units/$keys.d/zzz-atlas-voice.conf"
[[ "$conf" < zzz-atlas-voice.conf ]]
remove_test
[[ ! -e "$units/$keys.d/zzz-atlas-voice.conf" && -f "$saved" ]]
echo 'ok: plain keyboard, Atlas override, removal and backup'
