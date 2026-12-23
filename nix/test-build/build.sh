#!/usr/bin/env bash
# Build the test build of this checkout and keep it from garbage collection:
#   nix/test-build/build.sh [OUT-LINK]
# then OUT-LINK/bin/loft-test-build switch | status | revert.
# To refresh it: merge the newer branch heads, commit, run this again, and
# `switch` again (the first switch's backup stays the one `revert` restores).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
out=${1:-$HOME/.local/share/loft-test-build/result}
mkdir -p "$(dirname "$out")"
nice -n 15 nix build "path:$here" --override-input loft "git+file://$root" --no-write-lock-file \
  --max-jobs "${JOBS:-3}" --cores "${CORES:-6}" -o "$out"
echo "$out/bin/loft-test-build"
