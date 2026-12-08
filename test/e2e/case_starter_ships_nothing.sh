# init's page.css and page.js are comments only and ship nothing; written, they ship.
set -eu
"$LFM" init "$WORK/p" >/dev/null
cd "$WORK/p"
test -f page.css && test -f page.js
"$LFM" compile . >/dev/null
if grep -q '<style\|<script' output/index.html; then echo "an empty sheet or script shipped"; exit 1; fi
echo 'h1{letter-spacing:.01em}' >> page.css
echo 'document.title += "";' >> page.js
"$LFM" compile . >/dev/null
grep -q 'letter-spacing' output/index.html
grep -q '<script' output/index.html
