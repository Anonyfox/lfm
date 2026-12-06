#!/usr/bin/env bash
# Release binaries of lfm (the OCaml rewrite), each as dist/lfm-<version>-<os>-<arch>.tar.gz with a
# .sha256 beside it, verified before it is written:
#
#   release/build.sh                 this Mac's binary, and Linux for this machine's architecture
#   release/build.sh darwin linux-arm64 linux-amd64
#
# macOS builds natively and may link only libSystem and system frameworks. Linux builds in Docker on
# Debian and must be fully static; each Linux binary is then run on a plain Debian, where it
# creates and compiles a page with every engine. Publishing is release/publish.sh.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
dist="$root/dist"
mkdir -p "$dist"
if command -v sha256sum >/dev/null 2>&1; then sha=(sha256sum); else sha=(shasum -a 256); fi
host_arch="$(uname -m)"; [ "$host_arch" = aarch64 ] && host_arch=arm64; [ "$host_arch" = x86_64 ] && host_arch=amd64

say() { printf '%s\n' "$*" >&2; }
die() { say "release: $*"; exit 1; }

# dist/<name>.tar.gz holding one file, lfm, and dist/<name>.tar.gz.sha256 in sha256sum's format.
pack() { # <binary> <name>
  local stage; stage="$(mktemp -d)"
  cp "$1" "$stage/lfm"
  tar -czf "$dist/$2.tar.gz" -C "$stage" lfm
  rm -rf "$stage"
  (cd "$dist" && "${sha[@]}" "$2.tar.gz" > "$2.tar.gz.sha256")
  say "release: dist/$2.tar.gz"
}

darwin() {
  [ "$(uname -s)" = Darwin ] || die "darwin builds on a Mac"
  # A build folder of its own: the development build in _build stays as it is.
  (cd "$root" && opam exec -- dune build --profile release --build-dir _build-release bin/main.exe)
  local bin="$root/_build-release/default/bin/main.exe"
  # Only libSystem and system frameworks, which every Mac has.
  local extra
  extra="$(otool -L "$bin" | tail -n +2 | awk '{print $1}' \
           | grep -v -e '^/usr/lib/libSystem' -e '^/System/Library/Frameworks/' -e '^/usr/lib/libresolv' || true)"
  [ -z "$extra" ] || die "the macOS binary links more than the system: $extra"
  local version; version="$("$bin" version --json | sed -n 's/.*"version":"\([^"]*\)".*/\1/p')"
  pack "$bin" "lfm-$version-darwin-$host_arch"
}

linux() { # <arm64|amd64>
  local arch="$1" image="lfm-release-linux-$1"
  # The image is built from lfm.opam and the Dockerfile only.
  (cd "$root" && tar -cf - lfm.opam release/linux.Dockerfile) \
    | docker build --quiet --platform "linux/$arch" -t "$image" -f release/linux.Dockerfile - >/dev/null
  rm -f "$dist/.lfm-linux-$arch"
  docker run --rm --platform "linux/$arch" \
    -v "lfm-native-glibc-linux-$arch:/work/native/_prebuilt" \
    -v "$root:/src:ro" -v "$dist:/out" "$image" bash -euo pipefail -c '
      tar -C /src -cf - dune-project dune lfm.opam bin lib vendor \
          native/dune native/ensure.sh native/emit_flags.sh native/rust native/go | tar -xf -
      opam exec -- dune build --profile release bin/main.exe
      bin=_build/default/bin/main.exe
      if readelf -d "$bin" 2>/dev/null | grep -q NEEDED; then
        echo "release: the Linux binary is not static" >&2; readelf -d "$bin" >&2; exit 1
      fi
      # A stripped copy (dune leaves its outputs read-only, so strip writes a new file).
      strip -o /tmp/lfm-bin "$bin" && cp /tmp/lfm-bin /out/.lfm-linux-'"$arch"''
  local bin="$dist/.lfm-linux-$arch"
  # The static binary on distributions with nothing installed, glibc and musl: a page created and
  # compiled on each.
  local version="" image v
  for image in debian:stable-slim alpine:3.22; do
    v="$(docker run --rm --platform "linux/$arch" -v "$dist:/d:ro" "$image" sh -euc '
        cp /d/.lfm-linux-'"$arch"' /usr/local/bin/lfm
        mkdir /p && cd /p && lfm init >/dev/null && lfm compile >/dev/null
        lfm version --json' | sed -n 's/.*"version":"\([^"]*\)".*/\1/p')"
    [ -n "$v" ] || die "the Linux $arch binary did not run on $image"
    version="$v"
  done
  pack "$bin" "lfm-$version-linux-$arch"
  rm -f "$bin"
}

targets=("$@")
[ ${#targets[@]} -gt 0 ] || targets=(darwin "linux-$host_arch")
for t in "${targets[@]}"; do
  case "$t" in
    darwin) darwin ;;
    linux-arm64) linux arm64 ;;
    linux-amd64) linux amd64 ;;
    *) die "unknown target $t (darwin, linux-arm64, linux-amd64)" ;;
  esac
done
