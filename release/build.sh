#!/usr/bin/env bash
# Release binaries of lfm, each as dist/lfm_<os>_<arch>.tar.gz, verified before it is written (the
# names Go lfm's releases used, so installers and links to releases/latest/download keep working):
#
#   release/build.sh                 this Mac's binary, and Linux for this machine's architecture
#   release/build.sh darwin linux-arm64 linux-amd64
#
# macOS builds natively and may link only libSystem and system frameworks. Linux builds in Docker on
# Debian and must be fully static; each Linux binary is then run on a plain Debian and on Alpine
# (no glibc at all), where it creates and compiles a page with every engine. Publishing is
# release/publish.sh, which also writes checksums.txt.
#
# LFM_NATIVE_CACHE=<folder> (CI) seeds the Linux build's native archives from that folder and leaves
# the ones it used there, so a cache can keep them between runs; cargo's build folder stays out.
set -euo pipefail
# The native archives with whole-program optimisation (native/ensure.sh): what users run.
export LFM_NATIVE_PROFILE=release
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
dist="$root/dist"
mkdir -p "$dist"
host_arch="$(uname -m)"; [ "$host_arch" = aarch64 ] && host_arch=arm64; [ "$host_arch" = x86_64 ] && host_arch=amd64

say() { printf '%s\n' "$*" >&2; }
die() { say "release: $*"; exit 1; }

# Temporary files and folders, removed however the script ends.
cleanup=()
trap 'rm -rf ${cleanup[@]+"${cleanup[@]}"}' EXIT

# One line of output, or the release dies with [why]: under pipefail a failed command inside $( )
# would otherwise end the script through set -e before any message.
capture() { # <why> <command…>
  local why="$1" out; shift
  if ! out="$("$@")" || [ -z "$out" ]; then die "$why"; fi
  printf '%s' "$out"
}

minos_of() { # <binary>: the macOS version it needs at least
  otool -l "$1" | awk '/LC_BUILD_VERSION/ {b=1} b && $1 == "minos" {print $2; exit}'
}

version_of() { # <binary>: the version it reports
  "$1" version --json | sed -n 's/.*"version":"\([^"]*\)".*/\1/p'
}

# The version the sources say (lib/cli/version.ml): every binary must report it, so an archive
# never carries a binary from other sources.
source_version="$(sed -n 's/^let current = "\(.*\)"$/\1/p' "$root/lib/cli/version.ml")"
[ -n "$source_version" ] || die "lib/cli/version.ml names no version"

# dist/<name>.tar.gz holding lfm, its LICENSE and THIRD_PARTY_NOTICES.txt (which the binary also
# prints with lfm version --licenses). Reproducible: owner, group and time are fixed, and gzip records no name or time.
pack() { # <binary> <name>
  local stage; stage="$(mktemp -d)"; cleanup+=("$stage")
  cp "$1" "$stage/lfm"
  cp "$root/LICENSE" "$root/THIRD_PARTY_NOTICES.txt" "$stage/"
  chmod 755 "$stage/lfm"
  chmod 644 "$stage/LICENSE" "$stage/THIRD_PARTY_NOTICES.txt"
  touch -t 198001010000 "$stage/lfm" "$stage/LICENSE" "$stage/THIRD_PARTY_NOTICES.txt"
  # bsdtar (macOS) would add each file's extended attributes as another entry (._lfm): none, so the
  # archive holds exactly these files and stays reproducible.
  local owner=(--uid 0 --gid 0 --uname root --gname root --no-xattrs --no-mac-metadata)
  if tar --version 2>/dev/null | grep GNU >/dev/null; then owner=(--owner=0 --group=0 --numeric-owner); fi
  COPYFILE_DISABLE=1 tar -cf - "${owner[@]}" -C "$stage" lfm LICENSE THIRD_PARTY_NOTICES.txt | gzip -n -9 > "$dist/$2.tar.gz"
  say "release: dist/$2.tar.gz"
}

darwin() {
  [ "$(uname -s)" = Darwin ] || die "darwin builds on a Mac"
  # A build folder of its own: the development build in _build stays as it is. Everything compiled
  # now targets macOS 13; a linked object built for a newer macOS (an OCaml switch built without
  # MACOSX_DEPLOYMENT_TARGET=13.0) would call what macOS 13 lacks, so it fails the release.
  # Linked afresh every time: the check below reads the linker's warnings, which a cached binary
  # would not print.
  rm -f "$root/_build-release/default/bin/main.exe"
  local log
  log="$(cd "$root" && MACOSX_DEPLOYMENT_TARGET=13.0 opam exec -- dune build --profile release \
           --build-dir _build-release bin/main.exe 2>&1)" || { say "$log"; die "the macOS build failed"; }
  if printf '%s' "$log" | grep 'was built for newer' >/dev/null; then
    say "$log"
    die "objects above were built for a newer macOS than 13.0: build the OCaml switch with MACOSX_DEPLOYMENT_TARGET=13.0"
  fi
  local bin="$root/_build-release/default/bin/main.exe"
  # Only libSystem and system frameworks, which every Mac has.
  local extra
  extra="$(otool -L "$bin" | tail -n +2 | awk '{print $1}' \
           | grep -v -e '^/usr/lib/libSystem' -e '^/System/Library/Frameworks/' -e '^/usr/lib/libresolv' || true)"
  [ -z "$extra" ] || die "the macOS binary links more than the system: $extra"
  # It must start on macOS 13, whatever this machine runs.
  local minos
  minos="$(capture "otool could not read the macOS binary's minimum version" minos_of "$bin")"
  [ "$minos" = 13.0 ] || die "the macOS binary needs macOS $minos, not 13.0"
  local version
  version="$(capture "the macOS binary did not report its version" version_of "$bin")"
  [ "$version" = "$source_version" ] || die "the macOS binary says $version, the sources $source_version"
  # Stripped, as the Linux binary is: the symbol table only names functions for a debugger (a fifth
  # of the file), while OCaml's backtraces read its own tables.
  local out="$dist/.lfm-darwin-$host_arch"
  rm -f "$out"; cleanup+=("$out")
  strip -o "$out" "$bin" || die "strip failed on the macOS binary"
  # Signed ad hoc ("-": no Apple identity, valid on every Mac): Apple silicon runs nothing unsigned, and
  # the linker signs what it builds for arm64 but not for x86_64.
  codesign --force --sign - --identifier lfm "$out" 2>/dev/null || die "codesign failed on the macOS binary"
  codesign -v "$out" || die "the stripped macOS binary is not signed"
  pack "$out" "lfm_darwin_$host_arch"
}

