#!/usr/bin/env bash
# KWin is the only backend (#79, #91): nothing in the shell asks which
# compositor runs. `Compositor.kde` says whether there is one at all, for the
# services that read or write KDE's own state.
set -euo pipefail
src="${1:-$(cd "$(dirname "$0")/.." && pwd)/src}"
if hits=$(grep -rnE 'Compositor\??\.(backend|session|kde)\b' "$src" --include='*.qml' --include='*.js' | grep -v "^$src/services/"); then
    printf 'compositor check outside src/services/ (KWin is the only backend):\n%s\n' "$hits" >&2
    exit 1
fi
if hits=$(grep -rnE '\b(Compositor|KWin|impl)\??\.capabilities\b' "$src" --include='*.qml' --include='*.js'); then
    printf 'Compositor.capabilities is gone (KWin is the only backend):\n%s\n' "$hits" >&2
    exit 1
fi
