#!/usr/bin/env bash
# Regenerates lantern.js: Lantern from @paulirish/trace_engine (the version Lighthouse depends on),
# bundled by the esbuild lfm already links (native/go's module), as one IIFE exposing `Lantern`.
# Needs npm and Go; writes nothing outside a temporary folder but lantern.js and its licence.
set -euo pipefail
version="${1:-0.0.70}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
(cd "$tmp" && npm pack "@paulirish/trace_engine@$version" --silent >/dev/null && mkdir te && tar xzf paulirish-trace_engine-*.tgz -C te)
mkdir "$tmp/bundler"
cat > "$tmp/bundler/go.mod" <<GO
module bundler

go 1.26

require github.com/evanw/esbuild $(awk '/evanw\/esbuild/ {print $2}' "$here/../../go/go.mod")
GO
cp "$here/../../go/go.sum" "$tmp/bundler/"
cat > "$tmp/bundler/main.go" <<'GO'
package main

import (
	"fmt"
	"os"

	"github.com/evanw/esbuild/pkg/api"
)

func main() {
	r := api.Build(api.BuildOptions{EntryPoints: []string{os.Args[1]}, Bundle: true, Format: api.FormatIIFE,
		GlobalName: "Lantern", Target: api.ES2022, Outfile: os.Args[2], Write: true, LegalComments: api.LegalCommentsInline})
	for _, e := range r.Errors {
		fmt.Println("error:", e.Text)
	}
	if len(r.Errors) > 0 {
		os.Exit(1)
	}
}
GO
(cd "$tmp/bundler" && GOFLAGS=-mod=mod go run . "$tmp/te/package/models/trace/lantern/lantern.js" "$tmp/lantern.bundle.js")
{
  echo "// Lantern, the page-load simulator of Lighthouse and Chrome DevTools, from @paulirish/trace_engine"
  echo "// $version (models/trace/lantern), bundled with esbuild as one script exposing the global Lantern."
  echo "// Its licence is lantern-LICENSE.txt (BSD-3-Clause). Unmodified; regenerate with"
  echo "// native/rust/assets/lantern-bundle.sh."
  cat "$tmp/lantern.bundle.js"
} > "$here/lantern.js"
cp "$tmp/te/package/LICENSE" "$here/lantern-LICENSE.txt"
