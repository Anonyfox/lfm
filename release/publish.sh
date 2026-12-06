#!/usr/bin/env bash
# Publish what release/build.sh and native/ensure.sh made, as GitHub release assets with a .sha256
# beside each archive:
#
#   release/publish.sh binaries <tag>   dist/lfm-*.tar.gz(.sha256) to the draft release <tag>
#   release/publish.sh native           this platform's native archives to the release native-<key>,
#                                       which ensure.sh fetches (and verifies) instead of building
#
# Both need gh, signed in with permission to create releases.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
if command -v sha256sum >/dev/null 2>&1; then sha=(sha256sum); else sha=(shasum -a 256); fi
die() { printf 'publish: %s\n' "$*" >&2; exit 1; }

case "${1:-}" in
  binaries)
    tag="${2:-}"; [ -n "$tag" ] || die "usage: release/publish.sh binaries <tag>"
    shopt -s nullglob
    files=("$root"/dist/lfm-*.tar.gz)
    [ ${#files[@]} -gt 0 ] || die "dist/ has no archives; run release/build.sh first"
    for f in "${files[@]}"; do
      [ -f "$f.sha256" ] || die "$(basename "$f") has no .sha256"
      (cd "$root/dist" && "${sha[@]}" -c "$(basename "$f").sha256" >/dev/null) || die "$(basename "$f") does not match its .sha256"
    done
    # Platforms publish in parallel: a create that lost the race finds the release made by another.
    gh release view "$tag" >/dev/null 2>&1 || gh release create "$tag" --draft --title "$tag" --notes "" \
      || gh release view "$tag" >/dev/null
    gh release upload "$tag" --clobber "${files[@]}" "${files[@]/%/.sha256}"
    ;;
  native)
    # The key of the current sources and toolchains, as ensure.sh computes it; built if missing.
    os="$(uname -s | tr '[:upper:]' '[:lower:]')"; arch="$(uname -m)"; [ "$arch" = aarch64 ] && arch=arm64
    (cd "$root" && opam exec -- dune build lib/native/liblfm_rs.a lib/native/liblfm_go.a)
    key="$(bash "$root/native/ensure.sh" --key)"
    dir="$root/native/_prebuilt/$key-$os-$arch"
    [ -f "$dir/.complete" ] || die "no complete archives for key $key ($os-$arch)"
    asset="native-$key-$os-$arch.tar.gz"
    # Published once per key: an existing asset is the same archive.
    if gh release view "native-$key" --json assets --jq '.assets[].name' 2>/dev/null | grep -qx "$asset"; then
      echo "publish: $asset is already published"; exit 0
    fi
    stage="$(mktemp -d)"; trap 'rm -rf "$stage"' EXIT
    tar -czf "$stage/$asset" -C "$dir" liblfm_rs.a liblfm_go.a
    (cd "$stage" && "${sha[@]}" "$asset" > "$asset.sha256")
    gh release view "native-$key" >/dev/null 2>&1 \
      || gh release create "native-$key" --prerelease --title "native archives $key" \
           --notes "Prebuilt native archives for native/ensure.sh; not a release of lfm."
    gh release upload "native-$key" --clobber "$stage/$asset" "$stage/$asset.sha256"
    ;;
  *) die "usage: release/publish.sh binaries <tag> | native" ;;
esac
