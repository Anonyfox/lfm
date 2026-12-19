#!/usr/bin/env bash
# The Homebrew cask for a release, from its four archives' .sha256 files, on stdout:
#
#   release/cask.sh <tag> <dir>     <dir> holds lfm-<version>-<os>-<arch>.tar.gz.sha256 for
#                                   darwin and linux, arm64 and amd64
#
# homebrew.yml writes it to Casks/lfm.rb in Anonyfox/homebrew-tap when a release is published.
set -euo pipefail
die() { printf 'cask: %s\n' "$*" >&2; exit 1; }
tag="${1:-}"; dir="${2:-}"
[ -n "$tag" ] && [ -d "$dir" ] || die "usage: release/cask.sh <tag> <dir>"
v="${tag#v}"
case "$v" in [0-9]*.[0-9]*.[0-9]*) ;; *) die "$tag is no vX.Y.Z tag" ;; esac

sum() { # <os-arch>: the archive's sha256, checked to be one
  local f="$dir/lfm-$v-$1.tar.gz.sha256" s
  [ -f "$f" ] || die "$f is missing"
  s="$(cut -d' ' -f1 "$f")"
  [[ "$s" =~ ^[0-9a-f]{64}$ ]] || die "$f holds no sha256"
  printf '%s' "$s"
}

url="https://github.com/Anonyfox/lfm/releases/download/v#{version}/lfm-#{version}"
cat <<CASK
# Written by lfm's release/cask.sh on each release; edits here are replaced.
cask "lfm" do
  version "$v"

  on_macos do
    on_arm do
      sha256 "$(sum darwin-arm64)"
      url "$url-darwin-arm64.tar.gz"
    end
    on_intel do
      sha256 "$(sum darwin-amd64)"
      url "$url-darwin-amd64.tar.gz"
    end
  end
  on_linux do
    on_arm do
      sha256 "$(sum linux-arm64)"
      url "$url-linux-arm64.tar.gz"
    end
    on_intel do
      sha256 "$(sum linux-amd64)"
      url "$url-linux-amd64.tar.gz"
    end
  end

  name "lfm"
  desc "Agent-first compiler for landing pages, sites and the products they sell"
  homepage "https://lfm.cash"

  livecheck do
    url :url
    strategy :github_latest
  end

  binary "lfm"

  # The binary is not notarized: without this, Gatekeeper stops its first run.
  postflight do
    if OS.mac?
      system_command "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "#{staged_path}/lfm"]
    end
  end

  # Hooks stay the user's choice: an uninstall step would also run on every upgrade.
  caveats <<~EOS
    lfm agent attach hooks your coding agents so every edit they make is checked.
    Before uninstalling, lfm agent detach removes those hooks.
  EOS
end
CASK
