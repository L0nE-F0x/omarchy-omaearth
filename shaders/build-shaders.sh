#!/usr/bin/env bash
# Reproducible compile of globe.frag and stars.frag to Qt .qsb binaries.
# Pin: qsb 6.12.0 from qt6-shadertools 6.12.0 (Qt Shader Baker, QShader 6.12.0).
# Flags: --glsl "120,330,300 es"
#   - 330 and 300 es serve the Omarchy shell's GL 4.6 context
#   - 120 (with EXT_gpu_shader4 + ARB_shader_texture_lod, emitted by SPIRV-Cross)
#     serves contexts that report GL 2.x
# Fails closed if qsb is missing or is not exactly version 6.12.0.
set -euo pipefail
cd "$(dirname "$0")"

QSB="${QSB:-/usr/lib/qt6/bin/qsb}"
if [ ! -x "$QSB" ]; then
  QSB="$(command -v qsb || true)"
fi
if [ -z "$QSB" ] || [ ! -x "$QSB" ]; then
  echo "qsb not found. Install Qt Shader Tools 6.12.0 (Arch: qt6-shadertools 6.12.0)." >&2
  exit 1
fi

version="$("$QSB" --version 2>/dev/null | head -n1 || true)"
if [ "$version" != "qsb 6.12.0" ]; then
  echo "error: expected 'qsb 6.12.0', got '${version:-unknown}'." >&2
  echo "Refusing to build: SHA256SUMS is valid only for qsb 6.12.0." >&2
  exit 1
fi

for f in globe.frag stars.frag; do
  "$QSB" --glsl "120,330,300 es" -o "$f.qsb" "$f"
  echo "built $f.qsb"
done
