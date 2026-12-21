#!/usr/bin/env bash
# Provide the native archives for this platform, built once per version set.
#
# The key hashes everything that decides the archives' bytes: the Rust and Go manifests, lock files,
# toolchain pins and sources, this script, the compilers' own versions and cargo's profile. Archives live in
# native/_prebuilt/<key>-<os>-<arch>/, outside _build, so `dune clean` never drops them; the three most
# recent keys stay, so switching branches does not rebuild. A missing key is fetched from the release
# asset `native-<key>-<os>-<arch>.tar.gz` when one exists and its `.sha256` asset matches, and built
# otherwise. Called by dune with the target paths to copy into; prints nothing on the fast path.
# `ensure.sh --key` prints the key of the current sources and toolchains and builds nothing; asking
# the pinned folders for their versions may make rustup or Go install the pinned toolchains first,
# so the key names the toolchains a build would use.
# `ensure.sh --asset` prints the release asset's name (without .tar.gz), which is also its folder
# under _prebuilt/ after "native-".
# `ensure.sh --fetch` only fetches a published key's archives, building nothing: CI runs it with a
# token, then builds in a step without one.
# Dune re-runs this script when the sources change. After a system compiler or SDK update (a new Xcode,
# a distribution upgrade), run `dune clean` once, so the new toolchain's key is computed.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
# dune runs a copy of this script inside its build folder (_build, or _build-release for release
# archives; sandboxed or not); the archives belong to the source tree, where this script lives at
# native/ensure.sh.
# (Cut at the last /_build: a checkout may itself sit under a folder named like one.)
case "$here" in */_build/* | */_build-*/*) here="${here%/_build*}/native" ;; esac
# Architectures by the names releases use (Go's): arm64 and amd64, whatever uname calls them.
os="$(uname -s | tr '[:upper:]' '[:lower:]')"
case "$(uname -m)" in aarch64 | arm64) arch=arm64 ;; x86_64 | amd64) arch=amd64 ;; *) arch="$(uname -m)" ;; esac
# Consumer binaries run on macOS 13 and later; the archives' C parts (libwebp, mozjpeg, ...) are built
# for it, not for the build machine's version.
[ "$os" = darwin ] && export MACOSX_DEPLOYMENT_TARGET=13.0
# Cargo's profile (rust/Cargo.toml): `quick` for development and CI, `release` (whole-program LTO)
# for the binaries lfm ships; release/build.sh and the release workflow set LFM_NATIVE_PROFILE.
profile="${LFM_NATIVE_PROFILE:-quick}"
case "$profile" in quick | release) ;; *) echo "lfm native: LFM_NATIVE_PROFILE is quick or release, not $profile" >&2; exit 2 ;; esac
if command -v sha256sum >/dev/null 2>&1; then sha=(sha256sum); else sha=(shasum -a 256); fi
key="$( (cd "$here" && find ensure.sh ../lib/base/lfm_fs_platform.c rust/clippy.toml rust/Cargo.toml rust/Cargo.lock rust/rust-toolchain.toml rust/build.rs rust/src rust/vendor rust/assets go -type f ! -name '*_test.go' ! -name tests.rs 2>/dev/null \
          | LC_ALL=C sort | xargs "${sha[@]}";
        echo "$os-$arch"
        echo "$profile"
        # In their own folders, where the pins (rust-toolchain.toml, go.mod) choose the version.
        (cd "$here/rust" && rustc -V 2>/dev/null) || true
        (cd "$here/go" && go version 2>/dev/null) || true
        # The C parts of the archives (libwebp, mozjpeg and so on) are built by the system compiler
        # against its libc or SDK: an archive from another distribution may need symbols this one
        # lacks. (No quote characters in these comments: bash 3.2 misreads them in a substitution.)
        cc --version 2>/dev/null | head -n 1 || true
        # On x86 the SIMD code of mozjpeg is assembled by NASM, and left out without it (rust/build.rs
        # then stops the build): the assembler decides the bytes as the compilers do.
        if [ "$arch" = amd64 ]; then nasm -v 2>/dev/null || echo no-nasm; fi
        if [ "$os" = darwin ]; then xcrun --show-sdk-version 2>/dev/null || true
        else ldd --version 2>&1 | head -n 1 || true; fi) | "${sha[@]}" | cut -c1-16)"
if [ "${1:-}" = --key ]; then echo "$key"; exit 0; fi
if [ "${1:-}" = --asset ]; then echo "native-$key-$os-$arch"; exit 0; fi
fetch_only=false
if [ "${1:-}" = --fetch ]; then fetch_only=true; shift; fi
dir="$here/_prebuilt/$key-$os-$arch"
if [ ! -f "$dir/.complete" ]; then
  mkdir -p "$here/_prebuilt"
  # A folder of its own: two builds at once never touch each other's work.
  tmp="$(mktemp -d "$dir.XXXXXX")"
  trap 'rm -rf "$tmp"' EXIT
  asset="native-$key-$os-$arch.tar.gz"
  fetched=false
  # From lfm's own repository only, whatever the checkout's remote. The .sha256 catches a broken
  # download; the build attestation, made by lfm's CI when it built the archive, proves where it came
  # from (only the workflow that publishes them is trusted). Without both they are built here.
  repo=Anonyfox/lfm
  if command -v gh >/dev/null 2>&1 \
     && gh release download "native-$key" --repo "$repo" --pattern "$asset" --pattern "$asset.sha256" \
          --dir "$tmp" --clobber >/dev/null 2>&1; then
    if [ -f "$tmp/$asset.sha256" ] \
       && [ "$(cd "$tmp" && "${sha[@]}" "$asset" | cut -d' ' -f1)" = "$(cut -d' ' -f1 < "$tmp/$asset.sha256")" ] \
       && gh attestation verify "$tmp/$asset" --repo "$repo" \
            --signer-workflow "$repo/.github/workflows/ci.yml" >/dev/null 2>&1 \
       && tar -xzf "$tmp/$asset" -C "$tmp" && [ -f "$tmp/liblfm_rs.a" ] && [ -f "$tmp/liblfm_go.a" ]; then
      fetched=true
    fi
    rm -f "$tmp/$asset" "$tmp/$asset.sha256"
  fi
  if [ "$fetched" = false ] && [ "$fetch_only" = true ]; then exit 0; fi
  if [ "$fetched" = false ]; then
    echo "lfm native: building archives for key $key ($os-$arch), once" >&2
    # Cargo's build folder per platform: a Linux build in a container never clobbers the macOS one.
    target="$here/_prebuilt/cargo-target-$os-$arch"
    # The C parts (QuickJS, the image codecs, libxml2) round as the Rust and OCaml parts do: no
    # product fused into a sum, which clang does within an expression by default and GCC across
    # them, so every platform computes the same bits (spec/design.md, same verdicts everywhere).
    export CFLAGS="-ffp-contract=off"
    # Check the library before producing an archive. The lint configuration
    # and the Fs platform layer are part of the attested archive key.
    # In cargo's build folder too, so a container's run keeps what it compiled for the next.
    (cd "$here/rust" && CARGO_TARGET_DIR="$target" cargo clippy --locked --quiet --no-deps -p lfm-native --lib)
    # The key goes into the archive: image caches key on it, so a new encoder never serves old output.
    (cd "$here/rust" && LFM_NATIVE_KEY="$key" CARGO_TARGET_DIR="$target" cargo build --profile "$profile" --locked --quiet)
    cp "$target/$profile/liblfm_native.a" "$tmp/liblfm_rs.a"
    # netgo and osusergo: Go's own resolver and user lookup, so a static binary needs no libc NSS.
    # esbuild exposes its filesystem internally. Bind it in a temporary
    # vendor tree, never changing the Go cache or the checkout.
    cp -R "$here/go" "$tmp/go"
    (cd "$tmp/go" && go mod vendor && go run -mod=vendor ./bindfs &&
      CGO_ENABLED=1 go build -mod=vendor -buildmode=c-archive -trimpath -tags netgo,osusergo -ldflags="-s -w" -o "$tmp/liblfm_go.a" .)
    rm -rf "$tmp/go"
    rm -f "$tmp/liblfm_go.h"
  fi
  touch "$tmp/.complete"
  # Publishing holds a lock (mkdir is atomic): under it, a folder without .complete is a crashed
  # run's leftover that nobody reads, and a complete one published meanwhile is kept as it is.
  lock="$dir.lock"
  # Another build holds it for one rename at most. Only a build killed in that instant (SIGKILL;
  # anything else runs the trap) leaves it behind, so a lock older than 15 minutes is reported, never
  # taken over: no two builds can then both think they hold it.
  waited=0
  until mkdir "$lock" 2>/dev/null; do
    if [ -n "$(find "$lock" -maxdepth 0 -mmin +15 2>/dev/null)" ]; then
      echo "lfm native: $lock is left from a killed build; remove it (rmdir) and run again" >&2; exit 1
    fi
    [ "$waited" -eq 25 ] && echo "lfm native: waiting for $lock (another build publishing)" >&2
    sleep 0.2; waited=$((waited + 1))
  done
  trap 'rm -rf "$tmp"; rmdir "$lock" 2>/dev/null || true' EXIT
  if [ ! -f "$dir/.complete" ]; then rm -rf "$dir"; mv "$tmp" "$dir"; fi
  rmdir "$lock"
  trap - EXIT
  rm -rf "$tmp"
  # Keep the three most recently used keys of this platform (cargo's folder is not a key).
  keys=()
  for k in "$here"/_prebuilt/*-"$os-$arch"; do
    case "$k" in */cargo-target-*) ;; *) [ -d "$k" ] && keys+=("$k") ;; esac
  done
  # A key with three or more newer ones goes; decided for all before any is removed.
  stale=()
  # ${a[@]+…}: macOS bash 3.2 calls an empty array unbound under set -u.
  for k in ${keys[@]+"${keys[@]}"}; do
    newer=0
    for o in "${keys[@]}"; do if [ "$o" -nt "$k" ]; then newer=$((newer + 1)); fi; done
    if [ "$newer" -ge 3 ]; then stale+=("$k"); fi
  done
  for k in ${stale[@]+"${stale[@]}"}; do rm -rf "$k"; done
fi
# Marked as used, so pruning keeps the keys in use rather than the newest built.
touch "$dir"
for t in "$@"; do cp "$dir/$(basename "$t")" "$t"; done
