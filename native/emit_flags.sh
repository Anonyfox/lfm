#!/usr/bin/env bash
# The system libraries the native archives need, as a dune sexp. Linux binaries are static (musl) in
# release builds; macOS links only libSystem and system frameworks (rewrite/design.md, section 10).
case "$(uname -s)" in
  Darwin) echo '(-framework CoreFoundation -framework Security -lresolv)' ;;
  *)      echo '(-lpthread -ldl -lm -lresolv)' ;;
esac
