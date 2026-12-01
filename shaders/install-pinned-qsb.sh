#!/usr/bin/env bash
# Install the exact qsb 6.12.0 tool used to produce the shipped .qsb binaries.
#
# Current Arch extra ships a newer qt6-shadertools, so CI must not
# `pacman -S qt6-shadertools`. This script downloads the 6.12.0-1 package
# from the Arch Linux Archive by pinned URL, checks its SHA-256, and lets
# pacman verify the official packager signature.
#
# Package: https://archive.archlinux.org/packages/q/qt6-shadertools/qt6-shadertools-6.12.0-1-x86_64.pkg.tar.zst
# Depends (no version pin): glibc, libgcc, libstdc++, qt6-base
# Signature: Antonio Rojas <arojas@archlinux.org>
#   primary fingerprint 9D74 DF6F 91B7 BDAB D581 5CA8 4AC5 588F 941C 2A25
set -euo pipefail

PKG_NAME="qt6-shadertools-6.12.0-1-x86_64.pkg.tar.zst"
PKG_URL="https://archive.archlinux.org/packages/q/qt6-shadertools/${PKG_NAME}"
PKG_SHA256="6e7863301b3111a6a9acd8b042b9e5a874c0c289287b3ecdd6209d6d67f6554a"

if [ "$(id -u)" -ne 0 ]; then
  echo "error: $0 must run as root (pacman -U)." >&2
  exit 1
fi

# libQt6Core/Gui for the pinned qsb. 6.12.0-1 depends on qt6-base with no
# version pin; the compiler itself comes from the archived shadertools package.
pacman -Sy --noconfirm --needed qt6-base curl

tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT
cd "$tmpdir"

curl -fsSL --proto '=https' --tlsv1.2 -o "$PKG_NAME" "$PKG_URL"
curl -fsSL --proto '=https' --tlsv1.2 -o "$PKG_NAME.sig" "$PKG_URL.sig"
echo "$PKG_SHA256  $PKG_NAME" | sha256sum -c -

# pacman verifies the detached .sig against the official Arch keyring.
pacman -U --noconfirm "$PKG_NAME"

version="$(/usr/lib/qt6/bin/qsb --version 2>/dev/null | head -n1 || true)"
if [ "$version" != "qsb 6.12.0" ]; then
  echo "error: expected 'qsb 6.12.0' after installing the pinned package, got '${version:-unknown}'." >&2
  exit 1
fi
echo "installed pinned $PKG_NAME ($version)"
