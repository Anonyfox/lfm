# Working on lfm

lfm is one binary (OCaml, with Rust and Go engines) that compiles agent-built landing pages, sites and
the products they sell into static folders, and refuses to ship a page that is broken, slow,
inaccessible, invisible to search or full of generic AI design defaults. Read
[docs/architecture.md](docs/architecture.md) before changing code; it maps every library and the
compile lifecycle. [spec/design.md](spec/design.md) holds the decisions and why they were made.

This file is for working on lfm itself. The `AGENTS.md` that `lfm init` writes into user projects comes
from `lib/compile/init.ml`.

## Principles

- **General, not niche.** A feature must help every page. Prefer a refactor that removes a special case
  over adding one; no flags for a single project.
- **Fast.** An ordinary compile takes milliseconds, and every test has a 50 ms budget unless it names
  its own. The product budgets in `bench/` hold on the release build; keep a margin, never raise one.
- **Report, never rewrite.** Checks only report, one severity per rule. Automatic repairs (image sizes,
  favicons, resource hints) belong in the assemble stage, where the compile report shows them.
- **Nothing is written until the checks pass.** Output is built aside and exchanged at publish.
- **Dependencies earn their place.** Ask before adding a package, crate or module.
- **Agent-first CLI.** Every finding has a rule ID, a message and a concrete fix; every report ends with
  the next step; `--json` mirrors the human output.

## Changing things

- **A check**: follow "Adding a check" in [docs/architecture.md](docs/architecture.md). Test the
  smallest triggering case and the nearest legitimate case that must stay quiet.
- **Config (`lfm.json`)**: the schema in `lib/site/schema.ml` documents every key; config mistakes point
  at their JSON key. [docs/config.md](docs/config.md) and [docs/rules.md](docs/rules.md) are written from
  the code by `LFM_UPDATE_DOCS=1 dune test lib/cli`.
- **Skill text**: edit `lib/skills/files/<topic>/SKILL.md`; the skills' tests check the format and that
  they plant no defaults. The root [SKILL.md](SKILL.md) is the entry point agents fetch from lfm.cash.
- **Parsers and analysers of author or LLM input** need property tests over arbitrary input.
- **Dependencies or bundled data**: regenerate `THIRD_PARTY_NOTICES.txt` with
  `dune exec release/notices/notices.exe`.
- **The website** [lfm.cash](https://lfm.cash) is built and hosted outside this repository. The root
  SKILL.md and install.sh are served there byte for byte, so changes to them reach it on its next deploy.
- **User-visible changes** get a line in [CHANGELOG.md](CHANGELOG.md).

## Verify before you say done

```sh
dune build @fmt && dune build && dune test
dune build --profile release --build-dir "$PWD/_build-release" @bench
```

After a change to the engines, also `cargo test --locked` and
`cargo clippy --locked -p lfm-native --all-targets -- -D warnings` in `native/rust`, and
`go vet ./... && go test ./...` in `native/go`. Rebuilding the Rust engine takes minutes: batch engine
changes.
