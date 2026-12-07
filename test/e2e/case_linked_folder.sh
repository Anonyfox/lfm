# A page compiled from a folder reached through a link ships its script: the shell's spelling of the
# working folder ($PWD) differs from the real one, and both name the same files.
set -eu
mkdir -p "$WORK/real"
ln -s "$WORK/real" "$WORK/link"
"$LFM" init "$WORK/real/p" >/dev/null
echo 'console.log({{ page.title }});' > "$WORK/real/p/page.js"
cd "$WORK/link/p"
"$LFM" compile . >/dev/null
grep -q '<script' output/index.html
grep -q 'console.log("P")' output/index.html
