#!/bin/sh
# GitHub's description, website and topics, from CITATION.cff (abstract, url, keywords):
#
#   sh scripts/repo-meta.sh           set them (gh, signed in as an admin of the repository)
#   sh scripts/repo-meta.sh --check   exit 1 naming what differs; the release gate runs this
set -eu
repo="${GITHUB_REPOSITORY:-Anonyfox/lfm}"
cff="$(dirname "$0")/../CITATION.cff"
field() { sed -n "s/^$1: \"\(.*\)\"\$/\1/p" "$cff"; }
description="$(field abstract)"
homepage="$(field url)"
topics="$(awk '/^keywords:/ { on = 1; next } /^[^ ]/ { on = 0 } on { print $2 }' "$cff" | sort)"
if [ -z "$description" ] || [ -z "$homepage" ] || [ -z "$topics" ]; then
  echo "repo-meta: CITATION.cff lacks an abstract, url or keywords" >&2
  exit 1
fi

if [ "${1:-}" = --check ]; then
  want="$(printf '%s\n%s\n%s' "$description" "$homepage" "$topics")"
  have="$(gh api "repos/$repo" --jq '.description, .homepage, (.topics | sort | .[])')"
  if [ "$want" = "$have" ]; then exit 0; fi
  printf 'repo-meta: GitHub says\n%s\n\nCITATION.cff says\n%s\n\nRun sh scripts/repo-meta.sh\n' \
    "$have" "$want" >&2
  exit 1
fi

gh api -X PATCH "repos/$repo" -f description="$description" -f homepage="$homepage" --silent
# Topics are single words: split on purpose.
# shellcheck disable=SC2086
set -- $topics
for t; do
  shift
  set -- "$@" -f "names[]=$t"
done
gh api -X PUT "repos/$repo/topics" "$@" --silent