linux() { # <arm64|amd64>
  local arch="$1" image="lfm-release-linux-$1"
  # The image is built from lfm.opam, the toolchain pins and the Dockerfile only.
  (cd "$root" && tar -cf - lfm.opam native/rust/rust-toolchain.toml native/go/go.mod release/linux.Dockerfile) \
    | docker build --quiet --platform "linux/$arch" -t "$image" -f release/linux.Dockerfile - >/dev/null
  local bin="$dist/.lfm-linux-$arch" volume="lfm-native-glibc-linux-$arch"
  rm -f "$bin"; cleanup+=("$bin")
  # Copied in as the container's user, so the build owns what it finds.
  if [ -n "${LFM_NATIVE_CACHE:-}" ] && [ -d "$LFM_NATIVE_CACHE" ]; then
    docker run --rm --platform "linux/$arch" --entrypoint cp -v "$volume:/work/native/_prebuilt" \
      -v "$LFM_NATIVE_CACHE:/cache:ro" "$image" -R /cache/. /work/native/_prebuilt/
  fi
  # The binary leaves the container on stdout (build output goes to stderr): no bind mount to write
  # into, so the container's user never needs the host's ownership.
  docker run --rm --platform "linux/$arch" -e LFM_NATIVE_PROFILE \
    -v "$volume:/work/native/_prebuilt" \
    -v "$root:/src:ro" "$image" bash -euo pipefail -c '
      # Sources only, named one by one: no build folder a local cargo or editor left in the tree.
      tar -C /src -cf - dune-project dune lfm.opam SKILL.md THIRD_PARTY_NOTICES.txt bin lib vendor \
          native/dune native/ensure.sh native/emit_flags.sh \
          native/rust/Cargo.toml native/rust/Cargo.lock native/rust/rust-toolchain.toml native/rust/build.rs \
          native/rust/clippy.toml \
          native/rust/src native/rust/vendor native/rust/assets native/go | tar -xf -
      opam exec -- dune build --profile release bin/main.exe >&2
      bin=_build/default/bin/main.exe
      # Captured first: with pipefail, grep -q closing the pipe early could fail readelf.
      dynamic="$(readelf -d "$bin" 2>/dev/null | grep NEEDED || true)"
      if [ -n "$dynamic" ]; then
        echo "release: the Linux binary is not static: $dynamic" >&2; exit 1
      fi
      strip -o /tmp/lfm-bin "$bin" && cat /tmp/lfm-bin' > "$bin"
  chmod 755 "$bin"
  # The complete archives (not cargo's folder) copied out as this user (past the image's opam
  # entrypoint, which only its own user can run); nothing in the folder is removed, so a mistyped
  # folder loses nothing.
  if [ -n "${LFM_NATIVE_CACHE:-}" ]; then
    mkdir -p "$LFM_NATIVE_CACHE"
    docker run --rm --platform "linux/$arch" --entrypoint sh --user "$(id -u):$(id -g)" \
      -v "$volume:/p:ro" -v "$LFM_NATIVE_CACHE:/cache" "$image" -euc '
        for d in /p/*-linux-*; do
          case "$d" in */cargo-target-*) ;; *) if [ -f "$d/.complete" ]; then cp -R "$d" /cache/; fi ;; esac
        done'
  fi
  # The static binary on distributions with nothing installed, glibc and musl: a page created and
  # compiled on each.
  local version="" distro v
  for distro in \
      debian:stable-slim@sha256:a64d9dbf633e2a2503afac76be521dc25d9b5765150b30d31a3914d4ae969cab \
      alpine:3.22@sha256:49340b346798875b5592e5d420241f2f9cfba5f47e62ebb1446a1b34734e898f; do
    v="$(capture "the Linux $arch binary did not run on $distro" \
         docker run --rm --platform "linux/$arch" -v "$dist:/d:ro" "$distro" sh -euc '
           cp /d/.lfm-linux-'"$arch"' /usr/local/bin/lfm
           mkdir /p && cd /p && lfm init >/dev/null && lfm compile >/dev/null
           lfm version --json | sed -n '"'"'s/.*"version":"\([^"]*\)".*/\1/p'"'"'')"
    version="$v"
  done
  [ "$version" = "$source_version" ] || die "the Linux $arch binary says $version, the sources $source_version"
  pack "$bin" "lfm_linux_$arch"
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
