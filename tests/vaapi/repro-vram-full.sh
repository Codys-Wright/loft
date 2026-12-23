#!/usr/bin/env bash
# Video decoding with VRAM full, through nvidia-vaapi-driver's copy-back path
# (av_hwframe_transfer_data → vaGetImage → nvGetImage), the path Qt falls back
# to when vaExportSurfaceHandle fails. Without nix/qt/nvidia-vaapi-driver-
# get-image.patch nvGetImage reads through a NULL backing image and the
# process segfaults (exit 139); with it, vaGetImage fails (ffmpeg: "Failed to
# download frame", exit != 139). NVIDIA + nvidia-vaapi-driver only.
#
#   tests/vaapi/repro-vram-full.sh CLIP.mp4 [DRIVER_DIR]
#
# DRIVER_DIR defaults to this checkout's nvidia-vaapi-driver-loft.
set -euo pipefail
clip=${1:?usage: repro-vram-full.sh CLIP [DRIVER_DIR]}
here=$(cd "$(dirname "$0")" && pwd)
drv=${2:-$(nix build --no-link --print-out-paths "$here/../..#nvidia-vaapi-driver-loft")/lib/dri}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
nix shell nixpkgs#gcc -c gcc -O2 -shared -fPIC -o "$work/vramfull.so" "$here/vramfull.c" -ldl
ffmpeg=$(nix build --no-link --print-out-paths nixpkgs#ffmpeg-full.bin)/bin/ffmpeg
set +e
env LIBVA_DRIVER_NAME=nvidia LIBVA_DRIVERS_PATH="$drv" NVD_MAX_DETACHED_BACKING_IMAGES=0 \
  VRAMFULL_AFTER=4 LD_PRELOAD="$work/vramfull.so" \
  "$ffmpeg" -v error -hwaccel vaapi -hwaccel_output_format vaapi -i "$clip" -t 3 \
  -vf hwdownload,format=nv12 -f null - 2>&1 | grep -v 'backing-image allocation #' | tail -4
rc=${PIPESTATUS[0]}
set -e
if [ "$rc" = 139 ]; then echo "SEGFAULT (nvGetImage): driver unpatched"; exit 1; fi
echo "no crash (exit $rc): vaGetImage failed cleanly"
