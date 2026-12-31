#!/usr/bin/env bash
# Download the libraw source that the precompiled NIFs are built from, and
# print its path. Usage: export LIBRAW_SRC="$(scripts/fetch_libraw.sh)"
set -euo pipefail

VERSION=0.22.3
SHA256=789f3c33466210a1a0907f747a97c715d21bbf4af712f257fcbbd90111b227e4

root="$(cd "$(dirname "$0")/.." && pwd)"
dest="$root/tmp/LibRaw-$VERSION"

if [ ! -d "$dest" ]; then
  mkdir -p "$root/tmp"
  archive="$root/tmp/LibRaw-$VERSION.tar.gz"
  curl -fsSL --retry 3 -o "$archive" "https://www.libraw.org/data/LibRaw-$VERSION.tar.gz"
  if command -v sha256sum >/dev/null; then sum=$(sha256sum "$archive"); else sum=$(shasum -a 256 "$archive"); fi
  if [ "${sum%% *}" != "$SHA256" ]; then
    echo "checksum mismatch for $archive" >&2
    exit 1
  fi
  tar -xzf "$archive" -C "$root/tmp"
fi

# Cargo on Windows needs C:/..., not Git Bash's /c/...
if command -v cygpath >/dev/null; then cygpath -m "$dest"; else echo "$dest"; fi
