#!/bin/sh
# The README's picture, docs/media/demo.webp: what lfm check really answers for docs/media/demo.html,
# a page of generated defaults, set as a terminal and painted by lfm itself.
#
#   sh scripts/demo.sh <lfm binary>
set -eu
lfm="${1:?usage: sh scripts/demo.sh <lfm binary>}"
case "$lfm" in */*) lfm="$(cd "$(dirname "$lfm")" && pwd)/$(basename "$lfm")" ;; esac
cd "$(dirname "$0")/../docs/media"
tmp="$(mktemp -d)"
trap 'rm -r "$tmp"' EXIT

# Exit 1 is the point: the page has errors.
NO_COLOR=1 "$lfm" check demo.html > "$tmp/report" || [ $? -eq 1 ]
{
  cat <<'HTML'
<!doctype html><html lang="en"><meta charset="utf-8"><title>lfm check</title>
<style>
body { margin: 0; padding: 28px 32px; background: #14171a; color: #d7dce0; font: 18px/1.5 monospace }
div { white-space: pre-wrap; min-height: 1.5em }
.fix { padding-left: 12ch; text-indent: -12ch }
b { font-weight: 400; color: #ff7b72 } i { font-style: normal; color: #e3b341 } u { text-decoration: none; color: #7ee787 }
</style>
HTML
  printf '<div><u>$</u> lfm check demo.html</div>\n'
  sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' \
    -e 's/^error /<b>error<\/b> /' -e 's/^warn /<i>warn<\/i> /' -e 's/^next /<u>next<\/u> /' \
    -e 's/^\( *\)fix \(.*\)/<div class="fix">\1<u>fix<\/u> \2<\/div>/' -e '/^<div/!s/.*/<div>&<\/div>/' \
    "$tmp/report"
} > "$tmp/terminal.html"
"$lfm" tools shot "$tmp/terminal.html" --width 1360 --scale 2 -o demo.webp > /dev/null
