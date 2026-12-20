#!/usr/bin/env bash
# Publish what release/build.sh and native/ensure.sh made, as GitHub release assets:
#
#   release/publish.sh binaries <tag>       the four dist/lfm_<os>_<arch>.tar.gz and their
#                                           checksums.txt to the draft release <tag>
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
    # The archives are named without their version (installers fetch releases/latest/download/…), so
    # the checkout must be the tag's: release/build.sh made each binary report this version.
    v="$(sed -n 's/^let current = "\(.*\)"$/\1/p' "$root/lib/cli/version.ml")"
    [ "v$v" = "$tag" ] || die "the checkout is version $v, not $tag"
    archives=(lfm_darwin_amd64.tar.gz lfm_darwin_arm64.tar.gz lfm_linux_amd64.tar.gz lfm_linux_arm64.tar.gz)
    files=()
    for n in "${archives[@]}"; do
      [ -f "$root/dist/$n" ] || die "dist/$n is missing; run release/build.sh on each platform first"
      files+=("$root/dist/$n")
    done
    # One checksums.txt in sha256sum's format, as Go lfm's releases had: install.sh, the Homebrew
    # cask and other installers read it.
    (cd "$root/dist" && "${sha[@]}" "${archives[@]}" > checksums.txt)
    # The notes are the version's CHANGELOG section, without its heading.
    notes="$(awk -v v="${tag#v}" '/^## / { if (on) exit; on = index($0, "## " v " (") == 1; next } on' \
               "$root/CHANGELOG.md")"
    # The tag goes on the commit the binaries were built from (the checkout), not the default branch.
    gh release view "$tag" >/dev/null 2>&1 \
      || gh release create "$tag" --draft --title "$tag" --notes "$notes" \
           --target "$(git -C "$root" rev-parse HEAD)" \
      || gh release view "$tag" >/dev/null
    # Assets of a release people can already download are never replaced: only a draft takes them.
    draft="$(gh release view "$tag" --json isDraft --jq .isDraft)"
    [ "$draft" = true ] || die "$tag is published already; release new binaries under a new tag"
    gh release upload "$tag" --clobber "${files[@]}" "$root/dist/checksums.txt"
    ;;
  native-pack)
    # The archives of the current sources and toolchains (built if missing), packed with their
    # .sha256 into <dir>. Needs no token: in CI this runs before any credential is around.
    out="${2:-}"; [ -n "$out" ] || die "usage: release/publish.sh native-pack <dir>"
    bash "$root/native/ensure.sh"
    # One name, from ensure.sh: the same the workflow checks and ensure.sh fetches.
    name="$(bash "$root/native/ensure.sh" --asset)"
    dir="$root/native/_prebuilt/${name#native-}"
    [ -f "$dir/.complete" ] || die "no complete archives at $dir"
    asset="$name.tar.gz"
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
