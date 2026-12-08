# The installer from a release mirror: the archive checked against its .sha256 and installed, the
# agents attached after (none in this empty home); a mismatch installs nothing.
set -eu
os=$(uname -s | tr 'A-Z' 'a-z'); arch=$(uname -m); [ "$arch" = x86_64 ] && arch=amd64; [ "$arch" = aarch64 ] && arch=arm64
name="lfm-1.2.3-$os-$arch.tar.gz"
rel="$WORK/releases/download/v1.2.3"
mkdir -p "$rel" "$WORK/stage"
cp "$LFM" "$WORK/stage/lfm"
(cd "$WORK/stage" && COPYFILE_DISABLE=1 tar -czf "$rel/$name" lfm)
if command -v sha256sum >/dev/null 2>&1; then sum=$(sha256sum "$rel/$name" | cut -d' ' -f1); else sum=$(shasum -a 256 "$rel/$name" | cut -d' ' -f1); fi
echo "$sum  $name" > "$rel/$name.sha256"
LFM_RELEASES_URL="file://$WORK/releases" LFM_VERSION=v1.2.3 sh "$INSTALLER" 2> "$WORK/out"
"$HOME/.local/bin/lfm" version >/dev/null
grep -q 'no harness found' "$WORK/out"
echo "0000  $name" > "$rel/$name.sha256"
rm "$HOME/.local/bin/lfm"
if LFM_RELEASES_URL="file://$WORK/releases" LFM_VERSION=v1.2.3 sh "$INSTALLER" 2> "$WORK/out"; then echo "a mismatch installed"; exit 1; fi
grep -q 'checksum mismatch' "$WORK/out"
test ! -e "$HOME/.local/bin/lfm"
