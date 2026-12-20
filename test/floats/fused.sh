#!/usr/bin/env bash
# ocamlopt on arm64 fuses `a *. b +. c` (and its -. forms) into one instruction rounded once, where
# x86-64 rounds the product and the sum apart; a verdict near a threshold, a chart coordinate or a
# formula's value could then differ between a Mac and Linux. lfm writes such a sum as Float.fma
# where it wants the fused rounding (a call on both platforms), so its objects hold no fused
# instruction of the compiler's own. Only arm64 builds can show one.
set -euo pipefail
case "$(uname -m)" in arm64 | aarch64) ;; *) exit 0 ;; esac
found=$(find "$1" -path '*.objs/native/*.o' -print0 |
  xargs -0 -n 64 objdump -d --no-show-raw-insn 2>/dev/null |
  awk '/file format/ { obj = $1; sub(/:$/, "", obj); next }
       /^[0-9a-f]+ <.*>:$/ { fn = $2; gsub(/^<_?|>:$/, "", fn); next }
       /\tf(n)?m(add|sub)\t/ { n[obj " " fn]++ }
       END { for (k in n) print k }' | sort)
if [ -n "$found" ]; then
  echo "A product is fused into a sum by the compiler in these functions:" >&2
  echo "$found" | sed 's/^/  /' >&2
  echo "fix: write the sum as Float.fma a b c, as arm64 computes it, or bind the product with let first." >&2
  exit 1
fi
