# A clean page short of built fails the release gate, and config cannot switch off the rules that
# hold it to research and concept.
set -eu
"$LFM" init "$WORK/p" >/dev/null
cd "$WORK/p"
"$LFM" compile . >/dev/null
if "$LFM" compile --strict-warnings . >"$WORK/out"; then echo "strict passed a page in research"; exit 1; fi
grep -q 'still in the research phase' "$WORK/out"
sed -i.bak 's/^{/{"rules":{"research.substance":"off"},/' lfm.json
if "$LFM" compile . >"$WORK/out"; then echo "a fixed rule was switched off"; exit 1; fi
grep -q 'rules.research.substance cannot be set' "$WORK/out"
