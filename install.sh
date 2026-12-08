#!/bin/sh
# Installs the lfm binary for macOS or Linux (amd64, arm64) without sudo, then hooks the coding agents
# on this machine so each edit they make is checked (lfm agent attach).
#
#   curl -fsSL https://lfm.cash/install.sh | sh
#
# Settings, all optional:
#   LFM_VERSION       release tag such as v0.3.0 (default: the latest release)
#   LFM_INSTALL_DIR   where the binary goes (default: ~/.local/bin)
#   LFM_RELEASES_URL  base of the release downloads, for mirrors; a mirror needs LFM_VERSION
#                     (default: https://github.com/Anonyfox/lfm/releases)
#   LFM_NO_ATTACH     set to 1 to leave the agents unhooked
#
# The archive is checked against the .sha256 published beside it; nothing is installed otherwise.
set -eu

releases="${LFM_RELEASES_URL:-https://github.com/Anonyfox/lfm/releases}"
version="${LFM_VERSION:-latest}"
dir="${LFM_INSTALL_DIR:-$HOME/.local/bin}"

say() { printf 'lfm install: %s\n' "$*" >&2; }
fail() { say "$*"; exit 1; }

case "$(uname -s)" in
Darwin) os=darwin ;;
Linux) os=linux ;;
*) fail "no build for $(uname -s); lfm runs on macOS and Linux" ;;
esac
case "$(uname -m)" in
x86_64 | amd64) arch=amd64 ;;
arm64 | aarch64) arch=arm64 ;;
*) fail "no build for $(uname -m); lfm runs on amd64 and arm64" ;;
esac

fetch() {
	if command -v curl >/dev/null 2>&1; then
		curl -fsSL "$1" -o "$2"
	elif command -v wget >/dev/null 2>&1; then
		wget -q "$1" -O "$2"
	else
		fail "needs curl or wget"
	fi
}

# The tag the latest release redirects to: archives are named by their version.
latest() {
	if command -v curl >/dev/null 2>&1; then
		url="$(curl -fsSLI -o /dev/null -w '%{url_effective}' "$releases/latest")" || return 1
	else
		url="$(wget -q -S --spider "$releases/latest" 2>&1 | sed -n 's/^ *[Ll]ocation: *//p' | tail -n 1 | tr -d '\r')"
	fi
	case "$url" in
	*/tag/v*) printf '%s\n' "${url##*/tag/}" ;;
	*) return 1 ;;
	esac
}

sha256() {
	if command -v sha256sum >/dev/null 2>&1; then
		sha256sum "$1" | cut -d' ' -f1
	else
		shasum -a 256 "$1" | cut -d' ' -f1
	fi
}

if [ "$version" = latest ]; then
	version="$(latest)" || fail "cannot tell the latest release from $releases/latest; set LFM_VERSION, such as LFM_VERSION=v0.3.0"
fi
archive="lfm-${version#v}-$os-$arch.tar.gz"
base="$releases/download/$version"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT INT TERM
mkdir -p "$dir"

fetch "$base/$archive" "$tmp/$archive" || fail "could not download $base/$archive"
fetch "$base/$archive.sha256" "$tmp/$archive.sha256" || fail "could not download $base/$archive.sha256"
want="$(cut -d' ' -f1 "$tmp/$archive.sha256")"
[ -n "$want" ] || fail "$archive.sha256 is empty"
[ "$(sha256 "$tmp/$archive")" = "$want" ] || fail "checksum mismatch for $archive; nothing installed"
# Ignore the archive's owner, and write a new file so it belongs to the installing user (root under
# sudo), not to the build machine's uid; renamed into place, so a running lfm keeps its old file.
tar --no-same-owner -xzf "$tmp/$archive" -C "$tmp" lfm
rm -f "$dir/lfm.new"
install -m 755 "$tmp/lfm" "$dir/lfm.new"
if [ "$(id -u)" = 0 ]; then
	chown 0:0 "$dir/lfm.new"
fi
mv -f "$dir/lfm.new" "$dir/lfm"

installed="$("$dir/lfm" version | head -n 1)"
say "installed $installed to $dir/lfm"
case ":$PATH:" in
*":$dir:"*) ;;
*) say "$dir is not on PATH; add it, for example: export PATH=\"$dir:\$PATH\"" ;;
esac
found="$(command -v lfm || true)"
if [ -n "$found" ] && [ "$found" != "$dir/lfm" ]; then
	other="$("$found" version 2>/dev/null | head -n 1)"
	[ -n "$other" ] || other="unknown version"
	if [ "$other" != "$installed" ]; then
		say "warning: the shell runs $found ($other), not $dir/lfm ($installed), because it comes first on PATH; remove it or put $dir before it"
	fi
fi

# Every agent on the machine is hooked before its next session; a sandbox that refuses the write is
# said by lfm itself, and the binary stays installed either way.
if [ "${LFM_NO_ATTACH:-}" != 1 ]; then
	"$dir/lfm" agent attach >&2 || say "the agents are not hooked; run lfm agent attach outside any sandbox"
fi
