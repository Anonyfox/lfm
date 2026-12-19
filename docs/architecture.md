# Architecture

lfm is one binary: OCaml 5 for the compiler, the checks and every command, linked with two native
engines, Rust (layout, painting, CSS, images, PDF, TLS) and Go (esbuild). The design and its decisions
are in [spec/design.md](../spec/design.md); each product has a spec of its own in `spec/`. This page is
the map.

```
bin/            main.ml: argv to Lfm_cli; startup.c routes the agent hook before OCaml starts
lib/<name>/     one library per responsibility (lfm_<name>), each with .mli files and inline tests
native/rust/    the engine crate (lfm-native) and the crates it vendors (Stylo, in vendor/)
native/go/      esbuild behind the same request frames
native/ensure.sh  builds or fetches the engine archives once per version key, outside _build
test/           end-to-end runs of the built binary (e2e) and the template corpus (tmpl)
bench/          product budgets, run on the release build (dune build @bench)
train/          how copy.machine's models and the reader data were fitted
release/        release builds, archives and publishing; notices/ writes THIRD_PARTY_NOTICES.txt
spec/           the design and the product specs
```

## Libraries

Dependencies point one way. Each row uses only rows above it; a row's libraries build independently.

```
lfm_testkit, lfm_tty
lfm_base
lfm_html, lfm_palette, lfm_par, lfm_research, lfm_vocab
lfm_concept, lfm_native, lfm_tmpl
lfm_lang, lfm_site
lfm_check, lfm_office
lfm_deliver
lfm_book, lfm_bundle, lfm_deck, lfm_document, lfm_paper, lfm_printable, lfm_spreadsheet
lfm_compile, lfm_skills
lfm_agent, lfm_migrate, lfm_tools
lfm_dev
lfm_cli
```

| Library | Holds |
| --- | --- |
| `lfm_base` | Diagnostics, rules and their IDs, JSON with source positions, UTF-8, language tags, files through `Fs`, ZIP and deflate, reports |
| `lfm_par` | The pool of domains every per-page and per-file stage runs on |
| `lfm_tty` | Terminal capabilities, colour, width and hyperlinks |
| `lfm_native` | The bridge to the engines: style and layout (Blitz), HTML5, CSS, images, print and PDF, math, citations, XSD, regex, watch and HTTP with TLS |
| `lfm_html` | The typed tree of the pages lfm builds, and its one serialiser |
| `lfm_tmpl` | The Jinja subset: lexer, parser, input inference, formatter, renderer |
| `lfm_lang`, `lfm_vocab` | Language data, the copy engine, copy.machine (the AI-text estimate), typography and Markdown |
| `lfm_research`, `lfm_concept` | The research files and `concept.md`: their grammar, checks and summaries |
| `lfm_site` | Discovery, the config schema, inheritance with origins, the page graph |
| `lfm_palette` | Colour maths (OKLCH, contrast) and the stock values of generated pages |
| `lfm_check` | The rule catalogue over pages: facts once per page, one walk for every element rule, Lighthouse, site rules |
| `lfm_office` | What documents, decks and papers share: faces, themes, papers, the OOXML package check |
| `lfm_deliver` | What every deliverable shares: settings, listings, shops, the download page and archive |
| `lfm_book` … `lfm_spreadsheet` | One library per product; `lfm_bundle` packages several |
| `lfm_compile` | The pipeline, assets, verify, publish, the `.lfm/` cache and lock, `lfm check`'s reader |
| `lfm_agent`, `lfm_dev`, `lfm_skills`, `lfm_tools`, `lfm_migrate` | The agent hook, the dev server, the skills, `lfm tools`, `lfm migrate` |
| `lfm_cli` | Commands, arguments, reports and exit codes: the only place that knows argv |
| `lfm_testkit` | Helpers only tests use; release builds do not link it |

Three rules keep the libraries honest:

- **Reads go through `Fs`**, so a stage knows every file it read and a compile can publish only if none
  changed meanwhile. The engines receive bytes in request frames, never paths to open.
- **Writes and other effects belong to the commands.** Core libraries never open files, processes or
  sockets themselves; the test framework's ppx rejects it at build time.
- **Rules read typed facts.** `Ctx.Fact.v` declares a fact once; `Ctx.Fact.get` computes it on first use
  and shares it for the rest of that page.

## The lifecycle

`Lfm_compile` runs discover, load, analyse, render, bundle, assemble, check, deliver and publish (see
[compiling](compiling.md)). Everything reports through `Diagnostic.t`: a rule ID, one severity,
a location, a message and a fix, so a user sees one kind of report whatever went wrong. Output stays in
memory until the checks pass; publish builds it aside and exchanges it with the live folder.

The page lfm renders is a typed tree, not a string. The assemble repairs and every check work on that
tree, and it is serialised once, so the bytes checked are the bytes shipped. `lfm check` reads foreign
pages with html5ever into the same facts.

## Adding a check

1. Find the family: each is one module in `lib/check/` (`seo_rules.ml`, `a11y_rules.ml` …) with a static
   list of checks, all listed in `Catalogue.checks`.
2. Define the rule with `Rule.define "family.name" ~severity` (one severity per rule), a one-line
   summary and help that says what triggers it, why it matters and how to fix it.
3. Add the check with `Check.elements`, `Check.each` or `Check.page`, saying where it holds
   (`Both`, `Screen why` or `Paper`). Each finding states what was observed and the concrete fix.
4. Test the smallest page that triggers it and the nearest legitimate page that must stay quiet.

Catalogue invariants (unique IDs, standard help, every reported ID registered, every family's checks
listed) are inline tests. Rules report; they never rewrite the page. Automatic repairs (image sizes,
favicons, resource hints) belong to the assemble stage, where the compile report lists them.

After a change to rules or config keys, `LFM_UPDATE_DOCS=1 dune test lib/cli` rewrites
[rules.md](rules.md) and [config.md](config.md); the tests fail while they are stale.

## Testing

Tests sit beside the code as `let%test` and `let%prop` (property tests over generated input) and run with
`dune test`. Each has a budget of 50 ms; a slower one names its budget and why
(`[budget 150ms: seventeen pages styled]`), so slow tests are deliberate. Parsers and analysers of
author or LLM input carry property tests that feed them arbitrary text. `test/e2e` runs the built
binary in fresh processes; `bench/` holds product budgets (compile, check, deliverables, idle CPU) run
on the release build. Where an output is easier to review than to assert (charts, workbooks), a golden
file pins it byte for byte; `LFM_UPDATE_GOLDEN=1` rewrites it for review.
