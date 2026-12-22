# Contributing

You need OCaml 5.4 with opam, plus the toolchains the engines pin: Rust 1.95
(`native/rust/rust-toolchain.toml`) and Go 1.26.12 (`native/go/go.mod`), and on x86 NASM 2 or later
(`nasm`), which assembles the JPEG encoder's SIMD code. The tests also run `unzip` and `xmllint` (on
Debian and Ubuntu, `libxml2-utils`). No browser is needed for anything.

```sh
opam install . --deps-only --with-test     # OCaml libraries
opam install ocamlformat.0.29.0            # the formatter dune fmt runs
dune build                                 # the engines build once per version key, then lfm
dune test                                  # every test
dune fmt                                   # format; CI runs dune build @fmt
```

The first `dune build` runs `native/ensure.sh`, which fetches the engine archives for the current
version key from the repository's releases, or builds them with cargo and go (a few minutes). They
live in `native/_prebuilt/`, outside `_build`, so `dune clean` keeps them.

Before you open a pull request:

```sh
dune build @fmt && dune build && dune test
dune build --profile release --build-dir "$PWD/_build-release" @bench    # product budgets
(cd native/rust && cargo test --locked && cargo clippy --locked -p lfm-native --all-targets -- -D warnings)
(cd native/go && go vet ./... && go test ./...)
```

[Architecture](docs/architecture.md) maps the libraries and explains how to add a check. CI runs the
same steps on Linux.

## Releasing

1. Set the version in `lib/cli/version.ml` and `CITATION.cff` (with `date-released`), and turn the
   changelog's top section into `## X.Y.Z (YYYY-MM-DD)`. GitHub's description, website and topics
   come from `CITATION.cff` too: after changing them there, run `sh scripts/repo-meta.sh`.
2. Push to `main` and wait for CI to pass on that commit.
3. Tag it `vX.Y.Z` and push the tag; a pushed release tag can be neither moved nor deleted. The
   Release workflow checks the three files, GitHub's description and topics and CI's result,
   builds and verifies `lfm_<os>_<arch>.tar.gz` on macOS and Linux (`release/build.sh`, which also
   runs locally), attests them and uploads them with `checksums.txt` to a draft release whose notes
   are the changelog section.
4. Publish the draft. The Homebrew workflow then writes the cask in `Anonyfox/homebrew-tap`
   (`release/cask.sh`, with the `HOMEBREW_TAP_DEPLOY_KEY` secret).

## Tests

Tests sit beside the code (`let%test`, `let%prop`) and each must finish in 50 ms; a slower one names its
budget and the reason in its title. Every parser and analyser of author or LLM input has property tests
over arbitrary input. Test the smallest triggering case and the nearest legitimate case that must
stay quiet.

## Generated files

- `docs/config.md` and `docs/rules.md`: `LFM_UPDATE_DOCS=1 dune test lib/cli`.
- `THIRD_PARTY_NOTICES.txt`: `dune exec release/notices/notices.exe` after a dependency or bundled data
  changes; a test fails while it is stale.
- `docs/media/demo.webp`: `sh scripts/demo.sh <lfm binary>`, when the report's look changes.
- `lib/check/lighthouse_data.ml`: `scripts/lighthouse-data.mjs`, when Lighthouse is upgraded.

## Dependencies

A new OCaml package, crate or Go module needs a reason in its pull request: what it does that lfm
cannot do well itself, and what it costs in binary size and build time. Every dependency's licence ends
up in `THIRD_PARTY_NOTICES.txt`.
