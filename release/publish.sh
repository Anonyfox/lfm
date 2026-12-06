#!/usr/bin/env bash
# Publish what release/build.sh and native/ensure.sh made, as GitHub release assets with a .sha256
# beside each archive:
#
#   release/publish.sh binaries <tag>       this version's dist/lfm-*.tar.gz(.sha256) to the draft
#                                           release <tag>
#   release/publish.sh native-pack <dir>    this platform's native archives, packed with a .sha256
#   release/publish.sh native-upload <dir>  them to the release native-<key>, which ensure.sh fetches
#                                           (and verifies, with CI's build attestation) instead of
#                                           building
#
# binaries and native-upload need gh, signed in with permission to create releases; native-pack
# needs no credentials.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
if command -v sha256sum >/dev/null 2>&1; then sha=(sha256sum); else sha=(shasum -a 256); fi
die() { printf 'publish: %s\n' "$*" >&2; exit 1; }

case "${1:-}" in
  binaries)
    tag="${2:-}"; [ -n "$tag" ] || die "usage: release/publish.sh binaries <tag>"
    shopt -s nullglob
    # This version's archives only: dist/ may still hold earlier ones.
    files=("$root"/dist/lfm-"${tag#v}"-*.tar.gz)
    [ ${#files[@]} -gt 0 ] || die "dist/ has no archives; run release/build.sh first"
    for f in "${files[@]}"; do
      [ -f "$f.sha256" ] || die "$(basename "$f") has no .sha256"
      (cd "$root/dist" && "${sha[@]}" -c "$(basename "$f").sha256" >/dev/null) || die "$(basename "$f") does not match its .sha256"
    done
    # Platforms publish in parallel: a create that lost the race finds the release made by another.
    # The tag goes on the commit the binaries were built from, not the default branch.
    gh release view "$tag" >/dev/null 2>&1 \
      || gh release create "$tag" --draft --title "$tag" --notes "" \
           --target "${GITHUB_SHA:-$(git -C "$root" rev-parse HEAD)}" \
      || gh release view "$tag" >/dev/null
    # Assets of a release people can already download are never replaced: only a draft takes them.
    draft="$(gh release view "$tag" --json isDraft --jq .isDraft)"
    [ "$draft" = true ] || die "$tag is published already; release new binaries under a new tag"
    gh release upload "$tag" --clobber "${files[@]}" "${files[@]/%/.sha256}"
    ;;
  native-pack)
    # The archives of the current sources and toolchains (built if missing), packed with their
    # .sha256 into <dir>. Needs no token: in CI this runs before any credential is around.
    out="${2:-}"; [ -n "$out" ] || die "usage: release/publish.sh native-pack <dir>"
    os="$(uname -s | tr '[:upper:]' '[:lower:]')"; arch="$(uname -m)"; [ "$arch" = aarch64 ] && arch=arm64
    scratch="$(mktemp -d)"; trap 'rm -rf "$scratch"' EXIT
    bash "$root/native/ensure.sh" "$scratch/liblfm_rs.a" "$scratch/liblfm_go.a"
    key="$(bash "$root/native/ensure.sh" --key)"
    dir="$root/native/_prebuilt/$key-$os-$arch"
    [ -f "$dir/.complete" ] || die "no complete archives for key $key ($os-$arch)"
    asset="native-$key-$os-$arch.tar.gz"
    mkdir -p "$out"
    tar -czf "$out/$asset" -C "$dir" liblfm_rs.a liblfm_go.a
    (cd "$out" && "${sha[@]}" "$asset" > "$asset.sha256")
    echo "$out/$asset"
    ;;
  native-upload)
    # What native-pack made, to the release native-<key>, once per key.
    out="${2:-}"; [ -n "$out" ] || die "usage: release/publish.sh native-upload <dir>"
    shopt -s nullglob
    for archive in "$out"/native-*.tar.gz; do
      asset="$(basename "$archive")"
      key="${asset#native-}"; key="${key%%-*}"
      # The names are captured first: grep closing the pipe early could fail it under pipefail.
      names="$(gh release view "native-$key" --json assets --jq '.assets[].name' 2>/dev/null || true)"
      if printf '%s\n' "$names" | grep -x "$asset" >/dev/null; then
        echo "publish: $asset is already published"; continue
      fi
      # Parallel runs may race to create it: the loser finds the winner's.
      gh release view "native-$key" >/dev/null 2>&1 \
        || gh release create "native-$key" --prerelease --title "native archives $key" \
             --target "${GITHUB_SHA:-$(git -C "$root" rev-parse HEAD)}" \
             --notes "Prebuilt native archives for native/ensure.sh; not a release of lfm." \
        || gh release view "native-$key" >/dev/null
      gh release upload "native-$key" --clobber "$archive" "$archive.sha256"
    done
    ;;
  *) die "usage: release/publish.sh binaries <tag> | native-pack <dir> | native-upload <dir>" ;;
esac
