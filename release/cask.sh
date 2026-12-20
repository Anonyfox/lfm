#!/usr/bin/env bash
# The Homebrew cask for a release, from the checksums of its four archives, on stdout:
#
#   release/cask.sh <tag> <checksums.txt>    the release's checksums.txt (release/publish.sh)
#
# homebrew.yml writes it to Casks/lfm.rb in Anonyfox/homebrew-tap when a release is published.
set -euo pipefail
die() { printf 'cask: %s\n' "$*" >&2; exit 1; }
tag="${1:-}"; sums="${2:-}"
if [ -z "$tag" ] || [ ! -f "$sums" ]; then die "usage: release/cask.sh <tag> <checksums.txt>"; fi
v="${tag#v}"
case "$v" in [0-9]*.[0-9]*.[0-9]*) ;; *) die "$tag is no vX.Y.Z tag" ;; esac

sum() { # <os_arch>: the archive's sha256, checked to be one
  local s
  s="$(awk -v f="lfm_$1.tar.gz" '$2 == f || $2 == "*" f { print $1 }' "$sums")"
  [[ "$s" =~ ^[0-9a-f]{64}$ ]] || die "$sums holds no sha256 for lfm_$1.tar.gz"
  printf '%s' "$s"
}

# Read before the cask is written: a missing sum ends the script here, not inside the heredoc.
darwin_arm64="$(sum darwin_arm64)"; darwin_amd64="$(sum darwin_amd64)"
linux_arm64="$(sum linux_arm64)"; linux_amd64="$(sum linux_amd64)"
url="https://github.com/Anonyfox/lfm/releases/download/v#{version}/lfm"
cat <<CASK
# Written by lfm's release/cask.sh on each release; edits here are replaced.
cask "lfm" do
  version "$v"

  on_macos do
    on_arm do
      sha256 "$darwin_arm64"
      url "${url}_darwin_arm64.tar.gz"
    end
    on_intel do
      sha256 "$darwin_amd64"
      url "${url}_darwin_amd64.tar.gz"
    end
  end
  on_linux do
    on_arm do
      sha256 "$linux_arm64"
      url "${url}_linux_arm64.tar.gz"
    end
    on_intel do
      sha256 "$linux_amd64"
      url "${url}_linux_amd64.tar.gz"
    end
  end

  name "lfm"
  desc "Agent-first compiler for landing pages, sites and the products they sell"
  homepage "https://lfm.cash/"

  livecheck do
    url :url
    strategy :github_latest
  end

  binary "lfm"

  # The binary is not notarized: without this, Gatekeeper stops its first run.
  postflight_steps do
    on_macos do
      run "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "{{staged_path}}/lfm"]
    end
  end

  # Hooks stay the user's choice: an uninstall step would also run on every upgrade.
  caveats <<~EOS
    lfm agent attach hooks your coding agents so every edit they make is checked.
    Before uninstalling, lfm agent detach removes those hooks.
  EOS
end
CASK
