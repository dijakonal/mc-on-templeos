#!/usr/bin/env bash
# HolyGL host verification: renders a perspective-correct checkerboard
# through src/HGL.HC with hcc on Linux and writes hgl_check.png.
# A flat, warped, or missing checkerboard means the pipeline is broken.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-/tmp/opengltest}"
mkdir -p "$OUT"
hcc -o "$OUT/hgl_check" src/HGL_TEST.HC -clibs='-lm'
"$OUT/hgl_check" > "$OUT/hgl_check.ppm"
ffmpeg -y -loglevel error -f image2 -i "$OUT/hgl_check.ppm" "$OUT/hgl_check.png"
echo "wrote $OUT/hgl_check.png -- expect a perspective-correct checkerboard"

# Atlas fetch path: renders a quad sampling the real atlas.bin.
if [ -f atlas.bin ]; then
  hcc -o "$OUT/hgl_atlas_check" src/HGL_ATLAS_TEST.HC -clibs='-lm'
  (cd . && "$OUT/hgl_atlas_check" > "$OUT/hgl_atlas_check.ppm")
  ffmpeg -y -loglevel error -f image2 -i "$OUT/hgl_atlas_check.ppm" "$OUT/hgl_atlas_check.png"
  echo "wrote $OUT/hgl_atlas_check.png -- expect a green grass-textured quad"
fi
