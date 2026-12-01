#!/usr/bin/env bash
# Verify the shipped .qsb binaries (and their GLSL sources) against SHA256SUMS.
set -euo pipefail
cd "$(dirname "$0")"
sha256sum -c SHA256SUMS
