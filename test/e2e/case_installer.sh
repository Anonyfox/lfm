# The installer from a release mirror laid out as release/build.sh lays it out (lfm, LICENSE and the
# notices in the archive): the archive checked against checksums.txt and only the binary installed, the
# agents attached after (none in this empty home), an older lfm first on PATH named; a mismatch
# installs nothing.
set -eu
os=$(uname -s | tr '[:upper:]' '[:lower:]'); arch=$(uname -m); [ "$arch" = x86_64 ] && arch=amd64; [ "$arch" = aarch64 ] && arch=arm64
name="lfm_${os}_$arch.tar.gz"
rel="$WORK/releases/download/v1.2.3"
mkdir -p "$rel" "$WORK/stage"
cp "$LFM" "$WORK/stage/lfm"
echo MIT > "$WORK/stage/LICENSE"; echo notices > "$WORK/stage/THIRD_PARTY_NOTICES.txt"
(cd "$WORK/stage" && COPYFILE_DISABLE=1 tar -czf "$rel/$name" lfm LICENSE THIRD_PARTY_NOTICES.txt)
if command -v sha256sum >/dev/null 2>&1; then sum=$(sha256sum "$rel/$name" | cut -d' ' -f1); else sum=$(shasum -a 256 "$rel/$name" | cut -d' ' -f1); fi
echo "$sum  $name" > "$rel/checksums.txt"
# The latest release, as GitHub redirects releases/latest/download/ to it.
mkdir -p "$WORK/releases/latest"; ln -s "$rel" "$WORK/releases/latest/download"
mkdir -p "$WORK/old"; printf '#!/bin/sh\necho "lfm 0.0.1"\n' > "$WORK/old/lfm"; chmod 755 "$WORK/old/lfm"
PATH="$WORK/old:$PATH" LFM_RELEASES_URL="file://$WORK/releases" sh "$INSTALLER" 2> "$WORK/out"
"$HOME/.local/bin/lfm" version >/dev/null
test ! -e "$HOME/.local/bin/LICENSE"
grep -q 'no harness found' "$WORK/out"
grep -q "warning: the shell runs $WORK/old/lfm (lfm 0.0.1)" "$WORK/out"
echo "0000  $name" > "$rel/checksums.txt"
rm "$HOME/.local/bin/lfm"
if LFM_RELEASES_URL="file://$WORK/releases" LFM_VERSION=v1.2.3 sh "$INSTALLER" 2> "$WORK/out"; then echo "a mismatch installed"; exit 1; fi
grep -q 'checksum mismatch' "$WORK/out"
test ! -e "$HOME/.local/bin/lfm"
