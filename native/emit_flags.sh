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
    if [ "$os" = Linux ] && [ "${2:-}" = release ]; then
      echo '(-ccopt -static)'
    else
      echo '()'
    fi ;;
  *)
    case "$os" in
      Darwin) echo '(-framework CoreFoundation -framework Security -lresolv)' ;;
      *)      echo '(-lpthread -ldl -lm -lresolv)' ;;
    esac ;;
esac
