#!/usr/bin/env bash
# Verify shader sources and shipped .qsb binaries.
#
#   ./verify-shaders.sh              check committed files against SHA256SUMS
#   ./verify-shaders.sh --rebuild    also rebuild from the reviewed GLSL with
#                                    the pinned qsb 6.12.0 into a temp dir and
#                                    require bit-identical digests (fail closed)
set -euo pipefail
cd "$(dirname "$0")"

sha256sum -c SHA256SUMS

if [ "${1:-}" = "" ]; then
  exit 0
fi
if [ "${1:-}" != "--rebuild" ]; then
  echo "usage: $0 [--rebuild]" >&2
  exit 2
fi

tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT
cp globe.frag stars.frag SHA256SUMS build-shaders.sh "$tmpdir/"

# Rebuild in isolation so a tool mismatch cannot overwrite the shipped artifacts.
QSB="${QSB:-/usr/lib/qt6/bin/qsb}"
if [ ! -x "$QSB" ]; then
  QSB="$(command -v qsb || true)"
fi
if [ -z "${QSB}" ] || [ ! -x "${QSB}" ]; then
  echo "error: --rebuild requires the pinned qsb 6.12.0 tool." >&2
  exit 1
fi
QSB="$QSB" "$tmpdir/build-shaders.sh"

# Compare only the rebuilt binaries to the pinned .qsb digests.
expected_globe=$(awk '/ globe\.frag\.qsb$/ {print $1}' SHA256SUMS)
expected_stars=$(awk '/ stars\.frag\.qsb$/ {print $1}' SHA256SUMS)
got_globe=$(sha256sum "$tmpdir/globe.frag.qsb" | awk '{print $1}')
got_stars=$(sha256sum "$tmpdir/stars.frag.qsb" | awk '{print $1}')
fail=0
if [ "$got_globe" != "$expected_globe" ]; then
  echo "error: rebuilt globe.frag.qsb digest $got_globe does not match SHA256SUMS $expected_globe" >&2
  fail=1
fi
if [ "$got_stars" != "$expected_stars" ]; then
  echo "error: rebuilt stars.frag.qsb digest $got_stars does not match SHA256SUMS $expected_stars" >&2
  fail=1
fi
if [ "$fail" -ne 0 ]; then
  echo "Refusing to accept a source-to-binary mismatch." >&2
  exit 1
fi
echo "rebuild matches SHA256SUMS (qsb 6.12.0, --glsl \"120,330,300 es\")"
