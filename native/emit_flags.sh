#!/usr/bin/env bash
# Link flags as dune sexps (rewrite/design.md, section 10).
#   emit_flags.sh           the system libraries the native archives need
#   emit_flags.sh exe PROF  the executable's flags: release builds on Linux link fully static (glibc;
#                           release/linux.Dockerfile says why not musl), so the binary runs on any
#                           Linux; macOS links only libSystem and system frameworks, which every Mac
#                           has.
set -euo pipefail
os="$(uname -s)"
case "${1:-}" in
  exe)
    # macOS releases run on macOS 13 and later, like the archives (ensure.sh), not only on the build
    # machine's version. The OCaml runtime must be built for it too: release/build.sh checks.
    if [ "$os" = Darwin ] && [ "${2:-}" = release ]; then
      echo '(-ccopt -mmacosx-version-min=13.0)'
    elif [ "$os" = Linux ] && [ "${2:-}" = release ]; then
      echo '(-ccopt -static)'
    else
      echo '()'
    fi ;;
  *)
    case "$os" in
      # libSystem, always linked, has all the archives call: a framework linked beside it would be
      # loaded on every start for nothing (CoreFoundation alone costs 0.65 ms).
      Darwin) echo '(-Wl,-dead_strip)' ;;
      *)      echo '(-lpthread -ldl -lm -lresolv)' ;;
    esac ;;
esac
