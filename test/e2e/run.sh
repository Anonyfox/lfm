#!/bin/bash
# Runs every case in this folder against the binary given; each case is a function of its own.
set -u
LFM=$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")
HERE=$(cd "$(dirname "$0")" && pwd -P)
# The installer as the repository has it (dune passes it; run by hand, the one two folders up).
INSTALLER=$(cd "$(dirname "${LFM_INSTALLER:-$HERE/../../install.sh}")" && pwd -P)/install.sh
failed=0
for t in "$HERE"/case_*.sh; do
  work=$(mktemp -d)
  # Hermetic: no home, state or cache of the machine, and no harness around it.
  if ! env -i PATH=/usr/bin:/bin HOME="$work/home" XDG_STATE_HOME="$work/state" XDG_CACHE_HOME="$work/cache" \
       LFM="$LFM" INSTALLER="$INSTALLER" WORK="$work" bash "$t" >"$work/log" 2>&1; then
    echo "FAIL $(basename "$t")"; cat "$work/log"; failed=1
  fi
  rm -rf "$work"
done
exit $failed
