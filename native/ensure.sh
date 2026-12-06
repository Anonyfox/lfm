#!/usr/bin/env bash
# Provide the native archives for this platform, built once per version set.
#
# The key is a hash of everything that decides the archives' bytes: the Rust and Go manifests, lock files
# and sources, and this script. Archives live in native/_prebuilt/<key>/, outside _build, so `dune clean`
# never drops them. A missing key is fetched from the release asset `native-<key>-<os>-<arch>.tar.gz`
# when one exists, and built otherwise; older keys are deleted. Called by dune with the target paths to
# copy into; prints nothing on the fast path.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
# dune runs a copy of this script inside _build; the archives belong to the source tree.
case "$here" in */_build/default/*) here="${here%%/_build/default/*}/${here#*/_build/default/}" ;; esac
os="$(uname -s | tr '[:upper:]' '[:lower:]')"; arch="$(uname -m)"; [ "$arch" = aarch64 ] && arch=arm64
# Consumer binaries run on macOS 13 and later; the archives' C parts (libwebp, mozjpeg, ...) are built
# for it, not for the build machine's version.
[ "$os" = darwin ] && export MACOSX_DEPLOYMENT_TARGET=13.0
key="$( (cd "$here" && find ensure.sh rust/Cargo.toml rust/Cargo.lock rust/src go -type f 2>/dev/null | LC_ALL=C sort | xargs shasum -a 256; echo "$os-$arch") | shasum -a 256 | cut -c1-16)"
dir="$here/_prebuilt/$key-$os-$arch"
if [ ! -f "$dir/.complete" ]; then
  mkdir -p "$here/_prebuilt"
  asset="native-$key-$os-$arch.tar.gz"
  if command -v gh >/dev/null 2>&1 && gh release download "native-$key" --pattern "$asset" --dir "$here/_prebuilt" --clobber >/dev/null 2>&1; then
    mkdir -p "$dir" && tar -xzf "$here/_prebuilt/$asset" -C "$dir" && rm -f "$here/_prebuilt/$asset"
  else
    echo "lfm native: building archives for key $key ($os-$arch), once" >&2
    tmp="$dir.tmp"; rm -rf "$tmp"; mkdir -p "$tmp"
    (cd "$here/rust" && CARGO_TARGET_DIR="$here/_prebuilt/cargo-target" cargo build --release --quiet)
    cp "$here/_prebuilt/cargo-target/release/liblfm_native.a" "$tmp/liblfm_rs.a"
    (cd "$here/go" && CGO_ENABLED=1 go build -buildmode=c-archive -trimpath -ldflags="-s -w" -o "$tmp/liblfm_go.a" .)
    rm -f "$tmp/liblfm_go.h"
    rm -rf "$dir"; mv "$tmp" "$dir"
  fi
  touch "$dir/.complete"
  # Keep only the current key per platform.
  for old in "$here"/_prebuilt/*-"$os-$arch"; do [ "$old" != "$dir" ] && rm -rf "$old"; done
fi
for t in "$@"; do cp "$dir/$(basename "$t")" "$t"; done
