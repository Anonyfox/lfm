#!/bin/sh
# Prints green=true when a completed CI run (ci.yml) on exactly the given commit succeeded with every
# job; green=false otherwise. publish-native may be skipped: it runs for pushes only.
set -eu
sha=${1:?usage: ci-green.sh <commit sha>}
repo=${GITHUB_REPOSITORY:?}
for run in $(gh run list -R "$repo" --workflow ci.yml --commit "$sha" --status success --json databaseId -q '.[].databaseId'); do
	if [ "$(gh run view "$run" -R "$repo" --json headSha,jobs -q "(.headSha == \"$sha\") and (.jobs | length > 0) and all(.jobs[]; .conclusion == \"success\" or (.name == \"publish-native\" and .conclusion == \"skipped\"))")" = true ]; then
		echo "CI run $run passed on $sha" >&2
		echo green=true
		exit 0
	fi
done
echo "no fully green CI run on $sha" >&2
echo green=false
