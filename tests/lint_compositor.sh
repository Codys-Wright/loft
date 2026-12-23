#!/usr/bin/env bash
# Pages ask Compositor.capabilities or a feature service, never the backend's
# name (#79). Fails on `Compositor.backend` comparisons outside src/services/.
set -euo pipefail
src="${1:-$(cd "$(dirname "$0")/.." && pwd)/src}"
if hits=$(grep -rnE 'Compositor\??\.backend\s*[!=]==?' "$src" --include='*.qml' --include='*.js' | grep -v "^$src/services/"); then
    printf 'Compositor.backend compared outside src/services/ (use Compositor.capabilities):\n%s\n' "$hits" >&2
    exit 1
fi
