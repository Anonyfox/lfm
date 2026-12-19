#!/bin/sh
# What test/e2e/case_installer.sh cannot check without root: install.sh run as root installs a
# root-owned binary although the archive says uid 1001. The agents are never hooked (LFM_NO_ATTACH=1).
#
#   dune build bin/main.exe && sh scripts/install-test.sh _build/default/bin/main.exe
#
# Needs GNU tar and passwordless sudo (as on GitHub's Linux runners).
set -eu

bin="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
repo="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'sudo rm -rf "$work"' EXIT INT TERM
case "$(uname -m)" in
x86_64 | amd64) arch=amd64 ;;
*) arch=arm64 ;;
esac
archive="lfm-0.0.0-linux-${arch}.tar.gz"
dl="$work/release/download/v0.0.0"

mkdir -p "$dl" "$work/stage"
cp "$bin" "$work/stage/lfm"
tar --owner=1001 --group=1001 --numeric-owner -czf "$dl/$archive" -C "$work/stage" lfm
(cd "$dl" && sha256sum "$archive" > "$archive.sha256")
sudo env PATH="$PATH" LFM_RELEASES_URL="file://$work/release" LFM_VERSION=v0.0.0 LFM_INSTALL_DIR="$work/root" \
	LFM_NO_ATTACH=1 sh "$repo/install.sh"
owner="$(stat -c %u:%g "$work/root/lfm")"
[ "$owner" = 0:0 ] || { echo "root install left the binary owned by $owner"; exit 1; }
echo "install.sh as root ok"
