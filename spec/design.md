# lfm in OCaml: the design

The single source of truth for the rewrite. The design was completed on 2026-12-06. Section 15
records implementation through step 10, with the current measurements under C1 and C2. Every section is **Decided**.
A feature sweep on 2026-12-06 checked every capability of Go lfm 0.2.11 against this
design; its resolutions are part of the sections below.

How decisions are recorded: a proposal is marked **Proposed**; once the owner agrees it becomes
**Decided (YYYY-MM-DD)**, and a rule the code must keep goes into Constraints. Change a Decided part only
with the owner. Constraints are the frame, Learnings the evidence, sections 1–15 the design, Engines the
heavy tools and their replacements.

Reference code on this machine (read-only for us):

- `~/projects/github.com/Anonyfox/fennec`: the OCaml blueprint for embedding esbuild (Go c-archive) and
  Lightning CSS (Rust staticlib), harness hooks, the event journal, verdict rendering, the tty layer and
  the dev supervisor. Paths are listed in the sections below.
- `~/projects/github.com/Anonyfox/ocaml-light`: the earlier buildkit (`BUILD_AND_DEPENDENCY_STRATEGY.md`).
- `~/projects/github.com/Anonyfox/lfm-engines` (branch `experiment/native-engines`): measured replacements for Chrome prints, pictures
  and Lighthouse (`experiments/engines/README.md`).
- The Go lfm, last at tag `v0.2.12`: the behaviour and the rule catalogue we keep, unless a note here says otherwise.
- Production sites: `~/projects/QuantumPylonLabs/anonyfox.com/pages` (135 pages),
  `~/projects/github.com/Anonyfox/gastrorocket-horizon` (22), `~/projects/github.com/Anonyfox/gastrorocket-shop`.

## Constraints

These come from the owner (2026-12-05) and from production. Each one has a number so we can measure it.
If a design cannot meet one, the design changes and the constraint stays.

### C1. Speed before caches

The work itself must be fast. A cache is a last resort and needs a measurement that justifies it.

| What | Budget | Go lfm today |
| --- | --- | --- |
| Compile one page, every check included | ≤ 50 ms wall, end to end (process start to exit, cold) | tens of ms on an ordinary compile; `--release` takes seconds to minutes |
| Compile a 150-page site, all pages, cold | ≤ 1 s wall on a laptop | each page is its own process; sync scripts on top |
| Compile a 150-page site again, unchanged (warm) | ≤ 500 ms wall | |
| Dev server: save → browser reloaded | ≤ 50 ms for the affected pages | full recompile of one project per save |
| Agent hook: edit → verdict in its context | ≤ 100 ms plus the build | not available |
| `lfm check <file>` | ≤ 50 ms plus network | similar, minus Chrome |
| Process start (`lfm --help`) | ≤ 10 ms | fine |
| One printable page, laid out, verified and written as PDF | about 1 ms | Chrome print, seconds, release only |
| A 200-page book, EPUB and every PDF, cold | about 200 ms | Chrome twice or three times, release only |
| One Office file with all verification layers | ≤ 20 ms | pure-Go file fast; LibreOffice and Word in seconds, behind flags |

These budgets hold with no persistent cache at all, except the unchanged 150-page site. A new process
cannot verify 150 pages in 500 ms on a 4-core CI runner: each page is laid out, simulated and checked in
about 17 ms of CPU, and the cold run measured 1.27 s there (2026-12-21). That measurement is the cache's
justification: each page's verified result is kept in `.lfm/pages` (6.3), so an unchanged page costs a
file read in a new process, as it costs a memory lookup in `lfm dev`. Parallelism uses OCaml 5 domains
across pages.

**No slow path behind a flag.** There is one build, and every check in it meets these budgets. Slow work
is never moved behind `--release`, `--validate` or any other flag: agents run the flag every time "to be
safe", so the cost comes back in full. Go lfm proved this. Making the work itself fast is the engineering
task.

**No feature is sacrificed.** Every capability of Go lfm survives unless the owner retires it. Nothing is
dropped, weakened or moved behind a flag to meet a budget. A check that does not fit is re-engineered until
it does. Making it hard is not a reason to remove it.

Images are the one exception (encode time), and the `.lfm/` cache (section 6.3) covers them. Work that
scales with the site rather than the edit (frames, for example) runs only for pages whose output changed.

### C2. Fast development of lfm itself

| What | Budget | Go lfm today |
| --- | --- | --- |
| Incremental `dune build` after editing one module | ≤ 1 s | |
| `dune test` for the whole tree, warm | ≤ 10 s | `go test -short`: 28 s wall, 65 s CPU, with every browser test skipped |
| Clean build of the OCaml code with the native archives already built | ≤ 30 s | `go build -a`: 7.6 s wall, 44 s CPU |
| CI, every push | one Linux job, ≤ 3 min wall | 14 parallel jobs (lint, 4 test groups, 8 fuzz shards, build); 3–12 min wall each |
| CI, macOS | release tags, plus the nightly Office canary (6.6) | same today |

The default test suite needs no browser, no network, no LibreOffice and no Java. Tests are hermetic: they
never read the real user cache, home or state directory (today `TestImageLinksSurvivePruningAndReleaseTheirBudget`
fails on a machine whose user cache holds earlier artifacts). Fuzzing and any browser-backed test run on
demand or nightly, never on every push.

#### C1/C2 status on 2026-12-15–16 · Apple M5, 10 cores, 32 GiB, macOS 26.5.2

Wall milliseconds, median of five. Each sample starts after at least 80% CPU idle over
350 ms. Min idle is the lowest such reading for the row. Load is the range of one-minute
averages at sample start. Other jobs can start during a measurement.
The guard column is the separate per-push regression threshold in `bench/budgets.ml`, as it was then:
every guard went up by half on 2026-12-22, because GitHub's machines differ by about that much on the
same code. On CI (`CI=true`) each is doubled again. The targets did not move.
A star marks a different workload. See [the runner](../bench/targets.md) for the fixtures.

| Work | Target ms | Actual ms | Guard ms | Load | Min idle |
| --- | ---: | ---: | ---: | ---: | ---: |
| --help | 10 | 18.50 | 10 | 9.7–9.7 | 88% |
| standalone cold | 50 | 48.56 | 50 | 9.1–9.1 | 82% |
| check file | 50 | 36.27 | — | 8.3–9.1 | 82% |
| 150 cold | 1000 | 710.51 | 1000 | 8.3–8.3 | 80% |
| 150 unchanged | 500 | 641.22 | 500 | 7.5–8.0 | 84% |
| printable | ~1 | 33.21 | 1000* | 7.8–7.8 | 80% |
| book | ~200 | 623.81 | 2000* | 6.8–7.8 | 80% |
| .xlsx | 20 | 112.02 | 180* | 5.8–6.8 | 81% |
| .docx | 20 | 105.84 | 250* | 5.6–5.8 | 80% |
| .pptx | 20 | 334.40 | 1000* | 5.6–6.0 | 82% |
| save to browser load | 50 | 34.23 | — | 5.7–5.8 | 81% |
| hook unchanged | 100 | 18.86 | — | 5.5–5.9 | 82% |
| edit to first error | 100+build | 19.29 | — | 5.1–5.5 | 82% |
| 135 cold | 1000 | 16272.88 | 1000* | 5.4–11.6 | 80% |
| 135 unchanged | 500 | 12968.95 | 500* | 9.1–13.1 | 81% |
| 135 index cold | 50 | 987.11 | 50* | 7.4–8.6 | 80% |
| clean OCaml build | 30000 | 37832.98 | — | 7.6–20.1 | 81% |
| incremental build | 1000 | 1380.49 | — | 12.8–16.3 | 81% |
| warm parallel suite | 10000 | 11925.89 | — | 9.9–12.8 | 82% |
| Linux push CI | 1 job, 180000 | no hosted timings | — | — | — |
| macOS CI | release tags and nightly Office | release workflow, no nightly Office job | — | — | — |

The 150-page site is generated. The 135-page copy is the real workload against the same
site goals. It reports 5,840 findings and cannot publish. Unchanged means a new process
without dev. The 200-page count is the paperback. Each Office compile includes verification
and publication of one file. The browser measurement ends at the new document's load event.
The rewrite push workflow has two parallel test jobs and a conditional archive publisher.
A job timeout does not measure CI latency.

### C3. Disk and resources

- Three things persist, all in the project.
  - The output folder.
  - The distribution folder with the store packages (6.6, Store packages), never deployed.
  - The project's `.lfm/` cache (section 6.3), including a few hundred KB of agent state in
    `.lfm/agent/` (section 8).

  One private per-user folder in the system temporary directory holds the cross-site session files,
  duplicate-call claims, dev registry, CPU slots and pending state faults. It is disposable.
  lfm ignores the old `$XDG_STATE_HOME/lfm` tree and leaves its removal to the user.

  No Chrome profiles, no frame archives, no scratch directories left behind. While `lfm dev` runs,
  `.lfm/` also holds its socket and the latest frames of changed pages; both go when it ends (section 9). The Go version holds
  454 MB in `~/Library/Caches/lfm` on this machine, beyond its own 300 MiB cap, and has grown to
  gigabytes on agent cloud machines.
- The transform cache holds only expensive outputs (image encodes and rasterised listing images), keyed by their inputs.
  After every successful full build, entries the build did not use are deleted, so it never exceeds what
  the current site needs. Deleting it is always safe.
- Publishing hard-links unchanged files and cached images; only changed bytes are written. Disk use stays
  about 1× the site.
- A site emits each shared asset once.
- No temporary files in the normal path; everything stays in memory until publish.
- Memory: a whole-site build stays within a few hundred MB peak.

### C4. No heavyweight external tools in the default path

`compile`, `check` and `dev` run with nothing but the `lfm` binary. Every engine we need is statically linked
(OCaml, C, C++, Rust staticlib or Go c-archive). The binary may exceed 100 MB. Layout, pixels and
JavaScript run on linked engines (Blitz and quickjs-ng, section 6.5). Chrome is not part of the product; it
serves only as a fidelity oracle in lfm's own nightly tests. LibreOffice, Lighthouse, Node, Java, Word and Excel leave the product; they run only in lfm's own nightly canary (section 6.6). See
Engines.

### C5. A small, sharp CLI

Four use cases, each isolated and excellent:

1. **Check** any built page from any host or from disk, however it was built.
2. **Build** a page or a whole site quickly, with the skills and the research phases as today.
3. **Make** a deliverable in isolation. Its folder selects the product and download page. A bundle
   also builds the units it ships, including units from other pages.
4. **Serve** a live-reloading preview of every page in a site.

Plus the supporting commands (init, skills, rules, agent hooks). No flags for a single project. The commands are fixed in section 7 (Decided 2026-12-06): `compile`, `check`, `dev`, `init`,
`fmt`, `config`, `rules`, `skills`, `agent`, `version`; `--json` and `--strict-warnings` are the only
shared flags. A
configurable edge case needs a production reason, and two projects asking for it.

### C6. One page by default, sites when needed — Decided (2026-12-05)

- A standalone page keeps today's shape and needs nothing new.
- A site is page folders side by side under a root marked by `lfm-root.json`. Running lfm in a root,
  a group or a page handles exactly what lies there, with no mode and no flag.
- `lfm-root.json` has exactly the format of `lfm.json`; pages inherit it and override it, one level,
  never recursively. One schema, never flavours.
- Inheritance is a plain deep merge: objects merge key by key, every other value (arrays included)
  replaces, `null` removes. The merge never fails; the merged result is validated once, and every value
  keeps its origin for findings. Coupled facts are never separate fields in the schema.
- Pages only tighten inherited limits: budgets go lower, rule levels go up, never the other way.
- File-based routing: a page's path from the root is its URL; `index` serves its parent; slug folders
  without `lfm.json` only group. Pages never contain pages.
- Where folder names are URLs, lfm's own names start with `_` (`_shared/`, `_output/`); page and group
  names are slugs, so the two never collide and no URL is ever forbidden.
- Shared components are folders in `_shared/` with their own template, CSS, JS and assets, fused into
  each page's output at build time and never copied. Their inputs are inferred from what they read,
  with no local defaults: every call passes every input, or the build fails with both locations.
- A page's ID is its URL path. Links are plain hrefs, each checked against the page graph in the site's
  one URL style (`trailingSlash`). Redirects are the deployment's concern, not lfm's.

The full model is in sections 1–3.

### C7. Jinja, our own implementation — Decided (2026-12-06)

- Templates use Jinja syntax, a strict subset. An accepted template means exactly what it means in Jinja.
  Anything outside the subset is an error with a positioned fix, never a silent divergence.
- One implementation in OCaml, hand-written, with a location on every node. The formatter, the linter and
  input inference all work on its AST, and the renderer walks it. No template engine is linked into `lfm`.
- MiniJinja is the differential test oracle: any rendering difference fails the test suite.
- A page template sees `page` and `site`; a component sees its inputs and `site`. Any key in `lfm.json` is
  readable; the config is the data, with no separate data layer. Every read is checked before rendering
  against the real values, and keys nothing reads are reported.
- Components are called like Jinja macros with named arguments only, take at most one slot through
  `call`/`caller()`, and are the only reuse mechanism (no `macro`, `include`, `import`, `extends`). Every
  input is inferred, required on every call, and checked both ways.
- Expressions keep only what Jinja2 and MiniJinja agree on, what can be checked before rendering, and what
  pages need: fifteen filters, three tests, no functions (printables alone add seeded generators, `range`,
  arithmetic and edition tests, 6.6 Printables). Only strings and numbers print;
  config text is always escaped. A relative path resolves from the folder of the file it is written in.
- `.html`, `.css`, `.js` and `.svg` sources are templates. Escaping follows the context (HTML, URL, JS as
  JSON literals, CSS with break-out characters rejected); where no escaping is safe, it is an error.
  Template blocks hold whole elements or attributes, and elements are closed explicitly.
- A page's files are `lfm.json`, `page.html`, `page.css`, `page.js` (or `.ts`/`.tsx`); a component's are named after it. No
  Markdown in pages: prose is HTML, config strings are plain text (except the strings of `jsonld`,
  which are templates in the JSON context). Books, decks and documents
  stay in Markdown (section 6.6).

### C8. Agent-native loop

- Change → result is one atomic step: the agent's edit returns the verdict in the same tool call through
  harness hooks (fennec's fastlane design), within the budget in C1.
- Feedback costs few tokens: about three lines on success, and on failure the first finding with its fix.
- Human output and agent output come from one model, so they never disagree. `--json` mirrors the human
  output.
- One process per site: `lfm dev`, started by the first hook when none runs and ended when idle, holds
  the site in memory and runs only what an edit affects. Every agent's hook asks it and hears only the
  findings its own changes caused, as the difference since it last looked; silence when nothing did.
  Where lfm dev cannot run, the hook compiles in its own process, as `lfm compile` does (section 8,
  revised 2026-12-15; this replaces "no daemon").
- The Stop hook blocks a turn that ends with errors, once per verdict. Hooks install themselves from
  `lfm init` and `lfm skills install` inside a harness (section 8, Decided 2026-12-06).

### C9. Code

- Modern OCaml (5.4): `.mli` for every public module, sum types that make illegal states unrepresentable,
  pure cores with IO at the edges, one concept per file, inline tests next to the code.
- Lean dependencies. Each one earns its place, and the owner approves it. Approved (2026-12-06): Eio,
  fennec-hunt's inline tests (vendored), ocamlformat as a tool; native engines chosen by result quality
  first, licence second (section 10).
- Native archives build once per version set and are fetched, never rebuilt, in normal work and CI.
- Binaries for Linux and macOS (x64, arm64) need nothing installed: fully static (glibc) on Linux, only
  system libraries on macOS.
- Speed is watched: tests have a 50 ms default budget, product benchmarks fail when they exceed their
  absolute budgets, and anything in the dev loop that takes seconds is a bug.
- The Go version's principles stay: report, never rewrite; nothing is written until verification passes;
  every finding has a rule ID, a message, a fix and the next step.

### C10. Research, generator defaults and intensity — Decided (2026-12-06)

- The research and concept standard carries over in every detail: files, grammar, IDs, vocabularies,
  rules and numbers (section 12). A site may add `_research/` (IDs `SV`, `SP`) and a site
  `concept.md` inherited by section; minimums apply to what a page stands on.
- Every generator-default check of Go lfm carries over, reads computed styles at every viewport and
  scheme, and gains pixel checks, image provenance and a visual estimate. Strong signals are errors by
  default. Every surface a buyer sees is checked, in all 8 languages (section 13).
- Intensity is a config key, a floor set by the site, and a measured contract per section across the
  registers of web design. Restrained is lean with a ceiling; immersive brings every register to every
  section. Contract findings are errors (section 14).

## Learnings from production

Go lfm: 354 commits from 2026-10-16 to 0.2.11 (2026-12-05), 61k lines of code and 33k lines of tests in
about 50 packages, 203 rules (30 required), 94 documented config keys, and a 37 MB binary.

### What works and must survive

- **One project folder per page with a few known files**: `lfm.json`, one HTML template, `assets/`,
  `research/`, `concept.md`, deliverables. Agents find their way around it without help.
- **The three phases with their skills** (research → concept → implementation), with the compiler checking
  each handover: uncited concepts, pages that ignore the concept's palette, type and imagery.
- **Every finding has a rule ID, a message and a fix; every report ends with the next step and the skill
  for it.** Agents working unattended stay on the path.
- **The "distinct" checks**: stock palettes, eyebrow labels, emoji bullets, icon-card grids, AI copy
  phrases (`slop`, `aitext`). They are the reason lfm pages do not look generated.
- **Correctness checks owners rely on**: template values exist and have the right shape, declared URLs,
  JSON-LD identity and graph checks, FAQ parity, sitemap and lastmod, social previews, contrast, form
  labels, Stripe offer and legal links, budgets.
- **Nothing is written until verification passes**; a failed compile keeps the last good output.
- **Skills are embedded and version-stamped**; installs keep copies the project changed.
- **Recent flags came from production**: `--strict-warnings` (exit 1 when any warning remains),
  `--origin` (judge a loopback dev URL as the public origin), `build.validation.copyRequires` (for example
  the analytics beacon exactly once).

### What hurts

#### Multi-page sites are rebuilt by hand outside lfm

All three production sites invented the same workaround, each separately:

- **anonyfox.com** (135 pages, `pages/` is 834 MB):
  - `scripts/kit_sync.py` copies a 2.4 MB brand kit into every page (`kit/`, `partials/kit/`). It also
    rewrites owned keys in each `lfm.json`: `urls.kit…`, `data.kit`, `footer`, `social`, asset packing
    overrides, budgets as a ceiling, and Lighthouse rule levels. A `--check` mode catches drift in CI.
  - `scripts/site.py` writes `site.json` and `data/site.json` into every page (the pages it may link)
    and `urls.site…` keys, keeps a registry, and holds the `RETIRED` list answered with 410.
  - The Rust server rewrites every compiled page: `./file` becomes absolute, hashed files move into a
    shared `/_lfm/` namespace, and trailing slashes are stripped from canonical, OG and JSON-LD URLs.
    lfm requires a trailing slash; the site's URLs have none.
  - `kitRandom`: one random public page per page, picked by path, as a cross-link.
- **gastrorocket-horizon** (22 pages, 1.2 GB): a `shared/` folder holds the header, breadcrumb, footer,
  assets and a `site.json` topic map (what each page owns, what it leaves to a sibling, which siblings it
  links). It is synced into every project.
- **gastrorocket-shop** (918 MB): a `kit/` and `tools/shop.mjs` doing the same job.

What this tells us:

- Shared partials with their own CSS, JS and parameters belong in lfm.
- So do config inheritance, a page graph with typed links, a shared asset namespace, the URL style
  (slash or not), sitemaps per site rather than per page, and nav derived from the hierarchy
  (breadcrumbs, index pages, categories). Redirects and retired pages turned out to be the deployment's
  concern (section 4).
- Every change to the kit currently means a sync plus 135 separate compiles, each re-deciding the same
  shared CSS.

#### Development of lfm costs too much

- CI fans out to 14 jobs per push. Wall time is 3–12 minutes, and the billed minutes are several times
  that. macOS runs only on tags (10× billing) for the same reason.
- `go test -short` takes 28 s with every browser test skipped. Full race runs need Chrome, epubcheck
  (Java) and a sysctl to allow Chrome's sandbox.
- The test suite is split by hand into groups (`scripts/test-group.sh`) just to fit wall time.
- Golden manifests of whole outputs make every output change a large review.
- Tests are not hermetic: one reads the real user cache and fails locally.

#### Disk and processes pile up

- `~/Library/Caches/lfm` holds 454 MB here, over its own 300 MiB cap: frames 136 MB, img 147 MB,
  four Chrome profiles 113 MB, lighthouse 22 MB, release 37 MB. Agent cloud machines reach gigabytes.
- Projects keep `qa/` frame folders (8 MB per page), `imagery/` sources and committed `output/`.
- Every `--release` starts Chrome per phase (critical CSS, images, audit, Lighthouse), each with its own
  profile. The changelog has entries about stale `Singleton*` locks, waits for browser job slots, and
  leftover processes (`TestReleaseLeavesNothingRunning`).

#### Chrome as a tool for everything

16 commits mention Chrome and 7 critical CSS. Determinism fixes followed one after another:

- font-display and responsive image decoding (0.2.4, 0.2.6)
- `var()` shorthands serialised as empty longhands (0.2.3)
- lazy images that never intersect, which hung extraction (0.2.3)
- tagged-PDF IDs that made macOS CI flaky (0.2.3)
- Chrome shrinking deck speaker notes to about 70 % when printing (lfm-notes `017dd63`; that fix is not on
  main yet, so port its check)

Critical CSS splitting needs a browser to be correct, and anonyfox.com inlines all kit CSS anyway.

#### The rule framework does not compose

- Rules are not fused: 49 call sites compile a CSS selector and walk the whole tree each time.
- The assemble stage walks the tree about 12 times and serialises it 3–4 times.
- There are six CSS parsers and two separate mini cascades.
- About 25 analyses are memoised on one `Document` object behind flags.
- Severity is hard-coded where a finding is reported, not in the catalog.
- The catalog is assembled by hand from 13 packages.
- Compiler facts reach the checker by list index (`Options.Images[i]`).
- `rules_design.go` has 1482 lines.

#### Chrome checks catch real problems

Overflow, covered text, split values, missing glyphs, empty screens and unmet reduced motion all came
from production pages. The saved frames are what agents review by eye. The skill also asks for
CPU-friendly motion (transform and opacity only, pausable, off-screen video stopped), and no check
verifies it.

#### Images ship as authored

There is no resizing, no WebP and no generated `srcset` in Go lfm (`docs/compiling.md`). Naive PNGs ship
unchanged. Social cards and book SVGs go through Chrome.

#### Config grew with edge cases

94 keys, plus moved keys. Many exist so that sync scripts can pin per-page values (budgets, rule levels,
asset overrides) that really belong to the site. Inheritance removes most of that pressure.

#### Research is shared by copying

Horizon imports 593 voices from `site/` into its pages (afterwork: 51 of 64 voices imported).
anonyfox.com marks 106 leaf pages with a `shortfall:` only to lower the minimums. Research is site-level
in practice, and lfm has no place for it.

#### Slop checks have loopholes and blind spots

- Design rules read raw CSS: glow through `var()` passes (documented in the production kit); phone,
  dark and print styles are never checked.
- No image content is ever examined; screenshots are only saved for agents.
- Decks, documents, printables, listings and download pages get none of the page checks.
- Page copy rules know German and English only.
- Two exemption attributes behave differently; 128 of 144 `data-slop-skip` uses sit on one breadcrumb.
- Owners change no rule config (133 `lfm.json` files without bans or allowances); horizon raises slop and
  motion rules to error on all 22 pages by hand.

#### Intensity is the setting that matters, and it has no teeth

Every production page is `immersive`, set by the owner. One warning differs by level; restrained and
balanced behave alike; an invalid value silently counts as restrained; `design.motion` contradicts
immersive. Budgets are raised by hand on immersive pages.

### Rules the rewrite inherits from these learnings

- A site-level need gets site-level config, never per-page copies kept in sync.
- A feature that needs a browser to be correct is rebuilt on a deterministic in-process engine (critical
  CSS on Blitz, 6.5), never by making a browser deterministic.
- The user cache is not a dumping ground; see C3.
- A test that needs an external tool is not a default test.

## 1. Pages and sites — Decided (2026-12-05)

The default is one page: a folder with its config, template, assets, research and concept, exactly as
today. Several pages make a site: page folders side by side under a root that `lfm-root.json` marks.
Nothing else changes shape.

```
my-offer/                      a standalone page: today's shape, files named as in 5.6
  lfm.json  page.html  page.css  page.js  research/  concept.md  output/

site/                          a site
  lfm-root.json                marks the root; same format as lfm.json; every page inherits it
  AGENTS.md  CLAUDE.md         once per site, never per page (5.6)
  package.json                 optional; npm packages for every page (5.6)
  concept.md                   site-level concept, inherited by section (section 12); a file, so no prefix
  _shared/
    footer/  footer.html  footer.css  footer.js  logo.svg
    card/    card.html    card.css
  index/                       /
    lfm.json  page.html  page.css  research/  concept.md
  pricing/                     /pricing
    lfm.json  page.html …
  blog/                        a group: no lfm.json, only adds the segment /blog
    index/                     /blog
    beating-the-average/       /blog/beating-the-average
      lfm.json  page.html  deliverables/book/
  _output/                     the whole built site, the only thing a site build writes
    index.html  pricing/…  blog/…  _assets/<name>-<hash>.<ext>   (only what ships as files, 6.2)
```

### The rules

1. **A folder with `lfm.json` is a page.** Its path from the root is its URL path, which is also its ID
   (section 4). A page named
   `index` serves its parent's path.
2. **A slug folder without `lfm.json` groups pages.** It adds one URL segment and holds nothing else:
   no config, no shared folder, no assets. Inheritance therefore stays one level.
3. **Pages never contain pages.** A page folder holds lfm's own things only, so names inside a page are
   never URLs and keep plain names (`research/`, `concept.md`, deliverable folders; files as in 5.6).
4. **Where folder names are URLs (the root and group folders), lfm's own names start with `_`.**
   - Page and group folder names are slugs: `a–z`, `0–9` and `-`, matching `[a-z0-9]+(-[a-z0-9]+)*`.
   - The two sets are disjoint by construction. No URL is ever forbidden, and adding a name later breaks
     nobody.
   - An unknown `_name` is an error that suggests the known name (a typo such as `_shraed`).
   - A folder that is neither a slug nor a known `_name` is an error that gives its slug spelling as the
     fix (`Blog_Posts` → `blog-posts`).
   - Files are never URLs, so `lfm-root.json` and a root `concept.md` need no prefix.
   - The same rule names the asset folder in the output, `/_assets/` (6.2).
5. **`lfm-root.json` has exactly the format of `lfm.json`.** There is one schema, one parser and one
   reference; there are no flavours. Pages override it key by key (section 2).

Known `_` names at the root: `_shared/`, `_output/`, `_distribution/`, `_public/` and `_research/`
(sections 6.2, 6.6 and 12).

### What follows from the rules

- **Finding the root.** In a page folder, lfm looks at the parent for `lfm-root.json`, and through group
  folders up to the first one it finds. It stops at the first folder that is neither a group nor a root.
  No `lfm-root.json` means the page is standalone. The root is marked only by `lfm-root.json`; a `_shared/`
  without it is an error.
- **Running anywhere does the right thing.** Run in a root, lfm handles every page. Run in a group, it
  handles the pages under it. Run in a page, it handles that page, with the site's config and shared
  components. There is no mode and no flag.
- **A page is portable.** Every path inside a page is relative. Moving a standalone page into a site, or
  out of one, changes no file inside it.
- **One page that needs shared components becomes a site of one**: an `lfm-root.json` (it may be `{}`),
  `_shared/` and the page folder. There is no second mechanism for page-local components.
- **Output.** A standalone page builds into its own `output/`. A site builds into `_output/` at the root,
  which mirrors the URL tree; pages inside a site write nothing of their own. `_output/` is the one folder
  to deploy.

## 2. Config inheritance — Decided (2026-12-05)

`lfm-root.json` holds values like any page config. A page's `lfm.json` holds its own. The page's
effective config is the root merged with the page, and the most specific value wins. A standalone page
has nothing to merge.

### The merge: three rules

1. **Objects merge key by key, recursively.** A key only the root has is kept, a key only the page has
   is added, and a key both have recurses when both values are objects.
2. **Every other value replaces.** A page's string, number, boolean or array replaces the root's value
   whole. Arrays are never merged; the agent copies the list and edits it.
3. **`null` removes.** `"offers": null` in a page drops the inherited offers. The schema therefore never
   gives `null` a meaning of its own. This also retires per-key off switches like today's
   `"footer": false`.

### Around the merge

- **The merge never fails; validation runs once, afterwards.** The merge is blind to types: a page
  string over a root object is a replacement like any other. The schema then validates the merged
  result exactly as it validates a standalone page. One validator and one format, with no errors that
  belong to the merge.
- **Every merged value carries its origin**: file, line and key path. A finding about a value points at
  the file and key that supplied it.
- **`lfm config <page>`** prints the effective config with each value's origin, so an agent never has to
  guess what a page sees.
- **Key order is deterministic**: the root's keys in the root's order, then keys new in the page in the
  page's order. Everything built from config is stable.
- **Only config inherits.** Research, concept, assets and templates never merge; `_shared/` (section 3)
  and the site-level phases cover what is shared there.
- **Keys that make sense at one level only** are a schema check on the merged result, not a second
  format. In a site, `url` (the base URL), `trailingSlash` and `assets` (the bundling mode, 6.2) come
  from the root; a page that sets one is an error at its key. Each page's URL is the base plus its path (section 1).

### Schema rule: no coupled facts as separate fields

Deep merge is wrong for an object whose fields only make sense together. A page that overrides only an
inherited offer's price would ship a page showing one price and a checkout charging another, and every
field would still be valid.

The fix belongs in the schema, never in the merge (no per-key merge exceptions). Every config object is
one of two kinds:

- **Open maps**, merged key by key, which is the point: budgets, rule levels, and the author's
  own keys (section 5.2).
- **Compact values** whose facts cannot be overridden one by one. Each entry of `offers` is one
  (section 2, Offers): a page replaces a whole offer, never its price alone. Compile checks prices against the
  Stripe snapshot in config and never needs the network.

A pass over today's 94 config keys classifies each one under this rule; its table is written with
the schema (section 15, step 2).

### Limits only tighten

A page may tighten an inherited limit, never loosen it.
- A budget may only go lower.
- A rule level may only go up: `off` → `warning` → `error`.
- `intensity` may only go up: `restrained` → `balanced` → `immersive` (section 14).
- Process rules have no level to set: `research.*` and `concept.*` are fixed (`Rule.define ~fixed`),
  config that names one is `config.invalid` at its key, and `lfm rules <id>` says so instead of
  showing how to switch it off. (Decided 2026-12-08: in the toy runs Claude switched off
  `concept.evidence` and `concept.format` to reach 0 warnings.)

This is a check on the merged result against the root's value, using the origins above; the merge itself
stays the three rules. A page that needs one deliberate exception uses the existing per-finding
justification, never a looser level. Loosening for every page happens in `lfm-root.json`.

### Offers — Decided (2026-12-06)

Today: `data.commerce.offers.<key>` with `sku`, `name`, `checkoutUrlKey` (into `urls`),
`price.amountMinor`, `price.currency`, `stripe` (ids and the `customFields` snapshot). Deliverables name
their offer by key. An earlier draft of section 2 said "offer is one identifier, price read from Stripe", which cannot
express several offers and implies network access at compile time (C4).

- An lfm key `offers`: a map of named offers, each `{ sku, name, checkout, price: { amountMinor,
  currency }, stripe: { productId, priceId, paymentLinkId, customFields } }`. `checkout` is the URL
  itself; no `urls` indirection.
- Offers inherit from `lfm-root.json` like every key, so a site declares shared offers once.
- Deliverables keep `offer: "<key>"`.
- Compile stays offline: prices and Stripe fields are checked against the snapshot in config. The skills
  tell agents to refresh the snapshot from Stripe (connector or CLI) when it changes.
- Every `commerce.*` rule, the listing-price checks and the German fixed book price check bind to this.

## 3. Shared components — Decided (2026-12-05)

- **A component is a folder in `_shared/`, named by its folder.** Its files are named after it
  (`footer/footer.html`, `footer.css`, `footer.js`), so a file in a diff, a search result or an editor
  tab says what it is. It may also hold images, fonts and other assets it references.
- **No local defaults; inputs are inferred.**
  - A component does not declare parameters. Its inputs are the variables its template reads, and the
    compiler finds them from the template's AST.
  - Every call must pass every input, or the build fails with both locations, for example:
    `card reads href (_shared/card/card.html:4); the call at pricing/page.html:12 passes title, image`.
  - "Optional" means the caller passes `none` and the component guards with `if`. Every call site states
    every input, and nothing is implied.
- **Fused at build, never copied.**
  - The build reads every source where it lies and collects each page's components transitively.
  - Per page: the components' CSS joins the page's CSS (as its own shared file or inlined, per the
    bundling mode in 6.2) and their JS through esbuild into the
    page's script, once per page however often a component is called. CSS goes in dependency order,
    ties broken by name, so output is deterministic.
  - Per site: assets referenced from a component resolve relative to the component's folder and are
    emitted once, content-hashed, under `/_assets/` (or inlined, per the bundling mode in 6.2).
  - Nothing is ever copied into a page.
- **Site-wide fonts, tokens and chrome are components too** (`_shared/brand/`, `_shared/layout/`).
  There is no separate shared-assets folder with rules of its own.
- **CSS isolation is reported, not rewritten.** A rule checks that every selector in `card.css` is
  rooted in the component's own class. Collisions between components are reported, and the CSS stays the
  author's.
- **Components may call components.** A cycle is an error that names the chain.
- **What a component can read**: only its inputs and the site's config (`lfm-root.json` values). It
  cannot read page config directly, so its dependencies are exact, and the dev server and the agent hook
  know exactly which pages an edit affects.
- **Unused components** are reported per site.

How components are called, slots, and the exact inference rules: section 5.3. Component folder names are
snake_case identifiers (section 5.3), so `_shared/site_footer/site_footer.html`.

How a page's fused CSS and JS ship (inline or as files) follows the bundling mode: section 6.2.

### The built-in footer is retired — Decided (2026-12-06)

The built-in footer and its 19 `footer.*` keys go. A site's footer is a component in `_shared/`
(section 3), like any other; standalone pages write their own. With it go `footer.duplicate` and the
footer exemptions in `perf.budgets`, `concept.fidelity` and `design.mono`: a footer is judged like the
rest of the page.

No credit is locked or written (decided 2026-12-19): lfm adds no "crafted with lfm" or maker line to
any page, and `lfm migrate` drops the two Go locked into its footer, since the author never chose
them; a footer that held only those is not written. A site that wants a credit writes it into its
footer component like any other text.

## 4. Links between pages — Decided (2026-12-06)

### A page's ID is its URL path; links are plain HTML

- **A page is identified by the path a browser shows**: `/`, `/pricing/`, `/blog/`,
  `/blog/beating-the-average/` (in the site's slash form, below).
- **Links are ordinary hrefs, checked against the page graph**:
  `<a href="/pricing/">Pricing</a>`, `<a href="/blog/beating-the-average/#results">Results</a>`.
- **lfm has no link function.** With every href checked, including its exact form, a function would be a
  second way to write the same link. (This revised 5.4, which first had `url()`.)
- **Two kinds of relative reference, never mixed:**
  - a path starting with `/` is a page;
  - `./` and `../` are files (5.4).
  
  A relative href that lands on a page folder is an error, and its fix is the root path.
- **Templates see `page.path` and `page.url`** (5.2):
  - `path` is for links;
  - `url` is the absolute URL, for canonical, Open Graph and JSON-LD.
  
  Every entry of `site.pages` has both.
- **Within a standalone page**, only its own path and fragments are internal links.

### The URL style: one root key decides everything

`trailingSlash` in `lfm-root.json` (or in a standalone page's `lfm.json`), default `true`:

| `trailingSlash` | Canonical form | Links must be written | Output file |
| --- | --- | --- | --- |
| `true` (default) | `/pricing/` | `/pricing/` | `pricing/index.html` |
| `false` | `/pricing` | `/pricing` | `pricing.html` |

- **`true` is the default** because `pricing/index.html` at `/pricing/` works on every static host
  without a redirect.
- **`false` needs a host with clean URLs** (Caddy, Cloudflare Pages, Netlify, Vercel, an own server).
  anonyfox.com sets it, and its server's rewrite pass for trailing slashes disappears.
- **A link in the wrong form is an error**, with the right form as the fix.

### Redirects are not lfm's concern

- Redirects and retired pages belong to the deployment: every host does them differently, and Caddy
  already handles them for our sites. lfm has no redirect config and emits no redirect file.
- A link to a page that no longer exists is an unknown path like any other.

### Checks

**Errors**, a page that would ship broken:
- an unknown internal path
- a link in the wrong slash form
- a fragment missing on the target page (`/pricing/#faq` without `id="faq"`); cheap, since every page is
  in memory
- a relative href that points at a page
- an undeclared external URL: an external link must appear as a value somewhere in the config, never only
  inline in HTML. This is today's `links.declared`, the guard against invented URLs, generalised. Named
  URLs stay a good convention but are no longer a special `urls` key with rules of its own.

**Warnings**, a page that ships but is probably wrong:
- an orphan page that no other page links to (the home page exempt)
- duplicate titles, descriptions or canonicals across pages
- conflicting JSON-LD Organization or WebSite identities across pages

**Gone by construction for sites lfm builds:**
- The sitemap is generated from the page graph, without noindex pages, and its dates come from the pages'
  own config: `updated` (`YYYY-MM-DD`), which only a page's `lfm.json` sets, so an edit to `_shared/`
  or `lfm-root.json` dates no page. The author sets it; nothing derives it (decided 2026-12-19). It is
  `page.updated` too, for a visible date and `"dateModified": "{{ page.updated }}"` in `jsonld`; a
  dateModified on another day is `seo.lastmod`, a day after today `config.invalid`. "Missing from the
  sitemap" cannot happen.
- A `{% raw %}` block between elements ships byte for byte (decided 2026-12-19): the template
  engine parses it into whole elements for the checks (one left open is refused, like a block's)
  and keeps its bytes; serialisation writes the bytes, so compaction and every assemble repair pass
  it by. Image sizes and loading hints count its images to stay aligned with the browser's parse and
  write none of them. The checks read the browser's parse of the shipped bytes, so they see inside
  it, and `links.declared` reads its links. Inside a tag, a value or a script, `{% raw %}` is the
  literal text it always was.
- `linkParams` (decided 2026-12-19) maps https URL prefixes to query parameters, whose values are
  templates rendered with the page. At render, after JSON-LD, every `a` and `area` whose address
  starts with a prefix (the longest wins) gets each parameter its query does not name, before the
  fragment, percent-encoded; raw regions stay. The checks read the tagged links; `links.declared`
  judges the address as written. The compile report counts the links tagged. A prefix that is not
  an https URL is `config.invalid`; a value selecting nothing is `template.empty`.
- A build profile is a second artifact from one source (decided 2026-12-19): `lfm compile --profile
  preview` merges each config file's overlay beside it (`lfm-root.preview.json`, `lfm.preview.json`)
  over it with the page merge's rules (keys replace, `null` removes), before inheritance, so findings
  point into the overlay. It writes `_output-preview/` and `_distribution-preview/`, never `_output/`;
  the image and listing caches are shared and swept only by the plain build, and the `updated` record
  moves only with it. Stage caches split by profile (the ambient key). A name no overlay uses is
  `config.invalid`. `lfm check` pairs a folder named `_output-NAME/` with that profile, `lfm config
  --profile` shows the merged values, `lfm fmt` formats overlays and a profile's compile reports them
  unformatted. A running `lfm dev` serves the plain build, so a profile compile never goes through it.
- Language versions are pages that share a `translationKey` (page-only, like `updated`). lfm writes into
  each one's head a `<link rel="alternate" hreflang>` for every version, the page itself included, and
  `x-default` for the version in the root's `language`; `page.translations` lists the versions in path
  order (the summaries `site.pages` holds), so every version names every other by construction. Two
  versions in one language are `config.invalid`; a key no other page holds, and a handwritten hreflang
  link on a page that has versions, are `seo.hreflang`. For sites lfm did not build, `seo.hreflang`
  checks the codes, repeats, the self link, and that each version it reads links back.
- `seo.updated` (warning) reminds: lfm keeps per page, in `.lfm/updated`, the day it last saw and a
  digest of the page's own words (its template in canonical form, white space squeezed, and its own
  config without the tuning keys), written only at publish. While the words differ and the day, before
  today, has not moved, it warns at the key. Edits on the day itself follow the record. A lost record
  only skips a reminder; it never makes a date.
- Those checks stay in `lfm check` for sites lfm did not build.

## 5. Template language

Six decisions, taken in order:
1. The language and its implementation (Decided).
2. What a template can see (Decided).
3. Components in templates (Decided).
4. Expressions and filters (Decided).
5. HTML awareness and escaping (Decided).
6. File naming and Markdown (Decided).

### 5.1 Language and implementation — Decided (2026-12-06)

**Jinja syntax, a strict subset, implemented by our own hand-written parser in OCaml. MiniJinja is only a
differential test oracle, never part of the product.**

#### Why Jinja

- **The most training data by far.** The Jinja family (Jinja, Django, Twig, Nunjucks) agrees on the
  core: `{{ }}`, `{% if/elif/else %}`, `{% for x in y %}`, `| filter(arg)`, macros with named arguments.
  GitHub file counts on 2026-12-05:
  - Jinja family: `.twig` 1.94M, `.j2` 758k, `.njk` 356k, `.jinja` 157k, plus Django, Flask, dbt,
    Ansible and Hugging Face chat templates hidden in `.html`, `.sql` and `.yml`
  - Handlebars: 1.30M
  - Liquid: 585k
  - Mustache: 322k
- **The other families trip weak agents:**
  - Liquid: colon-style filter arguments, `elsif`, competing Shopify, Jekyll and 11ty dialects.
  - Handlebars and Mustache: no logic, so `a == b` needs a helper that agents guess wrong.
  - Go templates: the shifting `.` context and prefix comparisons (`eq .A "x"`), seen going wrong in
    production.
- **Compact in tokens.** Named-argument calls fit components whose inputs are inferred (section 3).

#### Why not an existing engine (researched 2026-12-05)

- **jingoo** (the only OCaml Jinja engine):
  - no positions anywhere in its AST;
  - undefined names render as empty;
  - every `include` re-reads and re-parses its file;
  - global mutable state, and extensions loaded through Dynlink;
  - open bugs that are all silent wrong output with real Jinja: no `~` (#149), `and`/`or` return
    booleans (#146), numbers print as `8.` (#148), `default` broken (#114).

  Forking it would touch nearly every line.
- **ocaml-mustache** is well engineered: `{ loc; desc }` nodes, structured located errors, an AST
  printer and a strict mode. But Mustache cannot express components or index pages, and the package has
  been dormant since 2024. Its engineering is the model to copy.
- **The other OCaml packages:**
  - EML, pla and mlx compile templates into the binary;
  - xtmpl (GPL) and weberizer are XML or HTML only;
  - liquid_ml and handlebars-ml have no positions and reparse on every render.
- **MiniJinja** (Rust, 3.1.0, Apache-2.0, about 1.6 MB, very active) renders well.
  - Its C interface exposes no AST, positions or variable list.
  - The parser API it does have is explicitly unstable and drops comments.
  - It reports undefined names only while rendering.
  - `undeclared_variables` ignores includes and carries no positions.
  
  We would still write our own parser and analysis, and rendering through it would put two parsers that
  can disagree into production.
- **Others:**
  - Tera 2: no public AST, and its macros differ from Jinja.
  - Inja and Jinja2Cpp: C++ glue and no variable listing.
  - Go Jinja ports (gonja, pongo2): weaker.
  - Askama: compile-time only.
- **No reusable formatter or linter exists.** djLint is pattern-based and GPL. The Prettier Jinja
  plugin swaps template tags for placeholders. Shopify's `liquid-html-parser` builds one AST of HTML
  and template nodes together, and it is the design reference for our formatter.

#### The implementation

- **Hand-written lexer and parser**, not menhir.
  - Jinja lexing is modal: text, tag, expression, raw, and trim markers that eat neighbouring whitespace.
  - Recursive descent with Pratt parsing for expressions gives messages like "expected `%}` after
    `for x in items`" directly.
  - It resyncs at the next `{%`, so the linter can report several errors at once.
- **Every node carries its location** (`{ loc; desc }`), and errors are structured variants with
  locations, rendered with rule ID, message and fix.
- **Comments and raw text stay in the AST**, so the AST printer is the formatter.
- **Parsed once per load and rendered by a tree walk** into a buffer. No global state; parallel pages
  share the parsed templates read-only.
- **Rough size**: 2.5–3k lines plus tests, using only the stdlib.
  - lexer about 350, AST about 120, parser about 600
  - scope analysis about 250, renderer about 450
  - values and filters about 350, escapers about 150, formatter about 300
- **A native fuzz target**, as lfm's rules require for parsers of author input.
- **The promise to agents is that an accepted template means what it means in Jinja.**
  The default suite now checks that promise against MiniJinja 2.24.0. Dune builds the separate
  `native/rust/oracle` crate offline with its own lockfile. One child handles all template and
  JSON context pairs, framed as JSON lines. A missing tool or crate fails the test.
- **Outside the subset is an error with a positioned fix**, never a silent divergence. Example:
  "`.items()` isn't supported; loop with `for k, v in x | items`".
- The regression cases cover jingoo issues #144–#152, including explicit refusals for constructs
  outside the subset. The counts and comparison rules appear under Testing in 5.5.

### 5.2 What a template can see — Decided (2026-12-06)

**A page template sees exactly `page` and `site`. A component sees its inputs and `site`.** The only
other names are Jinja's own (`loop`, `caller`); lfm adds no functions (5.4). This is the pair agents
know from Jekyll, Eleventy and Hugo, and it matches the structure: `lfm-root.json` is the site, and
`lfm.json` merged over it is the page.

#### The config is the data

- **Any key in `lfm.json` is readable.** `"hero": {"headline": …}` is `{{ page.hero.headline }}`.
  Keys in `lfm-root.json` reach every page through the merge (section 2), so a shared value like a brand
  name needs nothing extra.
- **No `data` key and no `data/` folder in pages** (printable data stays, 6.6). One file per page holds everything it says. Large or
  generated data files may return if a real need appears; most of what anonyfox.com generated per page
  was cross-page data, which `site.pages` now provides.
- **lfm's own keys are a small, fixed, documented set** (`title`, `description`, `url`, `offers`,
  `social`, …). The complete table of lfm's keys is written with the schema (section 15, step 2).
  - Using one means lfm's meaning.
  - A new lfm key is rare and ships as a breaking change with a migration note.
- **lfm's keys** (Decided 2026-12-06, written with the schema in `lib/site/schema.ml`, which is the
  reference): `title`, `description`, `language` (required); `url` (the base URL, https; required for a
  standalone page, root-only in a site); `trailingSlash` and `assets` (root-only); `intensity` (raise
  only); `offers` (named offers: `sku`, `name`, `checkout`, `price {amountMinor, currency}`, `stripe`);
  `social {x}`; `socialImage {src, alt}`; `seller {name, imprint}`; `jsonld`; `budgets` (lower only);
  `rules` (rule ID to `off`/`warn`/`error`, raise only); `copyBans`, `copyRequires`, `copyAllow`;
  `deliverables`. The Go keys under `build.validation.*` move to the top level (`budgets`, `rules`,
  `copy*`); `data`, `urls`, `links`, `footer` and `build.assets`/`build.browserData` are gone (sections
  2, 4, 5.2, 15).
- **Unused keys are reported.** A key that neither lfm nor any template reads is a warning with the
  nearest real name as the fix ("`descripton` is never read; did you mean `description`?"). This replaces
  an unknown-key check, and it also finds stale content nobody renders.

#### `page`

- The current page's effective config (section 2) plus derived fields:
  - `page.path`: where the page is served, for example `/blog/beating-the-average/` (section 4). Under
    a base URL with a path (`https://x.dev/docs`) it carries that path: `/docs/blog/beating-the-average/`.
    Links, the link check and the sitemap all use this one form; a root path outside the base path is
    another site on the same host and must come from the config like any external URL
  - `page.url`: the absolute URL, standalone or in a site
  - `page.parent` and `page.children`: from the folder structure
  - `page.ancestors`: for breadcrumbs
- **Derived names are reserved** (`path`, `parent`, `children`, `ancestors`); setting one in config is an
  error at its key. `url` is the exception: in config it is the base URL (section 2), and `page.url` is
  the base URL's origin plus `page.path`.
- A template written for a standalone page works unchanged inside a site, because `page` already holds
  the inherited values.

#### `site`

- The root's config plus `site.pages`: every page in path order, each with the same shape as `page`.
  `site.url` is the base URL as lfm reads it, without a trailing slash; a page's own address is its
  `url` (`page.url`, `n.url`), never `site.url ~ n.path`, which repeats a base path.
- Index, category and "related" lists are filters over it:
  `site.pages | selectattr("category", "eq", "essays")`.
- A standalone page is a site of one, so `site` always exists with the same meaning.

#### Components

- A component's inputs are its free names, minus `site` and Jinja's own names.
- Reading `page` in a component is an error whose fix is to pass the value as an input. Section 3's rule
  ("only its inputs and the site's config") is enforced by the language, and every component's
  dependencies are exact.

#### The contract

- **The values are the schema.** Every value a template reads is concrete JSON at build time, so every
  path is checked before rendering, with no type declarations. Example: "`page.hero.title` doesn't exist
  (`pricing/lfm.json`); `hero` has `headline`, `image`". Inside a loop, the element's shape is what all
  elements share.
- **Absence is the only "optional", and `if` is the only guard.**
  - Reading a missing value is an error, except under `if x` or `x is defined`.
  - The merge treats `null` as "remove", and the effective config never contains `null`: a key exists or
    it doesn't.
  - A component's optional input is passed as `none` and guarded the same way.

### 5.3 Components in templates — Decided (2026-12-06)

#### Calls

A component is called like a Jinja macro, with named arguments only:

```jinja
{{ card(title="Pricing", href="/pricing/", image=page.hero) }}
```

- **Every component is in scope by name in every template**, with no import.
- **Arguments must be named.** Inputs are inferred, so no declared order exists for positional arguments.
- **"Inputs plus `site`" is plain Jinja semantics.** A Jinja macro sees only its arguments and globals,
  never the caller's variables, so section 3's rule needs no lfm-specific scoping.
- **For the oracle**, each component becomes a macro with its inferred inputs, imported automatically,
  and MiniJinja renders the identical program.

#### One slot

Markup is passed through Jinja's `call` block, and the component places it with `{{ caller() }}`:

```jinja
{% call card(title="Pricing", href="/pricing/", image=none) %}
  <p>Everything included.</p>
{% endcall %}
```

- **The check runs both ways.** A component that uses `caller()` must be called with `{% call %}`, and
  one that doesn't use it must not be.
- **More than one region is composition**: pass the parts as inputs, or split the component. Jinja has
  one slot; named slots would leave the subset.

#### Input inference

- **An input is any name the component reads that it does not bind itself.**
  - Bound names: `set` and `for` targets.
  - Not inputs: Jinja's `loop` and `caller`, and lfm's `site`.
- **Control flow is ignored.** A name read only inside `{% if %}` is still an input, so every call states
  every input; "optional" means passing `none` (section 5.2).
- **A name is either an input or a local throughout the component, never both.** Reading a name and
  setting it elsewhere is an error. This keeps Jinja's loop scoping (a `set` inside a loop is gone after
  it) out of agents' way.
- **Paths give shapes.** A component reading `image.src` and `image.alt` requires every call's `image` to
  have both, checked against the real values, or the shape all elements share inside a loop.
- **Calls are checked both ways**, with both locations in every message:
  - a missing input is an error;
  - an argument the component never reads is an error (typos, stale arguments).

#### Components are the only reuse mechanism

- **The subset has no `macro`, `include`, `import`, `from`, `extends` or `block`.**
- Repetition within a page is a `for` loop over its config values.
- Anything reusable is a component. A standalone page that needs one becomes a site of one (section 1).
- One mechanism gives one dependency graph and one way for agents to do it.

#### Names

- **Component folder names are Jinja identifiers**: `[a-z][a-z0-9_]*`, snake_case as LLMs expect from
  Jinja. They are not URLs, so the slug rule does not apply. A hyphen is an error with the snake_case
  spelling as the fix.
- **A name that clashes with `page`, `site`, `loop`, `caller` or a filter is an error.**
- **No dynamic dispatch** (no component chosen through a variable), so the call graph is fully static.

#### What rebuilds versus what ships

- **Dependencies are static.** Every call in a template counts, even in a branch not taken, so the dev
  server and the agent hook never miss a page.
- **Shipped CSS and JS are exact.** A page ships `card.css` and `card.js` only when `card` actually
  rendered on it. Rendering records calls anyway, so this costs nothing.

### 5.4 Expressions, tests, filters and functions — Decided (2026-12-06)

A construct is in the subset only if all three hold:
- Jinja2 and MiniJinja give it the same meaning.
- It can be type-checked against the real values before rendering.
- A landing page actually needs it.

Everything else is an error with a fix, never a silent divergence.

#### Expressions

- **Literals:**
  - strings in `"…"` or `'…'`
  - integers and floats as in JSON (`8` is an integer, `8.0` a float)
  - lowercase `true`, `false` and `none`
  - lists `[a, b]` and maps `{"src": x, "alt": y}`, for structured component inputs
- **Access:** `a.b`, `a["key"]`, `a[0]`, and slices `a[:3]`.
- **Comparisons:** `== != < <= > >=`, `in`, `not in`.
- **Concatenation:** `~`, strings only.
- **Arithmetic:** `+ - * %`, numbers only. Remainders where floor and Euclidean integer
  division or floor and truncating float division disagree get a positioned error. Use positive
  operands or compute the remainder in config.
- **Portability:** Write Unicode characters directly instead of `\U` escapes. Test membership
  in text with text. When ASCII and Unicode case folding give different sort orders, use
  `sort(case_sensitive=true)` or pre-sort the list. The build generates the Unicode case table
  from the pinned Rust standard library, independently of the native engine archive.
- **Inline if:** `a if cond else b`; the `else` is required.
- **Dropped:**
  - `/`, `//` and `**`. `/` always yields a float (`10/2` prints `5.0`), and pages do not need division.
  - `and`, `or` and `not` outside conditions. They return an operand, so `x or y` would be a hidden
    default. In `if`, an inline-if condition or a test they are fine; elsewhere the fix is
    `x if cond else y`.
  - Method calls such as `.items()` or `.upper()`; the fix names the filter.
  - `+` on strings; the fix is `~`.
  - `True`, `False` and `None`; `lfm fmt` lowercases them.

#### Statements and loops

- **Statements:**
  - `if`/`elif`/`else`
  - `for … in …` with an optional `{% else %}` for the empty case
  - `{% set x = expr %}`
  - `call` (section 5.3)
  - `raw`, comments, and whitespace trimming `{%- -%}`
- **Dropped:**
  - `for … if`; filter with `selectattr`, which keeps `loop.last` and the counts right
  - block `set`, `with`, `filter` blocks and `do`
  - `break` and `continue`
  - `namespace`
- **`loop`:** `index`, `index0`, `first`, `last`, `length`. No `cycle()`, `changed()` or `depth`.

#### Tests

- `defined`, `none` and `eq` (inside `selectattr`/`rejectattr`), each with its `is not` form.
- `defined` guards absence (5.2); `none` is for optional component inputs (5.3).

#### What can be printed

- **Only strings and numbers.** Printing a boolean, `none`, a list or a map is an error. Jinja2 prints
  `None` where MiniJinja prints `none`, and lists print as Python reprs (jingoo #147). The ban removes the
  divergence and catches the mistake before rendering.
- **Config strings are always text and always escaped.** There is no `safe`, so config can never inject
  markup. Prose and markup live in HTML (5.6).

#### Filters

Fifteen filters. Each is in both Jinja2's and MiniJinja's core and has a checked type.

| Group | Filters |
| --- | --- |
| Text | `lower`, `upper`, `trim`, `replace(old, new)` |
| Lists | `length`, `first`, `last`, `join(sep)`, `reverse`, `sort(attribute=…)`, `selectattr(attr, test, value)`, `rejectattr(…)`, `map(attribute=…)` |
| Maps | `items` (`for k, v in m \| items`) |
| Embedding | `tojson` (`data-*` attributes) |

- **Type errors come before rendering**, for example "`join` needs a list; `page.tags` is a string
  (`blog/x/lfm.json:7`)".
- **Not included:**
  - `default` (section 3) and `safe` (above)
  - `escape`, which is automatic (5.5)
  - `title` and `capitalize`, whose edge cases differ between implementations
  - `truncate` and `wordcount`, which are not core in MiniJinja
  - `groupby` and `batch`
  - `int`, `float` and `round`

#### Functions: none

- **lfm adds no functions** (printables are the one exception, 6.6 Printables). Templates are Jinja plus
  the fifteen filters. Links are plain hrefs checked
  against the page graph (section 4; this replaced a first decision for a `url()` function).
- **No `style()` or `script()`.** A page's own CSS and JS are found by file name, like a component's,
  and bundled through esbuild, which also resolves npm `import`s. The names are decided in 5.6.
- **No asset function. One rule: a relative path resolves from the folder of the file it is written
  in.**
  - In a page's HTML, from the page folder; in a component, from the component folder; in CSS, through
    Lightning CSS.
  - In config, from that config file's folder, using the origin every merged value carries (section 2).
    An image set in `lfm-root.json` resolves from the root.
  - The build emits each file once, content-hashed, under `/_assets/` or inlines it (6.2), and adds
    dimensions and responsive variants in the assemble stage, listed in the build report.

#### Open, deliberately

- **Localised dates and formatted prices.** Jinja has no locale formatting.
  - Prices: derived from the offer's `price` (section 2, Offers).
  - Dates: a `date(style)` filter (`short`, `long`, `iso`, in the page's `lang`), added only when the blog
    skill needs it.

### 5.5 HTML awareness and escaping — Decided (2026-12-06)

#### Which files are templates

- **A page's or component's own `.html`, `.css`, `.js` and `.svg` files are templates.** npm code,
  fonts, images and other binaries never are.
- **CSS, JS and SVG ship once per page**, while a component can be called many times with different
  inputs. So:
  - a page's CSS, JS and SVG see `page` and `site`;
  - a component's CSS, JS and SVG see `site` only, and only its HTML sees its inputs;
  - per-call variation goes through the HTML, typically a custom property:
    `<div class="card" style="--accent: {{ accent }}">` with `card.css` reading `var(--accent)`;
  - a component's inputs are the free names of its HTML (5.3). An input read in its CSS or JS is an
    error with the custom-property fix.
- **A literal `{{`, `{%` or `{#` in hand-written JS or CSS** (minified `class A{#x=1}`, say) fails
  loudly as a template error. The fix is `{% raw %}`. npm code is never templated, so this stays rare.

#### Escaping follows the context

Every expression is escaped for where it lands. There is no filter to remember and no `safe`.

| Where the value lands | What happens |
| --- | --- |
| HTML text, quoted attribute values, `<title>`, `<textarea>` | HTML-escaped (`& < > " '`) |
| URL attributes (`href`, `src`, `action`, `srcset`, …) | Scheme checked: relative, `#`, `http(s)`, `mailto` and `tel` pass; `javascript:` and anything unknown is an error |
| `.js` files, inline `<script>`, JSON-LD | Printed as a JSON literal (`const brand = {{ site.brand }};` gives `"Acme"`); `<` becomes `\u003c`, so `</script>` can never close the tag early |
| `.css` files, inline `<style>`, `style="…"` | Printed as is; a value containing `; { } " ' \ < >` or a line break is an error with the custom-property fix |

**Errors where escaping cannot make a value safe:**
- an expression inside a JS or CSS string literal (`'{{ x }}'`); the fix is to drop the quotes in JS
  (the value is already a literal) or to use a custom property in CSS
- an expression in an `on*` attribute; the fix is to move the handler into the page's JS
- an expression in a tag or attribute name, in an unquoted attribute value, or in an HTML comment

Printing JSON literals in JS is MiniJinja's own behaviour for `.js` files with JSON escaping: standard,
not ours.

#### The template parser reads HTML structure

- **What it reads**: tags, attributes and the raw-text elements `script` and `style`, enough to know each
  expression's context. It does not build the HTML5 tree; the output checks run on the typed tree
  the renderer emits (6.1), and html5ever serves foreign pages and the test oracle.
- **A block (`if`, `for`, `call`) holds whole elements or whole attributes**, as Shopify's
  liquid-html-parser requires.
  - `{% if x %}<div>{% endif %}…</div>` is an error.
  - `<a href="…" {% if x %}target="_blank"{% endif %}>` is fine.
- **Every non-void element is closed explicitly and nested properly.** Today's "parses without browser
  repairs" moves into the source, and its error points at the template line.
- **A properly nested tree of HTML and template nodes can always be printed back out**, which is what
  makes `lfm fmt` possible.

#### Testing

- **The language oracle is built.** The renderer and MiniJinja 2.24.0 both run with escaping
  off. Literal HTML stays verbatim. The comparison uses the page checker and the real evaluator,
  including scopes, calls, loops, filters and printing. MiniJinja keeps the final newline and map
  insertion order and uses strict undefined values. Its instruction limit bounds malformed or
  oversized inputs. A MiniJinja error on any accepted input fails the test, as does a single
  differing byte. Every lfm rejection must carry a line, column and fix.
- The initial run covered 10,793 pairs. The shared fuzz generator supplied 4,096 seeded inputs.
  The corpus collector in `test/tmpl` found 3,300 fixture files, literals and fragments, each
  tested with two contexts. Another 26 cases cover jingoo #144–#152, 19 cover language edges
  and all 26 complete generator blocks must render with both contexts. Of those pairs, 8,501
  rendered and matched. The remaining 2,292 received positioned fixes.
- **Escaping by context is ours**, so it has its own exhaustive tests, one per context, and a fuzz target
  that tries to break out of each.

### 5.6 File naming, and no Markdown — Decided (2026-12-06)

#### A page's files have fixed names

```
pricing/
  lfm.json      config; its presence makes the folder a page
  page.html     the template (required unless every deliverable sells only through shops, 6.6)
  page.css      CSS entry, through Lightning CSS (init writes it; empty ships nothing)
  page.js       JS entry, through esbuild (init writes it; or page.jsx / page.ts / page.tsx)
  public/       copied verbatim to the page's output folder (6.2, Fixed-URL files)
  concept.md  research/  deliverables/ …   phases and deliverables
  hero.jpg …    any file, shipped only when referenced
```

- **Fixed names keep pages portable.** A page changes folder name with its URL, or moves into or out of a
  site, without any file inside it changing (section 1).
- **`page`, not `index`.**
  - A source `index.html` would look like the built `index.html`, and agents would edit the output.
  - `index/index.html` is noise.
  - `page.html` says what the file is, as `card.html` does for a component.
- **Components keep their own name** (`card/card.html`, `card.css`, `card.js`; section 3). Their folder
  name is their call name, so renaming one is an API change, and renaming its files goes with it. Pages
  are addressed by path, components by name.
- **CSS and JS files are entries only.** Other `.css` or `.js` files count only when an entry imports
  them; nothing is collected from the folder.
- **npm packages** resolve through esbuild's usual walk up to `node_modules`, so one `package.json` at
  the site root serves every page. lfm never runs npm.
- **No required `assets/` folder.** Any file is referenced by a relative path (5.4) and ships only when
  referenced, so research, concept and drafts can never leak into the output. `assets/` is a convention,
  not a rule.
- **One `AGENTS.md` and `CLAUDE.md` per site**, at the root, written by `lfm init`. anonyfox.com
  carries 135 copies today.

#### No Markdown in pages

- **All prose is HTML in `page.html`, blog posts included.**
  - One language, no conversion step.
  - Components and interactive elements work inside a post like anywhere else.
  - The structure checks and `lfm fmt` cover all of it.
- **No `page.md`, no `page.content`, no `markdown` filter.**
- **Config strings stay plain text**, always escaped (5.4). The one exception is the `jsonld` key
  (5.7), whose strings are templates rendered in the JSON context. The division:
  - **Facts go in config**: titles, descriptions, prices, names, dates, URLs, and whatever a listing
    reads from `site.pages`.
  - **Prose and markup go in HTML**: emphasis, links, anything with structure.
  
  Copy that needs a link belongs in the template, not in a JSON string.
- **The filter set stays at fifteen**, all of them Jinja core, and no Markdown library joins the
  dependencies.
- **Deliverables** (books, decks, documents) stay in Markdown (6.6): they are products in their own
  formats, not web pages, and get their own parser (6.6, Markdown).

### 5.7 JSON-LD in the config — Decided (2026-12-06)

Today: a `jsonld` key in `lfm.json` with `{{.x}}` string references; handwritten blocks in the template
are an error (`jsonld.block`).

- JSON-LD stays where it is, in the `jsonld` key of `lfm.json` (and of `lfm-root.json` for the site's
  organisation and website, inherited like any key). No extra file.
- The template engine renders the strings of `jsonld` before lfm reads them, in the JSON context: a
  string holding text with `{{ page.title }}` gets the value spliced in and escaped; a string that is
  exactly one expression (`"{{ page.offers.book.name }}"`; a price needs the price derivation of 5.4, Open) becomes that value with its JSON type. The
  checks of 5.2 apply: every path read must exist with the right shape.
- This is the only key whose strings are templates; every other config string stays plain text.
- lfm emits the result into `<head>`; a handwritten `<script type="application/ld+json">` stays an error,
  so there is exactly one source. `jsonld.empty` keeps its meaning; a missing path is a
  `template.bindings` finding (5.2).

## 6. Build model — Decided (2026-12-06)

Performance here is easy to lose and hard to win back. The implementation is not to be rushed: every
stage is measured against the budgets before the next one is built on it.

### 6.1 The pipeline and the rule library

**Eight stages, pure in the middle:**

```
discover → load → analyse → render → bundle → assemble → check → publish
   IO        IO      pure      pure     native    native     pure       IO
```

1. **Discover**: classify every folder by the section 1 rules. Binary files are only stat'ed until
   something references them.
2. **Load**: read and parse every text source (config, templates, CSS, JS, SVG), merge config, and infer
   component inputs.
3. **Analyse**: the static checks before rendering (5.2–5.5), with every error from every page in one
   report. A page with errors here is not rendered.
4. **Render**:
   - pages: their HTML, CSS and JS, once each;
   - component CSS and JS: once per site, since they see only `site` (5.5);
   - each page records the components it actually rendered.
5. **Bundle**: CSS through Lightning CSS, JS through esbuild.
6. **Assemble**: file references, images (6.2), favicons, resource hints, inlining (6.2). Every automatic
   repair is listed in the report.
7. **Check**: the rule catalogue per page, then site rules once.
8. **Publish**: only if the whole run has no errors (6.3).

**Parallelism and native calls:**
- **Per-page stages run on `lfm_par`'s pool of domains**, with parsed templates, config and page graph shared read-only.
  There are no locks in the hot path.
- **Batch native requests by tool.** esbuild bundles entries together so pages share chunks.
  Lightning CSS processes stylesheets in parallel; lfm's own `@import` bundler
  (`native/rust/src/css/bundle.rs`) parses a text imported by many pages once. When parsing uncovers new inputs, the engine
  returns the names it needs. OCaml sends another frame with the recorded bytes or negative
  answers. Each round must add at least one answer. The OCaml runtime lock is released during
  each native call.
- **Determinism**: everything is sorted before it is emitted, and names are content hashes. Output bytes
  never depend on scheduling.

**One tree from render to publish:**
- The renderer knows the HTML structure (5.5), so it emits our own typed tree, never a string.
- The assemble repairs and all checks work on that tree, and it is serialised once.
- A fuzzed property test (parse ∘ serialise = identity) proves the shipped bytes are the bytes checked,
  so there is no reparse.
- The full HTML5 parser (html5ever, 6.5) serves `lfm check` on foreign pages and is the test oracle.

**The rule library**, designed against what the Go version taught us. There, rules are not fused, 49 call
sites compile a selector and walk the whole tree each time, assemble walks the tree about 12 times, there
are six CSS parsers, 25 flag-guarded analyses sit on one object, and severity is hard-coded at report
sites.
- **Facts and rules are separate layers.**
  - A fact (the tree, the style model, text segments, links, images, fonts, JSON-LD, commerce) is computed
    once per page by one module with explicit inputs.
  - Facts are typed lazy values, forced only when an enabled rule needs them. There is no central object
    and there are no flags.
- **One walk for all element rules.** A rule registers handlers by tag. The engine walks the tree once
  and dispatches through an array indexed by interned tag, using pattern matching instead of selector
  strings. Whole-page questions go through facts.
- **One CSS parser for bundling, Lightning CSS; one cascade for checking, Stylo.** Decided by the
  owner (2026-12-06), superseding the earlier plan of a style model built from Lightning CSS's
  description: the style model is Blitz's Stylo cascade (6.5, section 13), so every rule reads the
  values a browser computes, at the three viewports, in light and dark. No second cascade exists.
- **The catalog is data.** Each rule is a record: id, summary, help, default severity, required, scope
  (template, page, site, project) and its function.
  - Each family is one module with a static list.
  - The engine applies config levels (tighten only, section 2).
  - A rule never picks its severity; a warning and an error for one concern are two rules.
- **Site rules read per-page summaries** (title, canonical, links, fragment ids, JSON-LD identities), not
  trees, so memory stays flat as sites grow.
- **Small modules**: one file per fact and per family, at most about 300 lines each.

**Findings point at the author's file.** The renderer keeps a map from output positions to template
positions, so findings from esbuild, Lightning CSS and the checks name the line the author wrote.

**`lfm dev`** keeps the loaded site and per-page stage results in memory and reruns only the pages the
dependency graph names (section 3); the agent hooks ask it (sections 8 and 9). The one-shot CLI runs
everything.

#### Rule IDs carried over — Decided (2026-12-06)

- Retired, each answered with its replacement when found in config: `links.literal` (internal links are
  plain hrefs now), `template.browser-data` (JSON literals in `page.js`), `release.browser`,
  `release.lighthouse`, `release.pending`, `release.validate`, `lighthouse.run`, `book.pdf` (no Chrome).
- `links.registry` survives as part of `links.declared`: an external URL typed into visible copy is
  still reported.
- Renamed: `release.layout` → `layout.*` (one ID per finding kind), `release.runtime` → `script.*`,
  `release.critical` and `release.css` (required) → `critical.*`; the `template.*` IDs are reassigned to
  the Jinja errors (syntax, structure, bindings, render, value, empty, unused), required ones stay
  required. `template.unused` is a component no template calls, in any branch, reported when the whole
  site compiles; an argument a component never reads is `template.bindings`. `template.inactive` is
  retired: Go lfm needed it because it skipped branches not taken, and here every branch is checked
  against the real values (5.2), so the only meaning left, "a branch no page takes", would warn on the
  `if` guards and loop `else` branches this design asks for.
- `bundle.warning` (esbuild and Lightning CSS warnings) → `assets.warning`, so `bundle.*` means only the
  bundle deliverable.
- `design.media` keeps its text-wall check; its immersive half becomes `intensity.section`.
  `design.motion` reads the intensity (restrained and balanced moment counts; immersive pages are judged by
  the contract).
- `build.stale` stays: `lfm check` on a site's output compares its digest with the sources.
- Implemented (2026-12-17): each family records its own former IDs beside its rules: `Rule.rename`
  (one successor), `Rule.split` (several, each taking the level config gave the old ID) and
  `Rule.retire ~why` (no successor, the reason as a sentence). Config naming one is `config.unused`
  with the successors or the reason; `lfm migrate` writes the level under each settable successor;
  `lfm rules <old-id>` explains it. Beyond the above: the product families' `.listing` and
  `.channels` are `deliver.listing` and `deliver.shops`; `book.copy` is `book.reader`,
  `book.machine` `copy.machine`, `book.value` `book.sources`, `book.images` `book.cover-quality`,
  `book.open` `concept.open` (which now reports `Open:` lines in a product's plan and every
  listing.md too); `printable.concept` is `printable.config`, `printable.layout` splits into
  `printable.overflow` and `printable.safe-margin`; `book.fonts`, `book.layout` and
  `footer.duplicate` are retired. A test holds every one of Go lfm's 172 IDs to a rule or a former
  ID.
- Every new check in sections 1–14 gets an ID in the catalogue when it is implemented.

#### What assemble also does — Decided (2026-12-06)

Carry over as they are:
- X tags (`twitter:card`, `title`, `description`, `site`, `creator`) filled in the crawler prefix;
  `og:image:width`/`height` from the real file; `socialImage.alt` (`og:image:alt`).
- The identicon favicon when no icon is given.
- Authored `<script>` and `<link>` tags merged into the asset graph, scripts moved to the end of
  `<body>`, `data-lfm-classic` for UMD, `<template>` content bundled dormant, inline `style=""` minified,
  `page.jsx`, `page.ts` and `page.tsx` entries, CSS modules.
- HTML compaction in the one serialiser: comments leave the tree before the checks, and attribute
  values lose their quotes where HTML reads them the same (never on an element written with `/>`).
  Text and white space are never touched: CSS `white-space` can make indentation visible. The oracle
  proves every page by parsing what ships; a page whose compact form would read differently ships
  plain with `html.compaction`, an lfm bug to report.
- Sticker, Farcaster and player images keep their format and size (no crop, no WebP).
- The source boundary: no symlinks out of the site, `<base>` forbidden, reserved IDs.
- The deployment manifest in `--json` (`files` with name, bytes and SHA-256).
- `data-lfm-shared` becomes unnecessary: output of `_shared` components is excluded from the cross-page
  copy rules by construction.
- `template.empty`: a value that renders empty, or a loop with nothing to loop over and no `else`, is a
  warning.

### 6.2 Images and assets

The author writes plain `<img src="./hero.jpg" alt="…">`. The assemble stage makes it right and lists
what it did. Go lfm today does nothing to pixels; fennec links libwebp but ignores EXIF orientation and
colour profiles.

**Raster images:**
- **WebP only.** It has 97.3 % support (November 2026) and is the real libwebp/cwebp encoder.
  - AVIF is left out because its tooling is expensive (rav1e, assembler toolchains, slow encodes).
  - JPEG XL is at 77.7 %; revisit in 2027.
  - There is no `<picture>` and no fallback format: the author's `<img>` gets a WebP `src` and `srcset`.
- **Widths come from HTML semantics, not a layout engine.**
  - `<img width="600">` gets 1× and 2× candidates.
  - A fluid image needs the author's `sizes`, and candidates are chosen from it (steps from about 480 to
    2400 px), never wider than the source.
  - A responsive image without `sizes` is a warning with the fix.
- **Correct by default:**
  - EXIF orientation applied;
  - colour profiles converted to sRGB (moxcms);
  - all metadata stripped (GPS, camera serials);
  - premultiplied-alpha Lanczos resizing (fast_image_resize, about 5× the `image` crate's own resize).
- **No quality settings in config.** WebP q78 at method 4 is the fixed default, held by a
  perceptual-quality test.
- **One native call per image** returns every width, decoding the source once.

**Social images:**
- `og:image` is a raster file (cropped and encoded to a 1200×630 mozjpeg JPEG) or an SVG template.
- An SVG template is a Jinja template seeing `page` and `site` (5.5). The share card is the one SVG in
  `_shared/` rendered once per page with that page's `page`, the single exception to 5.5's component
  rule; resvg rasterises it with the site's fonts, so one template yields a card per page.
- This replaces Chrome screenshots of HTML cards.
- **Decided while building (2026-12-06).**
  - **The template.** `socialImage.src` names the share card, for a site conventionally
    `_shared/share.svg` in `lfm-root.json`. Each page's `<meta property="og:image">` prints it, and
    each page gets its own JPEG.
  - **Fonts.** resvg reads TrueType and OpenType, not WOFF2. The card's text uses `.ttf`/`.otf` files
    beside the template and in `_shared/` component folders. A card with text but no such font is
    `social.fonts`.
  - **Generated tags.** `og:image` gets the absolute URL from the site's `url`, plus
    `og:image:width`/`height` from the file that ships.

**Favicons from one source** (SVG preferred, or a PNG of at least 512 px):
- `favicon.ico` at 32 px, `icon.svg`, `apple-touch-icon` at 180 px;
- manifest icons at 192 and 512 px and a separate padded maskable icon;
- `/favicon.ico` at the site root, where crawlers look.
- **Decided while building (2026-12-06).**
  - **The source.** It is the page's first `<link rel="icon">`, otherwise the home page's, otherwise
    the identicon.
  - **What a page gets.** Each page gets the links it lacks; authored links are never doubled.
    - An SVG icon gets the ICO beside it for browsers without SVG favicons.
    - The apple-touch icon is opaque on white, because iOS fills transparency with black.
    - The maskable icon is padded to 70 % on white.
    - There is one manifest per source, named after the home page's title.
  - **Small sources.** A raster source under 512 px is `icons.small`.

**The linked stack**, about 4 MB added to the existing Rust staticlib:
- `image` to decode; moxcms; fast_image_resize;
- libwebp through `webp`/`libwebp-sys`;
- mozjpeg for social images; oxipng for icons; resvg for SVG.

Not needed: AVIF encoders (WebP only), libimagequant and libheif (no format here needs them).

**Bundling: one key, `assets`**, set in `lfm-root.json` or a standalone page's `lfm.json`:

| Value | What ships |
| --- | --- |
| `"dynamic"` (default) | Adaptive: inline what keeps the page fast and fully crawlable, files for the rest |
| `"compact"` | One HTML file per page, however large |
| `"efficient"` | No inlining: CSS, JS, images and fonts are files |

- **`dynamic` decides per asset, in order:**
  1. **Used by several pages → file.** Shared component CSS, esbuild's shared chunks, and images used
     across pages ship once.
  2. **Used by this page only and small → inline**, with today's defaults ported unchanged (about
     24 KiB raw per file). While the document is above its target (about 256 KiB), the largest inlined
     items move out first.
  3. **Everything else → file.**
  
  A light one-pager ships as one `index.html`; heavier pages and sites get files beside their HTML.
- **An inlined image is one variant**: a WebP data URL at the 2× width. `srcset` is for files only.
  `compact` inlines every image this way.
- **Files by nature, in every mode**, because a data URL cannot do their job:
  - `og:image`;
  - `/favicon.ico`, the apple-touch icon and manifest icons;
  - `download` targets, video and audio.
- **Checks do not depend on the mode.** The HTML-size warning and error (1.8 and 2 MB) and the 32 KiB
  crawler prefix for sharing tags still apply in `compact`. The mode decides what ships, never what is
  acceptable.
- **Files live in `/_assets/`** inside the output folder, which stays copy-and-ship.
  - Each file exists once per site, and the one prefix can be served as immutable.
  - It exists only when something ships as a file.
  - Hashed file names have extensions and page paths never do, so the two cannot collide.

#### Fixed-URL files and robots.txt — Decided (2026-12-06)

Today: `public/` is copied verbatim (`.well-known/`, verification files, `ads.txt`, `favicon.ico`,
robots and sitemap overrides) with collision errors; `robots.txt` is generated at the host root with the
`Sitemap:` line; a page in a subfolder gets a sitemap and no robots. 5.6 ("only what is referenced
ships") contradicts `public/`.

- `public/` in a page and `_public/` at a site root are copied verbatim to that folder of the output,
  the one exception to 5.6. Collisions with generated files are errors, except the defaults lfm
  generates at fixed URLs: a file in `public/` or `_public/` replaces `robots.txt`, `sitemap.xml` or
  `favicon.ico` (decided while building, 2026-12-06).
- `robots.txt` is generated at the host root with the `Sitemap:` line; a file in `public/` or `_public/`
  replaces it. The subfolder rule stays.

### 6.3 Reuse between runs: one cache, bounded by the site

Measured on an M5: WebP for one hero image at six widths takes about 0.4 s, and a page of ten images
several seconds on one core, more on CI. Images are the only work that does not fit the budget, so they
get a cache designed for it.

- **Where**: `.lfm/` at the site root, or in a standalone page. Dot-folders are ignored by the structure
  rules, like `.git`. Being project-local, it is visible, safe to delete, cacheable in CI, and never piles
  up on a machine.
- **What**: only outputs of expensive transforms: image encodes and rasterised listing images (6.6),
  each page's verified result (`.lfm/pages`, below), plus `.lfm/lock` (section 7, Inside), which
  serialises builds. Everything else runs in milliseconds and is never cached.
- **Verified pages** (decided 2026-12-21, C1): the in-memory result of a page (its findings, repairs,
  site summary and shipped bytes) is also written to `.lfm/pages`, with every file read it made and the
  digests of what it loaded. Its name hashes the run's ambient (the executable, the day, `LFM_*`, the
  options), the page's bytes, tree, config and concept. A new process uses it only when that name
  matches and every recorded read still holds, exactly as the memory memo decides, so a page answered
  from disk is the page verified now. The executable's identity is in every name, so a file another
  build or machine wrote (a committed `.lfm/`, say) is never read. The payload carries its digest: a
  damaged file, or one that cannot be read or decoded, is a miss, never an error. A
  profile's build keeps `.lfm/pages-<profile>`. After every compile of the whole site, errors or not,
  entries it did not use are deleted: one per page, about 20 KB each. A page answered from memory
  (`lfm dev`) still names its file, so a long dev session keeps the folder at one entry per page too;
  a compile of some pages only never sweeps. Everything a result depends on is either in its name or
  recorded as a read, so an edit from elsewhere between two processes (an editor, `git checkout`, a
  sync) is seen as the memory memo sees it in `lfm dev`; a new day or another lfm build misses every
  entry.
- **Key**: a hash of the source bytes, the operation and its parameters, and the encoder versions. Each
  entry is one file named by its hash. The public filename hashes the encoded bytes instead, so an encoder upgrade only renames images whose bytes change.
- **The index** (`.lfm/index`, decided while building, 2026-12-06): each source's digest and probe
  result, valid while its size, mtime and inode hold. An unchanged image is neither read nor probed
  again, so a warm compile does not grow with the photos' bytes. Like the cache, it keeps only this
  run's sources.
- **Size is bounded by the site.** After every successful full build, entries the build did not use are
  deleted. The cache never holds more than the current site's encoded images, with no age limit and no
  size cap to tune. Partial builds only mark entries; they never sweep.
- **No copies of large files:**
  - publishing hard-links images from the cache into the new output folder;
  - an asset of 64 KiB or more is hard-linked from the live output when its content-addressed name
    is already there; smaller files are written, which measured faster than linking them on a warm
    150-page site;
  - the new output is complete on its own, so a failed publish leaves the live one untouched;
  - disk use stays about 1× the site.
- **No `clean` command.** Deleting `.lfm/` is always safe; it costs one re-encode.

**Publishing:**
- The new output folder is built beside the old one and swapped atomically: `renameat2(RENAME_EXCHANGE)`
  on Linux, `renamex_np(RENAME_SWAP)` on macOS, through a small C stub. Then the old folder is deleted.
- The output folder belongs to lfm entirely; nothing this run did not produce survives.
- One error anywhere means nothing is published. Pages link to each other, so a partial publish would mix
  old and new.
- A targeted run (for example `lfm compile blog/x` in a site) uses the same swap, with everything outside
  the target hard-linked.

### 6.4 Reporting: only what is relevant

- **The human report**: findings (repeats collapsed), then the summary, Lighthouse and `next` lines of
  section 7, Output.
- **Stage timings** appear only when a budget in C1 is exceeded, and then only for the
  slow stage.
- **Encode work** appears only when it happened ("encoded 14 images, 3.1 s").
- **`--json`** carries the same information, structured, and nothing more.
- **Budgets are enforced** by a benchmark test in CI against a migrated production site, not through the
  report.

### 6.5 Quality checks beyond static analysis — Decided after the spike (2026-12-06)

Go lfm drives Chrome and Lighthouse for checks that caught real production problems. The demands stay;
the browser does not. Research on 2026-12-06 covered the Go inventory, embeddable engines, parsers and
browser-free audits.

#### The demands

| Demand | Why it exists (commits, changelog, skills) |
| --- | --- |
| Critical CSS | Render-blocking CSS delays first paint on phones; the kit page went from 1.7 s to 1.2 s FCP. Most of the history is determinism fixes (async fonts, image decoding, video frames). |
| Image hints | The hero must never be lazy and should get `fetchpriority`; everything below the fold loads lazily. This drives LCP. |
| Runtime probe | Uncaught exceptions, `console.error` and 404s that visitors hit on first load. |
| Frame-by-frame layout audit | Sideways scrolling, text under fixed or sticky layers, empty or half-faded screens in scroll scenes, text under 9 px, contrast on the real ground, split values ("49 €"), missing glyphs, a first screen without heading or control, motion that ignores reduced motion, content lost without JS. **The frames are also what agents review by eye** (implementation skill, round 4). |
| Lighthouse | FCP, LCP, CLS, TBT, Speed Index (serving compressed fixed misleading numbers). Accessibility and SEO overlap with lfm's static rules. |
| CPU, animation, device heat | **No check exists.** The skill requires transform and opacity only, pausable motion and off-screen video stopped; nothing verifies it. |

#### Tier 1: static, every build

Uses our tree, style model and font files.
- **Missing glyphs**: each text run's resolved font against that font file's character map. Exact, and
  faster than asking a browser.
- **Contrast where the background is known**: a flat colour on the element or an ancestor. Gradients,
  images and transparency are reported as "unknown", never "pass".
- **Cascade-level and DOM-level checks**: small text, hidden-from-everyone, and the accessibility checks
  that need only the DOM and cascade (names, labels, ARIA, landmarks, heading order).
- **Reduced motion in CSS, exactly**: every looping or long animation and every transform transition is
  neutralised under `prefers-reduced-motion`.
- **New CPU and animation rules**:
  - CSS (through Lightning CSS): animating layout properties; infinite animation without a reduced-motion
    guard; `will-change` overuse; `transition: all`.
  - JS: non-passive touch and scroll listeners; scroll listeners that read layout;
    `requestAnimationFrame` loops without a stop; `setInterval` under 100 ms. Measured in tier 3 as
    the scripts run (decided 2026-12-09), not read from a syntax tree: the engine sees every
    listener, timer and frame as registered, so dead code raises nothing and no parser is needed.
  - Media: video below the fold autoplaying (`perf.video`, static), and video a script plays that
    keeps playing off-screen (measured in the walk).
- **Performance estimates from the dependency graph** (every shipped byte and every render-blocking
  resource are known):
  - critical-path depth and render-blocking bytes;
  - FCP and LCP on Lighthouse's mobile settings (simulated slow 4G and CPU), feeding the Lighthouse scores
    below.

#### Tier 2: Blitz, linked in-process

Blitz (DioxusLabs: Stylo cascade, Taffy flex and grid, Parley text, Vello CPU raster; MIT/Apache) runs
headless and has no JavaScript, so it shows the page without JS: the baseline every page must hold.
- **Critical CSS**:
  - layout at the three viewports (phone 390, tablet 768, desktop 1440) gives the first-screen nodes, and Stylo gives their matched rules;
  - verification compares Blitz's own renders with and without the split;
  - fonts are local and nothing is asynchronous, so the result is deterministic, which removes the root
    cause of Go lfm's determinism fixes;
  - it runs only when CSS ships as a file and is large. Inlined CSS has nothing to split (6.2).
- **Image hints** from first-screen geometry.
- **Layout checks**:
  - overflow;
  - text covered by fixed layers;
  - split values from real line boxes;
  - first-screen heading and control;
  - empty stretches on pages without JS reveals;
  - contrast on rendered pixels, including over images (Chrome's version skipped images).
- **Frames** for visual review: the three viewports, kept in memory and served by `lfm dev` at
  `/_dev/frames/` (section 9); rendered only for pages whose output changed, so their cost follows the
  edit, not the site. Nothing is written to disk.
- **Engine gaps are closed, never designed around.**
  - The spike lists what Blitz lacks against our corpus: sticky, `overflow:auto`, container queries,
    subgrid, 3D transforms, partial filters.
  - Each gap is closed, either upstream in Blitz (open source, MIT/Apache) or in our own layer.
  - Until a gap is closed, findings in an affected subtree say plainly that the area is unverified, under
    a rule that names the gap. They are never silently passed and never reported as page bugs.
  - All are closed (2026-12-20, subgrid last; step 6, slice 5), so `layout.unverified`,
    `printable.unsupported` and `Frames.gap` are gone: a new gap brings them back.

#### Tier 3: JavaScript, in-process, in every build

Everything that needs scripts runs inside lfm. No browser is involved and no flag gates it.
- **Engine**: quickjs-ng (C, MIT, about 1 MB), linked. Page scripts run against a DOM bound to Blitz's
  document, so script changes reach layout, pixels and frames. Blitz's own example (Preact driving the
  Blitz DOM through Boa) shows the pattern.
- **A virtual clock.** Timers, `requestAnimationFrame`, transitions and animations advance in fixed
  steps of simulated time, never in real time. Checks are deterministic and take milliseconds, where
  Chrome's probe waited out real 200 ms windows. Nothing of the machine reaches a page: the date is
  fixed, `Math.random` is seeded, and local time is UTC (QuickJS would ask the machine's zone, so the
  same page read and laid out otherwise in Berlin than on CI, decided 2026-12-21).
- **What it checks**:
  - exceptions, `console.error` and failing local requests on first load;
  - JS-on versus JS-off (lost heading, lost content);
  - script-driven motion under reduced motion;
  - frames of JS-revealed and scroll-driven content;
  - empty stretches in scroll scenes;
  - the CPU and animation demand, measured: `requestAnimationFrame` loops that never settle, work per
    frame, listeners that read layout on scroll.
- **Measured metrics**: Lighthouse's Lantern (BSD-3-Clause, bundled) simulates FCP, LCP, CLS and TBT on the
  dependency graph we know exactly. Its CPU nodes come from the scripts' actual execution in QuickJS,
  scaled to the simulated device, so there is no trace and no browser.
- **Lighthouse scores, reported straight** (decided 2026-12-06): every build and every `lfm check`
  reports the four Lighthouse category scores for each page: performance, accessibility, best practices,
  SEO.
  - Performance uses Lighthouse's own metric weights and log-normal scoring curves on the Lantern
    metrics (FCP, LCP, TBT, CLS, Speed Index), with Lighthouse's mobile defaults.
  - Accessibility, best practices and SEO use Lighthouse's audit lists and weights, each audit answered
    by our DOM, cascade and pixel facts.
  - Findings keep today's form: a scored audit below 100 % or a metric outside the mobile good threshold
    is a warning `lighthouse.<audit-id>`, with the audit's guidance; `lighthouse.*` sets all levels.
  - The nightly Chrome oracle runs real Lighthouse on the corpus and holds every category within
    2 points; a larger gap fails lfm's own CI, never the user's build.
- **The DOM surface** is the part landing-page scripts actually use, not the whole web platform:
  - `querySelector*`, `classList`, `dataset`, `style`, attributes, events;
  - `IntersectionObserver`, `ResizeObserver`, `matchMedia`, `requestAnimationFrame`, timers;
  - Web Animations, `fetch` of local files, `scrollTo` and geometry reads.
  
  It is measured against a corpus of real page scripts. An API a script uses that is not implemented yet
  is reported as unverified, under a rule that names it, and is the next one to implement.
- **Chrome stays only as lfm's own fidelity oracle**: a nightly test compares our three tiers with Chrome
  on a corpus of pages. It is never part of the product and never something an agent runs.

#### Parsing

- **Pages we build** are checked on our own tree (6.1), with no reparse.
- **html5ever** (Rust, already linked through Blitz) serves:
  - `lfm check` on foreign pages;
  - the oracle for the tree round trip.

  Spec parse errors come with line numbers through the tree sink ("the browser would repair this").
  Selectors come from Stylo's `selectors` and URLs from the `url` crate (WHATWG), replacing Go's
  `net/url`; all three are in the binary already. lexbor was measured 2.8× faster (0.03–0.16 ms a page)
  and rejected: the difference is noise next to layout, and it would be a fourth parser (spike results
  above; decided 2026-12-06).
- **html5ever's output is converted into the same OCaml tree**, with positions in a side table, so one
  rule library runs on both.

#### Rejected

- **Servo**: it runs JS, but its API breaks monthly and SpiderMonkey's C++ build would join ours. Revisit
  later.
- **Ladybird**: no library API.
- **litehtml and NetSurf**: no grid.
- **Ultralight and Sciter**: licences.
- **WebKit WPE**: system dependencies.
- **Beasties-style critical CSS**: no viewport, so it keeps nearly everything on a long page.

#### The gate: the spike

Measure on lfm.cash and three anonyfox.com pages:
- **Blitz**: layout at three viewports, frames, and the linked size;
- **quickjs-ng with a minimal DOM bound to Blitz**: script execution with the virtual clock, on the
  corpus pages' real scripts;
- **lexbor against html5ever**: speed and positions on real pages (done: html5ever).

Nobody has published Blitz's per-page time or statically linked size, and lexbor's speed claims date
from 2016.

Tier 2 runs in every build or not at all; it is never moved behind a flag (C1). The spike
therefore has to show that Blitz fits the budget:
- one layout pass per viewport;
- pages in parallel;
- only pages whose output changed are laid out again in `lfm dev`, which the agent hooks ask.

Tier 3 (QuickJS and the DOM bound to Blitz) is measured the same way: the cost of running the corpus
pages' scripts with the virtual clock.

If something does not fit, the implementation is engineered until it does. No check is dropped,
weakened or moved behind a flag. The spike ran on 2026-12-06 (results below), and the owner decided
this section on that basis.

#### Spike results

Measured on an M5 (10 cores), 2026-12-06, Blitz 0.3.0-beta.6 with `floats` and `complex-scripts`, in
`spike/blitz-probe` (the spike's code is in the history, last at tag `v0.3.0`). Corpus: anonyfox.com `_index` (1,606 nodes, 90 KB CSS, 17 images), `cv` (1,584
nodes), `datenschutz` (569 nodes) and horizon `hochzeit` (959 nodes, 7 photos). lfm.cash's source is not
on this machine; these four stand in.

**Blitz: measured, fits.**

| Per page, three viewports | First measurement | After the fixes below |
| --- | --- | --- |
| hochzeit | 75 ms | 5.6 ms |
| datenschutz | 82 ms | 7.4 ms |
| cv | 182 ms | 20.0 ms |
| _index | 146 ms | 21.9 ms |

Breakdown after the fixes, heaviest page: parse with resources 3.4 ms; per viewport Stylo restyle
about 4 ms, Taffy layout about 1 ms, recording the paint commands 0.5 ms. One document per page is reused
across the three viewports (`set_viewport`, then `resolve`); its warm shaping caches make that faster than
three documents on three threads (16 ms wall). Pages run in parallel across cores instead.

What the fixes were (each is a patch to our vendored `blitz-dom`, to be offered upstream):
1. **No decoding twice.** Blitz decoded every image through the `image` crate (1–5 ms each, 31 ms for
   hochzeit's photos). The compiler already holds the pixels from its own image pipeline (6.2) and hands
   them over raw (`LFMRGBA8`, width, height, RGBA rows); Blitz takes them as they are.
2. **Fonts decoded once.** WOFF2 is decompressed once by the compiler and handed over as TrueType.
3. **Fonts registered once.** Every document registered its `@font-face` fonts into the shared font
   collection again, which invalidated every cached font query (the top of the profile). Registration
   is now keyed by bytes and descriptors and happens once per process.
4. **One font context for all documents**, without system fonts: 0.5 ms once, and the output depends
   only on project and bundled fonts (6.6, Deterministic).

Further results:
- **Frames are rendered only on demand.** A full raster costs 8–48 ms per viewport and grows with text,
  not with page height; at quarter scale 4–12 ms. The checks do not need it: pixel statistics (6.5 tier 2,
  section 13) are computed from the recorded paint commands (fills, gradients, shadows, glyph runs,
  images with their known pixels), 0.2–0.6 ms per viewport. Raster frames are made when `lfm dev` serves
  `/_dev/frames/` or a check needs pixels of a region.
- **Cold start.** The first document in a process pays about 6 ms of shaping initialisation (46 ms with a
  cold OS file cache); `lfm dev` pays it once, a hook compiling without it once per edit.
- **Fidelity.** The frames of all four pages match what a browser shows at a glance (layout, type,
  images, gradients); a systematic comparison with Chrome is the nightly oracle's job (6.5).
- **Size.** The probe (Blitz, Stylo, Taffy, Parley, vello_cpu, `image`) is 13.7 MB stripped.
- **lexbor against html5ever: html5ever wins by not being a new dependency.** On the four pages
  lexbor parses in 0.03–0.16 ms, html5ever (with its reference DOM) in 0.09–0.44 ms; node counts are
  identical. Both are noise next to 5–22 ms of layout. Blitz already links html5ever, Stylo's `selectors`
  and the `url` crate, so foreign pages parse with html5ever (line numbers through the tree sink), selectors
  come from `selectors`, URLs from `url`; lexbor is not linked. This changes the parsing plan below
  (decided 2026-12-06).
- **quickjs-ng with a DOM bound to Blitz: runs the real scripts, fits.** `spike/js-probe`:
  quickjs-ng 0.18 (through rquickjs), a thin JS DOM whose state lives in the Blitz document (about 20
  native calls: selectors, attributes, text, tree edits, inline style, geometry, computed style), and a
  virtual clock that runs timers, `IntersectionObserver`, `ResizeObserver`, scroll events and
  `requestAnimationFrame` frame by frame. All four pages' scripts run without errors: the anonyfox.com
  kit (18 KB module) and horizon's inline script. Per page and viewport, five virtual seconds at 60
  frames while scrolling the whole page:

  | Page | Script execution | 300 frames | DOM mutations | Forced layouts | All script work |
  | --- | --- | --- | --- | --- | --- |
  | hochzeit | 0.25 ms | 1.0 ms | 9 | 1 (0.07 ms) | 2.1 ms |
  | datenschutz | 1.0 ms | 2.3 ms | 6 | 1 (1.7 ms) | 4.3 ms |
  | _index | 1.1 ms | 0.5 ms | 2 | 0 | 2.8–3.3 ms |
  | cv | 7.4–8.6 ms | 8.6–18.7 ms | 74 | 4 (11–20 ms) | 17–28 ms |

  - Under `prefers-reduced-motion` the same scripts do measurably less (cv: 71 mutations and 2 forced
    layouts instead of 74 and 4): exactly the signal the reduced-motion rule needs, without a browser.
  - The gaps the pages hit were `document.referrer`, reflected attributes (`value`, `checked`…), `URL`,
    `URLSearchParams` and `console`; quickjs-ng has no `URL` and no `Intl` (horizon uses `Intl`). The
    product binds `URL` to the `url` crate; `Intl` is part of the JS prelude (`native/rust/src/script.js`:
    numbers, currencies, dates and lists for the common locales), not bound to ICU4X. Every API a page
    uses and lfm lacks is reported as unverified (6.5), never silently skipped.
  - The cost that matters is restyle after mutations (cv: about 5 ms each, four times): Blitz restyles
    more than the mutation invalidates. The same incremental-restyle work as for viewport changes fixes
    both.
- **Next optimisation**, measured as the largest remaining cost: Stylo restyles the whole tree on each
  viewport change (about 4 ms on the heaviest page). A restyle limited to what the media and viewport
  change affects is the target. Done for viewport changes on 2026-12-12 (see 6.5's style stage and
  the engine's patch list); restyle after script mutations is still the next one.

### 6.6 Deliverables — Decided after the spike (2026-12-06)

Every deliverable Go lfm makes survives (C1), builds in every build, and is verified in every
build. Go lfm verified most of them only behind `--release` and `--validate` (a cold release took 23.6 s)
with Chrome, LibreOffice, Word and Java. The rewrite does the same verification in process.

#### Authoring — Decided (2026-12-06)

Books, decks and documents stay written in Markdown, as today: one file per chapter, deck or document and
language. They are long-form content that becomes EPUB, PDF, `.docx` and `.pptx`, not web pages, so the
"no Markdown in pages" rule (5.6) does not reach them. Printables stay HTML templates of fixed-size pages;
spreadsheets stay `workbook.json`.

#### What each deliverable guarantees today

| Deliverable | Outputs | Guarantees and production lessons |
| --- | --- | --- |
| Book | EPUB 3 with accessibility metadata; screen PDF with linked contents and bookmarks; paperback interior and KDP/Lulu cover wraps; cover JPEG; packages for 12 store channels | Gutter grows with the page count, chapters start on right-hand pages, even page count, every font embedded, tagged PDF, not PDF/X. A mimetype bug once made stores refuse the EPUB |
| Printable | A PDF per paper size and variant, listing JPEGs, previews | Seeded generators (sudoku with exactly one solution, unique bingo cards); 6.35 mm safe inset; page counts and sizes come from the build |
| Spreadsheet | `.xlsx` per edition (blank, example), start PDF, listing images | Every formula computed on every build. Excel once offered repair over a broken formula highlight that LibreOffice and Numbers accepted |
| Document | `.docx` per document, language and paper; edition ZIPs; prints | Real styles, theme, numbering, embedded fonts. Word never needs more pages than the print |
| Deck | `.pptx` (master, six layouts, notes, embedded fonts); slide, notes and quiz prints | Text fits its box, at most one step stricter than Chrome (a font-measured check, 2.2 ms). Chrome once shrank speaker notes to 70 % |
| Bundle | Download page, hero image, shop packages | Built from the units' goods, units from this page or others (spec/bundle.md) |

#### Print and PDF: one layout engine, one PDF writer

- **Blitz lays out print as well as pages** (6.5), so a page, its print and its previews cannot drift
  apart. Printables are fixed-size pages and need no fragmentation.
- **The paginator is ours** (fulgur as the reference; `native/rust/src/book.rs`, driven by
  `lib/book/pages.ml`, built 2026-12-12) and fragments flowing content:
  - page numbers in the bottom margin (none on blank pages or a title page); the contents page's
    numbers come from a first layout pass and are filled in on the second. No CSS margin boxes,
    `counter(page)`, `target-counter()` or running heads;
  - every section starts a page; `break-inside: avoid` keeps an element whole; widows and orphans of
    2; a heading never ends a page;
  - footnotes close their chapter, as endnotes (`lib/book/markdown.ml`), not at the foot of the page;
  - hyphenation with **hypher** (Liang patterns, about 35 languages) before Parley shapes the text;
  - right-hand chapter starts, even page counts, and a gutter that grows with the page count, settled
    in memory by laying the paperback out again (at most three passes), never by printing twice.
- **Krilla writes every PDF**: tagged PDF, PDF/UA-1 and PDF/A, font subsetting and embedding, CMYK with
  ICC profiles, bleed and trim boxes. One print profile: plain PDF 1.7, no outline or annotations,
  bleed from KDP's table, for KDP, Lulu and Barnes & Noble.
  - **No PDF/X** (decided 2026-12-12). IngramSpark's file creation guide (dated 2026-08-24) accepts
    only PDF/X-1a:2001 or PDF/X-3:2002, not X-4, with no ICC profiles, grayscale images in black
    and white interiors and text in 100 % black. A black and white X-1a interior was built (gray
    from the paperback's own pages, transparency flattened over white, lopdf finishing the file with
    the SWOP output intent, lfm's own checks) and removed the same day: IngramSpark refuses books
    made mostly by AI, so the agent-drafted books lfm produces cannot go there, and KDP, Lulu and
    KDP's Expanded Distribution cover the reach. It is in git history (commits 32f43b5, 7b89b7c)
    if a human-written title ever needs it.
  Built so far (2026-12-12): tagged PDFs with subset, embedded fonts, a screen profile (outline,
  links) and a plain paperback profile (no outline or links). Printables and the screen book are
  validated as PDF/UA-1 by Krilla: headings carry their text as the tag's title, every PDF has an
  outline, and a failure names what is missing (a character no font has, a link or heading without
  text, an image without alt) under `printable.proof` or `book.epub`. The paperback stays tagged
  only: UA-1 needs an outline, which KDP wants absent. Not built: PDF/A (PDF/A-2 needs a document
  date, which breaks byte-identical output, and forbids the PostScript functions repeating and
  conic gradients become) and CMYK.
- **Page images** (previews, listing images) are rendered by **hayro** from the written PDF, what the
  buyer gets (`native/rust/src/pdf.rs`). hayro also renders every page for the proof, compared with
  Blitz's own painting of it with vello_cpu, which proves the file shows what was checked.
- **Deterministic**: only project fonts and fonts bundled with lfm. System fonts are never loaded.
- **Rejected**: Typst (a second styling language next to `book.css`, so the look is defined twice);
  go-weasyprint (a second Go runtime, while one process allows one Go c-archive, which esbuild holds; no
  tags or PDF/A); Chrome.

#### EPUB: our writer, our validator

- The writer is ported to OCaml: EPUB 3.3 with EPUB Accessibility 1.1 metadata (the European
  Accessibility Act effectively requires it).
- The validator is native and keyed to EPUBCheck's message IDs (PKG, OPF, RSC, NAV, HTM, MED, ACC). It
  covers everything our writer could get wrong. epubveri's coverage matrix is the checklist; its code is
  AGPL; under section 10's selection rule it is a candidate to link if it is the best validator. Apple, Kobo and Google refuse files with EPUBCheck errors, so zero is the bar.
  Built (2026-12-12, `lib/book/epub.ml`): chapter problems as RSC-007 (a missing image, a link to
  nothing), RSC-012 (an undefined fragment) and RSC-005 (a repeated id, no chapters); the package
  before it is zipped as PKG-006/007 (mimetype first and exact), RSC-001 (the container names the
  OPF, every manifest item is a file), RSC-005 (unique manifest ids, one nav with a toc), OPF-049
  (every spine idref in the manifest) and OPF-003 (no file outside the manifest). Images are read by
  their bytes: OPF-029 when they are not the type their name declares, RSC-032 for a type no reading
  system shows. The accessibility metadata EPUB Accessibility 1.1 asks for is checked under the rule
  names of DAISY's Ace (`metadata-accessmode` and its siblings). XHTML (HTM) is what the writer
  produces, held well-formed by its xmllint test.

#### Office files: our writers, four verification layers in every build

1. **Writers** ported to OCaml, deterministic and golden-tested; xlsx is diffed against
   rust_xlsxwriter's structure.
2. **Package and semantic checker** (OCaml):
   - content types, relationships, orphan parts, ID ranges and uniqueness;
   - a port of the Open XML SDK's semantic constraints (MIT source);
   - the known repair triggers, for example Excel's sheet-name rules, `_xlfn.` prefixes and
     dynamic-array metadata; Word's `sectPr` last and every `numId` resolved; PowerPoint's ID ranges and
     `notesMaster` rules.
3. **Schema validation with libxml2** (C, MIT, static) against ECMA-376 transitional plus Microsoft's
   extension schemas. Markup-compatibility parts are stripped first; schemas are parsed once per process.
   A part without markup compatibility is judged while it is parsed, with no tree; only one that is not
   valid is read again as a tree, which knows each problem's place. libxml2 allocates with mimalloc.
4. **An independent second opinion for each claim:**
   - **Formulas**: **Formualizer** (Rust, MIT/Apache) recalculates our `.xlsx` bytes with its own parser
     and must agree with our evaluator cell by cell. It replaces the LibreOffice CSV pass.
   - **Fit**: the print's layout by Blitz (Parley, harfrust, the ICU4X segmenter) with the embedded
     faces, every box measured against its height with PowerPoint's and Word's line-height rules
     (deck.md 5). This replaced Go's width arithmetic for every box in docx and pptx.
   - **docx**: **rdocx** reads our files as an outside parser would; it must accept them and read
     the words lfm wrote (2026-12-20). A test oracle, not part of the binary: lfm's .docx bytes are a
     deterministic function of the document's structure, so the writer's tests over every construct
     and 40 random documents (`lib/document/package_check.ml`, `test/docx`) prove what a check in
     every build would, without the 8 MB rdocx adds to a binary even with LTO.
   - **Google Sheets**: an allowlist lint over each formula's syntax tree, dated in the repository.
   - **Fonts**: `fsType` permissions, TrueType outlines only, full embedding for editable templates.

#### Real Office is lfm's canary, never the product's

A nightly macOS job in lfm's own CI opens a corpus in Word, Excel and PowerPoint (today's AppleScript
repair detection) and runs the Open XML SDK, EPUBCheck, veraPDF (PDF/UA, PDF/A) and LibreOffice. Their findings
tune layers 2–4 and the paginator. Agents and users never run them.

#### Budgets, with no flags

Every deliverable builds and is verified in every build. In `lfm dev` (which the agent hooks ask) only changed
deliverables rebuild. Editing a chapter currently paginates the whole book again (step 10).
To prove in the spike: the deliverable budgets in C1.

#### Risks we accept, and what covers them

- Undocumented Word or Excel repair prompts: the canary finds new ones; each becomes a layer-2 rule.
- Our evaluator and Formualizer sharing a misconception: fixtures recorded from Excel pin them.
- Fit models PowerPoint and Word; it is not them: margins absorb the difference, the canary measures it.
- The paginator is the largest piece of engineering here.

#### The spike grows by three items

- The paginator on a real book: footnotes, hyphenation, page numbers in the contents.
- Krilla throughput on that book.
- libxml2 and Formualizer cost per Office file.

#### Spike results: paginator and Krilla

Measured 2026-12-06 in `spike/pager-probe` and `spike/book-probe`. No real book exists on this machine,
so the book is lfm's own prose: nine chapters (the docs, the changelog and this design), 41,957 words,
tables and code blocks, at 5.5 × 8.5 in.

- **Our paginator on Blitz with Krilla: 203 pages in 130 ms (0.65 ms a page).** Blitz lays the book out
  as one column at the text block's width (43 ms), the paint commands are recorded once (10 ms), page
  breaks are chosen from the line boxes so no line is ever cut (1.5 ms), chapters force a new right-hand
  page, and each page's commands are replayed into Krilla with mirrored margins and a page-number margin
  box (75 ms, 261,181 glyphs, 596 KB PDF). The pages read correctly at a glance: justified text, code
  blocks, tables, numbers in the margin.
- **fulgur, the reference, takes 5.4 s for the same book (215 pages).** Its own layout is 136 ms; the
  rest is creating a new Blitz document with a full system-font scan for every page and margin box. lfm's
  single font context without system fonts removes that cost by construction, so fulgur is a reference for
  CSS paged-media behaviour, not a dependency.
- **Still to build, now measured to fit the budget:** hyphenation with hypher (the loose justified lines
  on dense pages show why), widows and orphans over the same line bands, footnotes, `target-counter()` for
  the contents, running heads, the gutter from the page count, bookmarks and tags (Krilla supports both),
  images. Each adds work per line or per page, against a measured cost of 0.65 ms a page.
  Built since (2026-12-11 and 12, "The paginator is ours" above): hyphenation, widows and orphans,
  the gutter, bookmarks, tags and images; footnotes as notes at the chapter's end, and the contents'
  page numbers from two passes instead of `target-counter()`. Running heads are not built.

#### Spike results: Office verification

Measured 2026-12-06 in `spike/office-probe` on the 22 `.xlsx` files Go lfm built for gastrorocket-shop
(84 to 3,126 formulas each).

- **The independent reader found a real defect at once.** Every sheet Go lfm writes declares
  `<dimension ref="A1">` while its cells reach F301 or O81. Excel tolerates it; Formualizer refuses the
  file. This is exactly what layer 4 is for, and the port must write the true dimension (layer 2 checks
  it).
- **Formualizer recalculation: mean 19 ms a workbook, worst 62 ms** (files with the dimension fixed),
  reading the package from disk. All formulas evaluate without errors; in 19 workbooks every cached value
  lfm wrote agrees. In three example workbooks 7–8 cached values differ. Settled cell by cell
  (spreadsheet.md 2): all are `PMT` and the cells reading it, apart in the 13th to 14th significant
  digit, so the comparison is at a relative 1e-12.
- **Against the budget** (an Office file with all four layers ≤ 20 ms, C1): the mean fits the
  recalculation alone, the worst does not. Recalculation runs only for changed workbooks (6.6, Budgets) and
  in parallel; handing Formualizer the in-memory parts instead of the file, and profiling the worst
  workbook, are the next steps.
- **The fit layer**, measured when it was built: Blitz lays out the print itself (Parley, with
  harfrust shaping and ICU4X line breaking under it), so the fit check and the print cannot disagree
  (deck.md 5, document.md); it costs no pass of its own beyond the print's layout.

#### One spine for every deliverable — Built (2026-12-13)

Compile knows no kind. For each page it builds one `Lfm_deliver.Context` (its folder, its merged
config, what the site already uses, its copy policy, today) and asks every kind for its `Product`:
the files for the output, the distribution and the preview, the download folder, the findings at
the page's levels, what the report says, the components it calls. Outputs, `deliver.leak`, the
report and the next step read products only. What kinds share lives once:

- `Lfm_deliver`: `Goods` (what a buyer receives, however it sells: files, copy links, facts, cover,
  listing images; `Product` places goods by `sell` as an unlisted download page, a freebie's public
  page or the page's bundle, so no kind writes a download page; built 2026-12-14),
  `Settings` (language, sell, path, offer, seller, papers, Google masters; path
  problems are `deliver.path` at the JSON key), `Memo` (an unchanged deliverable answers at once),
  `Shop_listing.read_all` (every language's listing), `Shops` (packages, limits, notes for every
  shop), `Archive` (the buyer's ZIP), `Masters`, `Painted` and its `Frame` (listing images),
  `Words` (what every download says), `Meta` (`deliver.meta` for every kind, books included).
- `Lfm_office`: `Plan` (documents' and decks' concept), `Guide` (the start guide), `Coverage` and
  `Blocks` (glyph coverage over the office Markdown), `Css`, `Fonts.set_in`,
  `Package_check.structure` (content types, relationships, orphans for .docx, .pptx and .xlsx).

A kind keeps only rules that are its own; IDs it used to have for a shared concern
(`<kind>.listing`, `<kind>.channels`, `spreadsheet.delivery`, `book.meta`) are retired with
`Rule.rename`, so config naming them is told the new ID. A report site cannot choose a severity:
`Rule.report` has none to choose, and only a page's configured level changes one (`Rule.at_level`).

#### Built: the second opinion and schema validation (2026-12-13)

Both engines are linked (`Lfm_native.Recalc`, `Lfm_native.Xsd`; spreadsheet.md 6.4 and 6.5 say what
they answer). Measured on the same 22 workbooks, release build, one thread each:

- **Formualizer in memory: mean 11.9 ms, worst 24.0 ms a workbook** (19 and 62 ms from disk in the
  spike), within the 20 ms mean for an Office file; the worst workbook has 3,126 formulas. Built without
  a system clock, so TODAY and NOW read the instant lfm passes.
- **libxml2: mean 5.1 ms, worst 9.7 ms for all of a workbook's XML parts** (16 to 32 parts, 360 KB on
  average); every part of Go lfm's files is valid against the transitional schemas. Each format's
  schema set (ECMA-376 transitional and OPC, Microsoft's x14/x15/xr, w14, p14, a14 and decorative
  extensions, 42 files, 1.1 MB) compiles once per process: **68 ms** for xlsx, 55 ms for docx, 49 ms for
  pptx. Markup-compatibility parts are stripped first, as above.
- The transitional schema admits a font's properties in any order, which Excel does not: lfm checks
  `CT_Font` as a sequence in Excel's order, so the schema layer catches excelize's repair trigger too.
- **Binary: the macOS release build grows from 86.2 MB to 102.0 MB (+15.7 MB)**, nearly all of it
  Formualizer's evaluator and the Arrow compute crates under it; libxml2 and the schemas add about 2 MB.
  The Rust archive grows from 56.8 MB to 75.8 MB.

#### Selling inside a site — Decided (2026-12-06)

- Deliverables live in `deliverables/<kind>/` inside a page folder, as today.
- `sell` (`page`, `shops`, `bundle`), `path` and `offer` carry over unchanged. A missing `path` prints a
  fresh one, as today. Added 2026-12-14 (spec/bundle.md): `sell: free` puts a deliverable on a
  public, indexed page at a readable `path`, a page of the site's link graph and sitemap.
- A page folder whose every deliverable sells through shops may omit `page.html`, as today.
- A download `path` is checked against the whole site: no collision with a page, group or `_` name, and
  the leak check (`*.delivery`) scans every page, the sitemap and `site.pages`.
- Download files keep their buyer-facing names inside the unlisted folder; they never move to
  `/_assets/`.
- The download page is a built-in Jinja template of lfm, in the site's URL style, `noindex` and
  `no-referrer`, and it passes lfm's own copy and design rules (a test).
- `seller.name`, `seller.imprint` and every deliverable's `version`, `language`, `papers`, `formats`,
  `paper`, `isbn`, `kind`, `author` carry over as lfm keys.
- The Google masters (`sheets`, `docs`, `slides` maps, copy links, `spreadsheet.sheets`) carry over.

#### Store packages — Decided (2026-12-06)

Store packages are output that is never deployed: `distribution/` next to `output/` for a standalone page,
`_distribution/` next to `_output/` at a site root. They are written exactly like the output (in memory,
verified, swapped atomically, hard links for unchanged bytes) by the same publish step, so there is no
second mechanism. C3 names four persistent things: output, distribution, `.lfm/`, agent
state.

#### Printables — Decided (2026-12-06)

Today: Go templates with `.Edition.Is`, `.Option`, `.Data` (from `data/*.json`), generators (`calendar`,
`bingo`, `wordsearch`, `sudoku`, `maze`) and helpers (`seq`, `chunk`, `dict`, arithmetic). Section 5.4 has
no functions, and 5.5 has no raw markup.

- `printable.html` is Jinja like every template. Its context adds `edition` (paper and each variant axis by
  name: `edition.paper.key`, `edition.ink`; the `<html>` element carries them as classes, so most
  variants are plain CSS) and the printable's data from `deliverables/printable/data/`, which stays
  because it is deliverable data, not page data.
- Printables, and only printables, get a fixed set of seeded generator functions with the same
  guarantees as today. Their SVG is a typed value lfm produced, so it prints unescaped without any `safe`
  filter.
- `range(n)` and the arithmetic printables need are allowed there too. Limits stay (range ≤ 10000,
  64 MB, 10 s per edition).
- Refit 2026-12-10, no Go compatibility: the printable's own `concept.md` goes (parts and page counts are
  read from the pages; editions are `papers` and `variants` in config), every top-level `<section>` is a
  page, and every print check runs on every build. The full spec is `spec/printable.md`.

#### Markdown — Decided (2026-12-06)

Authoring: above. Go has two dialects: goldmark for books (CommonMark,
tables, footnotes, typographer with quotes for 11 languages) and `internal/markup` for documents and decks
(`:::` directives, `==field==`, page and slide breaks, numeric table alignment, typography rules).

One Markdown parser of our own in OCaml with positions on every node and two profiles, `book`
and `office`, that reproduce today's dialects exactly; checked against the CommonMark spec tests and the
Go outputs as golden files. The dialects are written down as a reference (in the guide printed by `lfm`).

Done (2026-12-13): `Lfm_lang.Markdown` holds both profiles over one block and inline parser; the book
profile (`Markdown.Book.render`, footnotes, scene breaks for `---` even under a paragraph, no setext
headings, indented code or HTML blocks, Go's book quotation marks) replaced `lib/book/markdown.ml`,
byte for byte on the book tests and bench chapters except deliberate fixes: CommonMark lists, lazy
continuations, autolinks, entities, link titles and backslash escapes, and goldmark's typographer
(a quote after a dash or ellipsis opens, `'90s`), with any quote goldmark would leave straight set.

#### Every deliverable detail carries over — Decided (2026-12-06)

Every capability of today's deliverables ports; listed so none is lost:
- Book: Lulu cover wrap and spine math (pages / 444 + 0.06 in, spine text from 79 pages), EAN-13 barcode,
  ISBN checks, paperback links as text with URL, cover JPEG and print cover checks, KDP trims, SVG safety,
  the presale preview EPUB and "being written" download page, the 12 channel guides with royalty bands.
- Printable: sizes letter, a4, a5, half-letter, tablet; the tablet PDF with links for note apps; page
  numbers and references; month and weekday names in 8 languages; ISO weeks.
- Spreadsheet: every writer feature (formats per currency and language, conditional formats, validation,
  names, merges, comments, panes, page setup, native charts), the 67 functions.
- Document: front matter, look lines to theme tokens, three table styles, form and signature tables,
  `.odttf` font obfuscation, editions per language and paper.
- Deck: notes and quiz syntax, EOT fonts, notes coverage at 130 words a minute, trademark list.
- Bundle: units, hero, images from each unit, a ZIP per unit for Etsy.
- Expensive images (listing JPEGs) are cached in `.lfm/`; output is deterministic, so Go's stamps are not
  needed.
- Wording of guides and download pages: en, de, fr, es as today.

## 7. CLI — Decided (2026-12-06)

Go lfm has 8 commands whose help is mostly about `--release`, `--validate`, `--browser-jobs`, Chrome
paths and `doctor`. All of that goes (C1 and C4), which leaves few commands, each sharp.

### Commands

| Command | Does | Replaces |
| --- | --- | --- |
| `lfm` | The guide: what lfm is, the phases, every command. Raw Markdown when piped, styled on a TTY | `lfm`, `help` |
| `lfm init [path] [--site]` | A page that builds cleanly; inside a site its `lfm.json` starts empty and inherits everything. `--site` writes `lfm-root.json` and `_shared/` instead | `init` |
| `lfm compile [target…]` | Check and publish the union of the targets (sites, groups, pages or individual products). Without targets, compile the whole project. Cold and live reports and exit status have the same scope. | `compile` (no `--release`, `--validate`) |
| `lfm check <url\|folder\|file>` | Any built page or site, however it was made, with all three quality tiers (6.5); `.txt` and `.md` get the copy rules | `check` |
| `lfm dev [path] [--port N] [--open]` | Live preview of every page; rebuilds only what changed; writes the agent journal | `serve` |
| `lfm fmt [target…]` | Formats templates, components and config | new |
| `lfm config <page> [key]` | The effective config with the file each value comes from; with a key, also its documentation | `help config` |
| `lfm rules [id\|family]` | The catalogue, or one rule explained | `rules` |
| `lfm skills [topic] \| install [--agents\|--claude\|--global\|--force]` | As today | `skills` |
| `lfm agent attach\|detach\|status\|hook\|wait` | Harness hooks (section 8) | new |
| `lfm book next [page] [--chapter N]` | The context packet for a book's next chapter (book.md §6) | new |
| `lfm tools score\|critical\|slop\|read\|shot\|images\|icons\|inspect` | Eight single jobs on any page or text, each end to end (tools.md) | new |
| `lfm version` | The version | `version` |

Gone: `doctor` (no external tools to find); `--release`, `--validate`, `--browser-jobs`; `LFM_CHROME`,
`LFM_LIGHTHOUSE`, `LFM_SOFFICE`, `LFM_BROWSER_JOBS`.

`lfm migrate` (section 15, step 9; `spec/migrate.md`) moves Go projects over.

### Decisions

1. **`compile` stays.** lfm is a compiler: it parses, analyses, verifies and emits, and refuses output
   that fails. The name carries that weight, and agents and skills already know it. A `build` command does
   not exist; `lfm build` exits 2 with "unknown command: run `lfm compile`".
2. **Deliverables by path.** `lfm compile pricing/deliverables/book` compiles and publishes that deliverable
   alone. Page config, template metadata and a printable’s design supply context. The sales page and
   sibling checks stay outside the run. A bundle checks its units and publishes their copies inside
   the bundle. A config-only bundle is addressed by the same path. A page target includes its products.
   Targets merge before the build. After verification the partial swap preserves every other file.
3. **`check` finds its project.** A path inside a site's output is paired with the site and page that
   built it, so project rules run without a flag. Only a URL takes `--source <dir>` (today's
   `--project`). `--origin` stays for loopback URLs, `--lang` for text files. Scripts of a foreign page
   run in quickjs-ng without network access, so analytics never fire.
4. **`fmt` only rewrites.** `compile` reports unformatted files as a warning pointing at `lfm fmt`; no
   `--check` mode is needed.
5. **A site starts with `lfm init --site`.** A standalone page moved into a site works unchanged.

### Shared flags

- `--json`: the same report model as the human output, ending with `next`.
- `--strict-warnings` on `compile` and `check`: exit 1 while any warning remains; on `compile` also
  while a page is short of built, said in the report (`held` in JSON).

Nothing else is global. No environment variable changes behaviour, except `NO_COLOR` and the XDG
directories.

### Exit codes

- `0`: clean, or only warnings.
- `1`: errors, an unreadable target, or warnings or an unbuilt page with `--strict-warnings`.
- `2`: a mistake in the command line, explained with a fix and the usage line on stderr.
- `130`: interrupted.

### Output

The report goes to stdout and nothing else does. On a TTY: colour and `file:line` hyperlinks; piped:
plain text. No progress bars; builds take milliseconds.

```
compiled 135 pages · 2 deliverables in 412 ms · 0 errors · 0 warnings
lighthouse  performance 97 · accessibility 100 · best practices 100 · seo 100   lowest: blog/need-for-speed
next  deploy _output/
```

```
compiled 135 pages in 418 ms · 1 error · 14 warnings

error  intensity.section  pricing/page.html:88
       Section "Plans" lacks motion, interaction (immersive: every section has all).
       fix  Add the planned moment and interaction from concept.md Spine 4.

warn   design.arrows ×12 pages   blog/rust-maud/page.html:14 and 11 more
       Small uppercase label above the h2.
       fix  Remove it, or let the heading carry the context.

next  fix the error above; lfm rules intensity.section explains it
```

- Lighthouse scores are always reported (6.5): one line with the four scores for a page; for a site,
  the lowest score per category and the page it belongs to. `--json` carries every page's scores.
- Errors are always listed in full.
- Warnings are grouped by rule and message with the first location and a count, so a 135-page site
  stays readable and cheap in tokens.
- `--json` carries every finding from the same report.

### Inside

- **Arguments**: our own small parser with each command's spec as data. Help, usage errors and the guide
  are generated from it, so usage errors follow the finding format (what was wrong, the fix).
- **Two builds at once**: `.lfm/lock` serialises builds of one site. A running `lfm dev` holds it for its
  life, and `lfm compile` and the hooks ask it for its verdict instead of building (sections 8 and 9).

### `check`, reports and exit codes — Decided (2026-12-06)

Carry over: fetch limits and behaviour (redirects ≤ 5, 8 MiB per file, 32 MiB total, 512 files
loaded by one page, 8 concurrent, timeouts, `X-Robots-Tag`, content sniffing), the list of skipped rules when there is no
project, exit code 130 on interrupt, the per-deliverable report lines and summaries. The `--json` shapes of
`compile` and `check` get a written schema and golden tests.

A site's page count is no limit (decided 2026-12-19): memory follows the bytes (a fixed engine cost
near 0.9 GB, then about 12 times each page's HTML), so the 32 MiB total is the one bound. 600 pages
check in under 2 s. A URL that answers with a sitemap or sitemap index is every page it lists,
fetched in rounds of 64 and refused once past the total, before the rest is read; the pages and what
they load are fetched together, a shared stylesheet once. A listed page that does not answer is a
`check.read` error at its URL, and the others are checked. `--json` gives `verdicts`, each page's
errors and warnings, and the headline counts the pages with errors.

`lfm check --rules` (decided 2026-12-19) narrows what a check reports: rule families (`seo`) or IDs
(`seo.headings`), comma-separated, a leading `-` leaving one out (`--rules -design`). A name that
is neither is a usage error with the closest name. `check.*` findings always report, so a target
that could not be read never passes as having nothing selected, and each family with findings
left out is listed under skipped. `lfm compile` has no such flag: its levels come from config and
only tighten.

`mounts` (decided 2026-12-19) names paths of the host lfm does not build, in `lfm-root.json` (or a
standalone page's `lfm.json`), keyed by folder path. `{"folder": "../docs/dist"}` ships that folder
under the path through the `_public/` copier: byte for byte, unchecked, symlinks kept inside it.
Its HTML files are link targets (a link under the mount to a file it lacks is `links.unknown`) and
its pages that are not `noindex` join the sitemap. `{"sitemap": "/app/sitemap.xml"}` (the sitemap
optional) is a route another server answers: every link under it passes, and robots.txt lists its
sitemap after lfm's. A page lfm builds inside a mount, a folder that is not one, and a folder with a
sitemap are `config.invalid`. `lfm check` paired with the source leaves mounted pages out and names
them under skipped.

Feeds (decided 2026-12-19): a collection's index lists its pages from `page.children`, sorted in the
template. `"feed": true` in a page's own `lfm.json` (page-only, like `updated`) writes Atom at
`feed.xml` in the page's folder: one entry per child with its title, description as summary, URL as
id and link, and `updated` at midnight UTC, newest first; the feed's own updated is its newest
entry's. Assemble adds `<link rel="alternate" type="application/atom+xml">` to the page's head
unless the template links a feed itself, and the compile report counts the feeds. A feed without a
base URL or without children is `config.invalid` at its key, a child without `updated` at its
`lfm.json`. Atom only: every reader takes it, and it requires the ids and dates RSS leaves loose.

`lfm migrate` merges copies of a partial (decided 2026-12-19). Each copy's relative links that land
on a site page are resolved against the copy's page and written as site paths. Copies then equal are
one component. Otherwise, copies with the same element structure are unified position by position:
`aria-current` that sits exactly on the link to the copy's own page becomes
`{% if current == "/x/" %}aria-current="page"{% endif %}` with a `current` input every page passes
as `page.path`; a link that one page replaces with a marked element (`<span aria-current="page">`)
becomes `{% if current == … %}<span …>…</span>{% else %}<a …>…</a>{% endif %}`. A link printed
from an input compares with the value the calls pass, and a page whose copy did not read that input
is given it. Each other attribute value or text that differs becomes an input (at most four)
each page passes as a string. A component another component calls is not merged, since its caller
has no page values. The rest keep today's `migrate.variant`. The proof compares a relative link that
lands on a site page by the page it reaches.

### Next steps and deploy notes — Decided (2026-12-06)

Carry over: the deliverable sequence in the next-step logic, the Google master step, `listing.md` steps,
"the page is optional for shop sales", the Stripe after-payment redirect and invoice footer notes, the
compression check, the shop notes. Starter detection carries over (known starter content by hash).

## 8. The agent loop — Decided (2026-12-06), revised (2026-12-15)

fennec's fastlane (`cli/dev/fastlane/`, `cli/dev/verdict.ml`, about 1,900 lines) is the blueprint: one
adapter value per harness in a registry, one global hook entry marked so that installing and detaching
are exact, one verdict sum type rendered for terminal, journal and hook. Like fennec's, lfm's hook asks
the running dev server, and its pre-tool hook marks where a tool call begins, so a change is tied to
the agent that made it.

**Why this was revised (2026-12-15).** The first design let every hook compile in its own process, on
the premise that lfm compiles in milliseconds. Measured on the 135-page anonyfox.com site, it does not:
a page's verification costs about 0.26 s (seven styled variants and five script runs, section 10
"Measuring a compile") and the whole site about 9 s. A hook process starts with an empty memory, so
without a stored verdict for the exact sources it paid the whole site on every edit, and it raced lfm
dev's watcher for `.lfm/lock`. Every agent also got the verdict of the whole site, so one agent's
half-done work reached every other agent on the site as new errors, and the Stop gate blocked agents on
errors they did not make. The owner set the bar (2026-12-15): efficiency, speed, quality, and each
worker gets its own errors with nothing leaking sideways.

### One process per site, started by the first hook

- `lfm dev` (section 9) is the one process per site that holds the loaded site, every stage's results
  per page, the preview and the frames. Every hook of every agent on the site asks it; none compiles.
- **The first hook that touches a site starts it** when none runs, detached from the harness, and the
  hook's answer says so once: `lfm dev started · preview http://127.0.0.1:8080`. A person may start it
  in a terminal instead; it is the same process. A second start finds the running one.
- **It ends itself when idle**: about 15 minutes with no hook request, no open browser and no terminal
  attached. A started-by-hook lfm dev prints nothing; one started in a terminal runs until Ctrl-C.
- **It is never hidden.** `lfm agent status` lists every running lfm dev with its site, start, last
  request and resident memory; `lfm dev --stop [path]` ends one. This reverses C8's first "no daemon"
  (2026-12-06): without it every agent must remember to start lfm dev, or pays the whole site on every
  edit.
- **Hooks reach it through `.lfm/dev.sock`**, a Unix socket in the site's `.lfm/` folder, created with
  the owner's permissions only. No port: nothing else on the machine can ask it, it works in sandboxes
  that forbid network listeners but let the agent write its workspace, and a round trip costs well
  under a millisecond. The browser preview keeps its 127.0.0.1 port (section 9).
- Where it cannot start (a sandbox that kills a harness's children, a read-only `.lfm/`), the hook
  compiles in its own process as `lfm compile` does (below), and its answer says why once.

### Verification batches

`lib/compile/schedule.ml` ranks pages waiting for a hook first, then open browser pages, then
the rest. With a grant of *n* slots, the first batch for waiting pages holds up to *n* pages.
Other batches hold up to *2n* pages with a reduced grant and *4n* with a full grant. The
scheduler checks priorities again between batches.

An unnamed check on a local volume waits for its own watcher cookie (section 9).
Pre and Wait skip the cookie. On volumes with unreliable events, each check validates
recorded reads against disk.

### Many sites at once

One session can touch several sites. An edit tool names its files. A shell opens the same session
and call window at its working site and at sites named by literal paths in the command. Quotes and
escapes are understood. Each site's watcher attributes only writes it sees there. A path in the
command alone claims nothing. Overlapping shell windows share writes as below. A path hidden in a
script or computed at run time cannot open a remote window. A running watcher there still sees the
write, with no owner in the absence of another window. Stop visits the sites in order of first touch.

For adapters that accept silence outside a site, the installed tool hook resolves sites before
starting OCaml, using the same path lookup as the command. Outside a site it exits there. The hook
and compiler still ship in one executable.

### Who changed what

lfm dev attributes every change on disk to the agent session that made it, or to nobody (a person in
an editor):

- **The pre-tool hook** tells lfm dev that a session's tool call begins; the post-tool hook, that it
  ended. A change lfm dev sees between the two belongs to that session. Edit tools also name the files
  they wrote, which settles them exactly.
- **Overlapping windows.** When the tool calls of two sessions run at the same time and neither named
  the file (shell commands), a change in the overlap belongs to both. That is the one imprecise case,
  and it errs towards telling too many sessions, never too few.
- A harness without a pre-tool event for shell tools: a change not named by an edit tool belongs to
  every session whose shell tool ended after it and had not yet been answered for it.
- A change with no session (a person's editor, `git checkout`) belongs to nobody. It shows in the
  terminal, the overlay and `/_dev/`, never in an agent's answer.

**Who owns a finding.** A finding belongs to the sessions whose changes it depends on. The dependency
graph (recorded reads, section 9) names, for each page, the files its result was computed from: a new
or changed finding on a page goes to every session that changed one of them since the page's previous
result. A site rule's finding (a broken link between pages, a duplicate canonical) goes to the sessions
that changed one of the pages it names. A finding that only disappeared is reported to the same
sessions as fixed.

So an agent hears only what its own changes caused. Another agent's half-done refactor never appears
in its answers, even when its page depends on the file being refactored; the agent doing the refactor
hears it.

**The limit, stated.** Agents sharing one folder share its files: agent A's page can compile against
agent B's unfinished component, and A's answer stays silent about it because the cause is B's. Agents
that need isolation work in their own git worktree; each worktree is its own site root with its own lfm
dev.

### The hooks

The pre-tool hook finds the site, tells lfm dev the session and tool call, and exits silently.
The warm budget is 10 ms. Starting the process and the site for the first time costs more (step 10).

The post-tool hook:

1. finds the site from the edited file or the working directory (the page's `lfm.json`, then
   `lfm-root.json`, section 1) and exits silently outside lfm;
2. reaches lfm dev through `.lfm/dev.sock`, starting it when none runs;
3. tells it the tool call ended, with the files it wrote when the harness says;
4. receives this session's part of the verdict and renders the difference since the last one this
   session saw, or nothing.

lfm dev answers for the sources as they are when the post-tool request arrives: it first takes in every
change on disk up to that moment. It checks named files directly and drains pending events.
Without names it first synchronises with the watcher, or rescans recorded reads on an
unreliable filesystem (section 9). If those changes
are compiled, it answers at once; otherwise the request waits for the run that includes them (section 9:
the asking session's pages run first, and a first error is answered early).

- **Every tool call is one step.** A harness waits for the hook (60 s at most). The hook waits inside
  that, then answers either way: the verdict, or why it is not checked yet, which the next tool's
  answer then includes.
- **Shell tools are covered.** The hook also runs after shell commands, since agents write files with
  `sed`, scripts and image tools. A tool call that changed nothing is silent, so harmless commands cost
  nothing.
- **Image encodes are part of the verdict** (image weight budgets read encoded sizes, section 15,
  step 4). lfm dev keeps encodes per image, so only a changed image encodes again.

### Without lfm dev: one compile in the hook's process

Where lfm dev cannot run, the hook checks the digest of the sources. The binary stamp table in
`.lfm/agent/sources` reuses a settled file's content hash when device, inode, size, modification
time and change time all match. Each path still enters the digest. A matching latest verdict answers
immediately. Otherwise the hook compiles under `.lfm/lock` and atomically replaces the one verdict.
The stamp table and verdict use checksummed DEFLATE records. Damaged records are cache misses.
Same pipeline, same findings. With no lfm dev there is
no attribution: the answer is the difference of the whole site's verdict, as before, and says so. A
compile that could not lock or publish is never stored as a verdict. CI never runs hooks: `lfm compile`
there compiles cold, as always.

### Feedback: few tokens, only yours

| Situation | The agent gets |
| --- | --- |
| Nothing of its changes changed a finding | nothing |
| Clean, its pages' findings unchanged | `lfm ✓ pricing · 31 ms` |
| Its findings changed | `lfm pricing · 0 errors · 3 warnings (fixed 1, new 1) · 34 ms` and the new finding with location and fix |
| An error it caused | the first error with location, excerpt and fix, then `+2 more errors · lfm compile shows all` |
| An error found while pages are still checked | the first error at once, then `still checking 118 pages · the next tool's answer has the rest` |
| A page it changed looks different | `frames  .lfm/frames/pricing/{phone,tablet,desktop}.png` |
| Phase progress | `research 42/60 voices · 4/5 platforms · 8/12 peers`, only when the numbers move |
| Phase change | the next step once, e.g. `next  write concept.md (lfm-design)` |

- Plain text, at most about 600 characters, no escape codes. Rendered from the same verdict type as the
  terminal and `--json`, so they never disagree.
- Each session has a cursor in dev's memory or, without dev, in `.lfm/agent/cursors/`.
  It keeps finding identity hashes for fixed and new counts. The current verdict supplies text,
  order and repeated occurrences. Deleting `.lfm/` loses those cursors. The next check reports current
  findings again and Stop recomputes. A restarted dev recovers the session's own files from its
  temporary cross-site list when the attribution ledger is missing.
- The frames line names one page; with several changed, the first and `+4 more · /_dev/frames/`. An
  agent opens the PNGs with its file tools; no fetching.
- With dev running, `lfm compile` without targets prints the whole site's verdict, whoever caused
  each finding. Named targets get the same scope as a cold compile (section 7).

### The gate at the end of a turn

When an agent ends its turn, the Stop hook blocks once if the session owns an error: one its changes
caused (above), or one on a page whose own files (`page.html`, `page.css`, `page.js`, its `lfm.json`,
its concept) it edited this session that no other live session owns, older errors included: a page an
agent worked on is left clean, and another agent's work on it never blocks it (section 9, edge cases).
Errors elsewhere, older ones on pages it reached only through a shared component included, never block;
they are named once, in one line, the first time the session's changes reach them. Without errors it
blocks once while a page it worked on is short of built (research, design or implementation), naming
the phase and the next step, and lets the agent finish when only the user can unblock it. Warnings never
block, as they never block output. (Decided 2026-12-08, after the toy runs: Claude and Codex both
stopped at 0 errors and 0 warnings while the next step still said research.) Once per verdict, so it
cannot loop. For harnesses with a stop event: Claude Code and Codex (`decision: block`), Cursor
(`followup_message`). Without lfm dev, the gate falls back to errors in a site the session touched, as
before.

### Installing itself

- `lfm agent attach` installs the global hooks for every harness found on the machine: Claude Code,
  Codex, Gemini, Cline, Cursor, Vibe. fennec's adapters carry over as they are (Codex's `trusted_hash`,
  each harness's output shape). `detach` removes exactly our marked entries; `status` shows them.
- `lfm init` and `lfm skills install` attach automatically when run inside a recognised harness, and say
  in one line what that means for the running session:
  - hooked now;
  - hooked from the next session, so run `lfm compile` after each change until then;
  - or refused (a sandbox), with the one command the user runs outside it.

  `lfm compile` inside a harness without lfm's hooks says so in one line.
- **Global hooks, measured (2026-12-07).** Project-level hook files were tried and dropped. A probe hook
  in each place gave these results:

  | | Project file at session start | Project file written mid-session | Global file written mid-session |
  | --- | --- | --- | --- |
  | Claude Code | runs | runs | runs |
  | Codex | does not run | its sandbox forbids `.codex/` | next session |
  | Cursor CLI | runs | does not run | next session |

  Global hooks at session start run in all three. Only global hooks work everywhere, and Codex trusts
  hooks only through the global config anyway. Adapters record `live`: whether hooks attached during a
  session apply from its next tool call (Claude Code only). A first reading credited Cursor with that;
  its answer then came from Claude Code's hooks, attached before its session began, and the toy-page
  runs confirmed Cursor reads its hooks once per session.
- **Cursor also runs Claude Code's user hooks** (`~/.claude/settings.json`), from whichever files it read
  when its session started. With lfm in both, the first lfm hook to claim a tool call answers and the
  other stays silent: a claim is a file created exclusively, named after the call (Cursor's
  `tool_use_id`, or the turn for its stop), swept after an hour. Guessing which entry Cursor loaded
  silenced both in a session that began before Cursor's own entry existed.
  Cursor's CLI is detected by `CURSOR_AGENT` or `CURSOR_CONVERSATION_ID`.
- The installer will run `lfm agent attach` for every harness on the machine, so sessions started later
  are hooked from their first tool call, in Codex too (section 11).
- Every hook answer, silence included, is appended to `answers.jsonl` in `.lfm/agent/`
  (rotated like the event stream): what each harness was told, after which tool, how fast, and whether
  lfm dev answered or the hook compiled.
- An offline self-test of every adapter runs in lfm's test suite and in `lfm agent status`, so a
  harness changing its format fails lfm's CI, not a user's session.


### The event stream

- `lfm agent wait` blocks until the next verdict, for harnesses without hooks and background agents.
  It asks lfm dev through its socket (starting it like a hook); without lfm dev it watches
  `events.jsonl`.
- Each whole-site run appends one line to `.lfm/agent/events.jsonl`. This log, the answer log
  and the attribution ledger each rotate at 256 KiB and keep one prior segment.
- The first failed state write in a process leaves its cause in the private temporary folder.
  `lfm agent status` reports pending failures once as `lfm.internal` in text and JSON. If the
  temporary folder itself cannot be written, the process reports the fault on stderr.

### Budgets

- hook process start: < 10 ms; the pre-tool hook in all: < 10 ms;
- a tool call that changed nothing, answered: < 15 ms;
- with lfm dev: the hook's round trip < 5 ms on top of lfm dev's run (section 9);
- lfm dev started by the first hook: the hook answers within the harness's limit; the first answer
  waits for the first whole-site run;
- without lfm dev: process start plus one whole compile (C1, section 10 "Measuring a compile").

## 9. Dev server — Decided (2026-12-06), revised (2026-12-15)

Kept from Go lfm's `serve`:
- 127.0.0.1 only, a Host check against DNS rebinding, GET and HEAD only on the browser port.
- The reload client is injected into served HTML only; deployed output is never touched. A page whose CSP
  blocks the client is reported.
- Browsers reload only when what they show changed; scroll position is restored.
- Pages are served at their deployed paths, download pages at their unlisted paths.
- Port 8080 by default, a free port when busy, `--port 0`, `--open`.

### One compile, run by the session

`lfm compile` and `lfm dev` run one pipeline. `lfm compile` runs it once with an empty memory and
publishes the output folder only when every page verifies. `lfm dev` runs it on every change with
everything it computed before, and is the process every agent hook asks (section 8). Nothing compiles
twice, and no compile of the site runs beside lfm dev while it is up: it holds `.lfm/lock` for its life,
and `lfm compile` asks it through `.lfm/dev.sock`. With targets, dev projects the live inputs through
the same scoped stages under the lock. The answer leaves the whole-site verdict intact.

**Dependencies are recorded, never declared.** Every file a stage reads goes through the file layer,
which records it with its stamp against the page and stage reading it, as page verification already
does (its scripts and the files its checks read, 2026-12-08). A stage's result is reused only while
every file it read keeps its stamp and its other inputs (config, concept, URL, the date) are equal. No
one writes the graph by hand, so it cannot miss a file; the static component calls of section 3 are
only what lets the graph be complete before a template's branch runs.

**Only what a change affects runs again.** Each stage keeps its result per page:

| Stage | Runs again when |
| --- | --- |
| discover | a file is added or removed, or a config file changes |
| render | a file it read changed: the page's template, a component it calls, config, data, concept |
| bundle | an entry point or a file the bundler read changed |
| media | an image or its sizes changed; encodes are kept per image |
| verify (oracle, Blitz, scripts, rules) | the page's output, or a file its checks read, changed |
| site rules | always: they read the pages' summaries, never trees, so they cost milliseconds |
| deliverables | their sources changed, the whole book for a chapter edit |
| frames | the page's output changed after startup, or its frames view opens without frames |

An edit to one page costs that page's verification plus milliseconds; a component used by every page
costs every page's verification, on all cores.

**Order, early answers, dropped work.**
- A run checks first the pages of the session waiting for it (the pages its changes reach), then pages
  open in a browser, then the rest. The site rules consume all page summaries, including those
  reused from the previous run. A clean answer waits for those rules.
- An error is answered early: the first one a waiting session owns is sent at once with how many of its
  pages are still being checked (section 8). A clean verdict waits for all of them.
- A change that arrives during a run stops the work it made stale (a page whose inputs changed again)
  and queues it with the change. A native call already running finishes before the next cancellation
  check. Unaffected work finishes and the next run reuses it.

**Proven, not assumed.** Two property tests apply sequences of edits to fixture sites (a
page, a component, config, data, an image, a page added, renamed and removed, a file created where one
was looked for, a file rewritten during a run, a page cancelled mid-run, the date turned, edits by two
sessions with overlapping windows and by none). After each completed run they compare against a
cold compile. The compiler test shuffles source edits and compares findings and output bytes. The
session test also checks each finding’s owner and the PNGs at all three viewports, including after
two cancellations. Both run in `dune test` with one domain and the domain pool. The CI target is
Linux and macOS. The nightly check needs the 135-page copy, which is outside the repository.
`bench/sessions.py` replays the concurrent hooks on a disposable copy.

**Where it stood on 2026-12-15.** Only verify kept its results; discover, render, bundling, media and
the site rules ran for all 135 pages on every change. An edit to one page's `page.html` took 0.99 s, an
edit to its `concept.md` 0.83 s, a component edit that changed no output 0.90 s: the floor was the stages
before verify, not the page.

- Budgets: an edit to one page, save → answer and browser reloaded: ≤ 50 ms plus that page's
  verification; a change that alters no output: ≤ 50 ms (C1).
- Memory is the price of fast mode: lfm dev keeps every page's stage results, not its documents (Blitz
  documents are dropped after verify). The SVG memo counts the tree, key and table against 64 MB.
  After a run and again when idle, mimalloc purges free pages on the calling thread and the engine
  pool. The OCaml collector finishes major cycles when idle. Step 10 records resident memory.

### Watching

At startup `statfs` selects the mode for the site root. The dev banner and `lfm agent status`
show the mode. JSON status includes `watchMode` for each dev. The watcher covers the site's
files and new entries in its folders. Dev attributes changes to sessions as they arrive
(section 8) and recovers missed edits from recorded reads during a rescan.

- **events + cookies** on known local volumes (APFS, HFS, ext2/3/4, XFS, Btrfs, tmpfs, ZFS,
  F2FS). Background events coalesce for 12 ms. A hook interrupts that window. Before answering
  an unnamed hook, gate or compile, dev creates a unique cookie in `.lfm/`, waits for its own
  event, drains the queue and removes the file. Concurrent requests each have their own cookie.
  Nothing under `.lfm/` counts as a site edit.
- **rescan** on network, virtual and unknown filesystems. Every check validates recorded reads
  against disk, including directory contents and absent paths. Events can still prompt a
  background build. A lost cookie also forces a rescan after two seconds. `LFM_PROFILE=1`
  counts cookie timeouts and watch rescans.

Linux delivers inotify events through one ordered queue. Rust `notify` dispatches in that order
but adds new watches after dispatch. The forwarding thread waits for recursive registration
before passing on a new directory and any later cookie. On macOS dev reads kqueue directly
in activation order. It arms the cookie's own vnode before writing it. A directory event may
combine several changes, so dev compares all children and arms new directories before listing
them. The directory path invalidates the entire subtree, covering files created before watch
installation. Every drain applies the site changes in its batch before releasing cookie waiters.

### Each page publishes on its own

- lfm dev serves pages from its memory, not from the output folder. A page whose verification found no
  error is served in its new version at once, whatever errors other pages have.
- A page with errors keeps showing its last good version, with an overlay listing its errors
  (`file:line`, fix, link to `lfm rules <id>`, and which session or person caused each). It disappears
  and the page reloads when they are fixed. A site error (a broken link between pages, a duplicate
  canonical) shows on every page it names.
- The background build replaces the output folder when the whole site verifies. An explicit scoped
  compile can publish its verified files through the same partial swap as a cold compile.
- (Until 2026-12-15 lfm dev published like `lfm compile`: one error anywhere kept every page at its last
  good version, so on a site with 82 errors no edit reached the browser.)

### Reload

- Each change event lists the page paths it affects; a browser reloads only when its page is listed.
- A CSS-only change swaps stylesheets in place, without a reload.
- An image change reloads only the pages that use it.
- Warnings appear as a small count in a corner that opens the list. Overlay and count exist only in the
  dev server.

### Frames: drawn when a page changes

- The first run establishes the baseline and draws nothing. Opening `/_dev/frames/<page>/` for a
  page without frames queues that page and waits for its drawings. The home page uses `index`.
- After each subsequent run, lfm dev draws phone, tablet and desktop frames of each page whose
  output changed, including its errors. The preview keeps the last good version. Drawing runs at
  low priority after the waiting sessions and browsers are answered (8–48 ms per viewport, 6.5
  tier 2). Other pages' frames stay as they were.
- Each frame is written to a temporary file and renamed to `.lfm/frames/<page>/<viewport>.png`.
  Agents open the images with their file tools. The next drawing replaces them and lfm dev deletes
  the folder on exit (C3).
- `/_dev/frames/<page>/` shows the same frames in the browser.
- The hook's answer names a changed page's frames in one line (section 8), so an agent knows there is
  something new to look at without asking.

### `/_dev/`: the site overview

A path that exists only in the dev server, never in the output:
- every page and deliverable with errors, warnings, the four Lighthouse scores and its intensity, and
  who caused each finding;
- the agent sessions working on the site, with the files each changed and the findings each owns;
- links to download pages and deliverable previews (PDFs, page images, listing images);
- `/_dev/frames/<page>/` for the review agents and owners used to do in `qa/` folders (8 MB per
  page on disk, kept forever);
- the event stream for reloads.

When no page serves `/`, `/` redirects to `/_dev/`.

### Terminal

One writer, as in fennec's `ui.ml`: an append-only event log, and the open problems pinned below it.

```
lfm dev  http://127.0.0.1:8080  ·  135 pages · 2 deliverables  ·  compiled in 8.5 s
12:04:31  pricing/page.css → pricing · css swapped · 18 ms
12:04:40  _shared/footer/footer.html (claude 3f2a) → 135 pages · reloaded 2 browsers · 8.1 s
12:05:02  pricing/page.html (codex 91c0) → pricing · reloaded 1 browser · 290 ms
─────────────────────────────────────────────
1 error  intensity.section  pricing/page.html:88  Section "Plans" lacks motion  (codex 91c0)
3 warnings
```

Piped, it prints one plain line per event. Started by a hook, it prints nothing; `lfm dev` in a terminal
on a site whose lfm dev a hook started attaches to it and shows the same log.

### Lifecycle

- `lfm dev` in a terminal starts it, or attaches to the running one and prints its URL and log.
- Started by the first hook (section 8), it ends after about 15 minutes with no hook request, no open
  browser and no attached terminal. Started in a terminal, it runs until Ctrl-C, and keeps running
  detached while hooks still ask it when the terminal closes.
- `lfm dev --stop [path]` ends it; `lfm agent status` lists every running one.
- Its first run compiles the whole site, so the first edit is incremental.
- On exit it removes `.lfm/dev.sock`, `.lfm/frames/` and its record, and releases `.lfm/lock`; nothing
  stays beyond the four things C3 names. A socket left by a crash is detected (no answer) and replaced.
- `lfm check http://127.0.0.1:8080/pricing/ --origin https://example.com` works against it.

### Many sites at once

Each preview binds loopback, starting at 8080 by default. Only an address in use advances to the
next port. The detached child reports readiness or the setup error through a private pipe.

Devs using the same private per-user temporary directory share one CPU budget. Byte locks on a single empty file
mark membership, waiting requests, active sites and one slot per core. The last dev unlinks it.
The kernel releases a dead process's locks. An idle site takes no slots. A verifier yields between
batches, a painter between pages. The grant limits both OCaml work and the engine pool. Foreground
requests take precedence at admission. When another site is open, background work leaves a core
free for arrivals on multicore machines. A native call already running finishes.

In addition to purging after runs and when idle, dev listens for memory pressure on macOS and for
cgroup memory events or PSI on Linux where available. It drops decoded data URLs and SVG trees,
purges native allocations and collects the OCaml heap, compacting only when quiet under pressure.
`lfm agent status` sums resident bytes across devs. Shared pages can count twice and swapped pages
do not count.

### Edge cases, decided before building (2026-12-15)

Six rules settle most of them:

1. **Liveness comes from the kernel.** Whether lfm dev runs is whether it holds the site's lock
   (`flock` on `.lfm/lock`, released by the kernel when the process dies) and whether `.lfm/dev.sock`
   answers. No pid files; a crashed lfm dev leaves nothing that has to be cleaned up by hand.
2. **Everything a result was computed from is recorded.** Files read, files looked up and absent,
   folders listed (their names), and one ambient key for what is not a file: the date, the lfm build id,
   the `LFM_*` environment and compile options that change results.
3. **lfm dev is the cold compile, remembered.** It never trusts what it cannot prove: a missed or
   overflowing watcher, another lfm build, a new ambient key all lead to checking again, never to
   reusing.
4. **A finding belongs to who caused it, else to the page's owner.** It goes to the sessions whose
   changes it depends on. If no live session caused it, to the sessions that edited that page's own
   files. Never to a session because of another live session's work.
5. **A finding's identity has no line number:** rule, page, and the element or excerpt it names. A
   finding that moves because lines were inserted above it stays the same finding with the same owners.
6. **Detached, clean, quiet.** lfm dev runs in its own session with no inherited pipes and an explicit
   environment, uses no CPU when idle (event-driven, no polling, no timers), and runs work nobody waits
   for at low priority.

**The process**

| Case | Resolution |
| --- | --- |
| Two hooks start lfm dev at once | The starter takes the lock without waiting; the other waits a bounded time for the socket, then connects. |
| lfm dev crashes mid-run | Rule 1 finds it gone; the next hook starts a new one. The attribution of changes to sessions is appended to a small ledger in `.lfm/agent/`, so the new process still knows who changed what. |
| A hook-started lfm dev inherits the harness's pipes or process group | It starts in its own session (`setsid`), stdin from `/dev/null`, its output closed. Otherwise a harness waits for the hook's pipes forever, or kills lfm dev with the session. |
| The harness's environment leaks into lfm dev (`CLAUDECODE`, sandbox variables, working folder) | lfm dev starts with an explicit environment (PATH, HOME, locale, the `LFM_*` the user set) and the site root as its folder. Who asks travels in each request, never in the environment. |
| A sandboxed harness (Codex) starts lfm dev, and another harness's hooks ask it | lfm dev keeps that sandbox, so the compile needs no network and writes nothing outside the site: all lfm dev keeps lives in `.lfm/`. Anything that needs the network (`lfm paper cite`) is a command, never part of a compile. |
| The socket's path exceeds the limit (104 bytes on macOS) | Bound and reached relative to `.lfm/`, never by the absolute path. |
| An agent thinks longer than the idle limit | lfm dev stays while a harness session that touched the site is open (its session start and end events where the harness has them), at most about two hours without a request. |
| lfm is rebuilt or upgraded while lfm dev runs | Every request carries the build id. A hook-started lfm dev of another build finishes its run and is replaced. |
| Two lfm builds on one site (a worktree build and the installed one) | A terminal-started lfm dev is never replaced by a hook. A hook of another build compiles in its own process and says so once, so two builds never replace each other in turns. |
| Two shell checks overlap, or an old cookie arrives late | Only the outstanding request with that exact filename wakes. Cookie removal also runs on cancellation and timeout. |
| A cookie cannot be created or the watcher stalls | Recheck every recorded read before answering. Wait at most two seconds for the cookie event. |
| A tool writes into a directory it just created | Install watches before delivering the directory change. Recheck all reads below it. |
| NFS, SMB/CIFS, AFP, WebDAV, FUSE, 9P, virtiofs, vboxsf or an unknown volume | Rescan on every check, including named requests. |
| The laptop sleeps, or the watcher overflows | On an overflow or a rescan signal lfm dev states every recorded file again (milliseconds, `Fs.list`) instead of trusting events. |
| The site's folder is moved or deleted | The watcher sees the root go; lfm dev ends. |
| Many sites, each with an lfm dev | Separate listeners and verdicts, a shared CPU budget, idle exit and resident memory per site and in total. |

**Who changed what**

| Case | Resolution |
| --- | --- |
| A background process keeps writing after its tool call ended (`npm run watch`, a script) | The change has no window, so no cause; rule 4 gives its findings to the sessions that edited that page. |
| One session runs tool calls in parallel, or its subagents do | Overlapping windows of one owner; subagents carry the harness's session id. |
| A tool call runs for minutes and overlaps other agents' calls | Every overlapping session is told of changes in the overlap; files another session's edit tools named stay that session's only. |
| No pre-tool event, or hooks attached mid-session | The fallback of section 8: changes go to the sessions whose shell tools ended after them. |
| An agent runs `git checkout` or a formatter over the site | Its call caused every change, so it owns the findings; the answer stays the first error and a count. |
| A person and an agent change files feeding one page in one run | The agent hears it too: one session too many, never one too few. |
| Another agent fixes my error | The finding disappears; my next answer says fixed. |
| An agent runs `lfm compile` itself | Its post-tool hook stays silent about that verdict: the session's cursor moved when the command printed it. |
| A harness gives no session id | One anonymous session per harness and working folder. |

**Incremental correctness**

| Case | Resolution |
| --- | --- |
| A file that was looked for and absent is created (`page.js`) | Rule 2: absent lookups and folder listings are recorded. |
| Inputs that are not files | Rule 2's ambient key. When the date turns, lfm dev rechecks date-bound results at once, at low priority, not at the next edit. |
| Reads outside the page's folder (`lfm-root.json`, `_shared`, fonts) | Recorded and watched like any file. |
| Data across pages (navigation from children's titles, download pages, bundles of other pages' units) | Templates and deliverables read the site model through the same recording layer, at the grain of a page's config file: sometimes more than needed, never less. |
| A file still being written when a stage reads it | As git treats racy files: a result is kept only when every file it read is older than the run's start; otherwise it is computed again next time. |
| Timestamps too coarse to tell two edits apart (FAT, same size within a second) | A file whose stamp is too recent to trust is hashed. |
| Editor temp files (`.swp`, `~`, `.#lock`) | Ignored by name, as dot-folders are. |
| A process writing constantly cancels the same page again and again | Only recorded files cancel work. A page cancelled twice in a run finishes with what it read and is checked again after; the answer says files are still changing. |
| A branch switch changes a thousand files | A whole run, scheduled the same way; no special path, and the bookkeeping never makes it slower than a cold compile. |
| A run is interrupted | Only finished results are kept. |
| An engine answers differently for the same input (the font race fixed on 2026-12-15) | The equivalence test catches it; lfm dev relies on determinism and never works around its absence. |

**Preview, frames and the gate**

| Case | Resolution |
| --- | --- |
| A page with errors keeps its old version, which names an old shared asset | lfm dev serves every asset any served page version names, and drops one when none does. |
| Frames of a page with errors | Frames show the newest version, errors included: the agent must see what is broken. The browser preview keeps the last good version. |
| An agent reads a frame while it is rewritten | Each frame is written to a temporary name and renamed. |
| Another live session put an error on a page I edited | It never blocks me (rule 4): I am blocked by errors I caused, and by older ones no live session owns. |
| A session ends or crashes owning errors | They are owned by nobody; the next session to edit the page inherits them as older errors. |
| I end my turn while the run with my change still runs | The Stop hook waits for that run, within the harness's limit. |
| `lfm compile` with options while lfm dev runs | Options that only show the verdict (`--json`, `--strict-warnings`) are applied by the command to lfm dev's verdict. Options that change what is computed join the ambient key; lfm dev runs that variant once and keeps it. |

**Security and CPU**

| Case | Resolution |
| --- | --- |
| Another local user connects to the socket | Mode 0600, and lfm dev checks the peer's user id (`getpeereid`, `SO_PEERCRED`). |
| A local process poses as a session | It runs as the same user and gains nothing it did not have. |
| lfm dev competes with the person's own work for CPU | Pages a session waits for run at normal priority; frames, pages nobody waits for and the date's recheck run at low priority (QoS utility on macOS, `nice` on Linux). |
| CPU when idle | None: a bench test holds lfm dev idle for 10 s and requires about 0 % CPU. |

## 10. Code structure and OCaml — Decided (2026-12-06)

The aim is modular, fast and maintainable code that uses the full power of OCaml, so that lfm is leaner
and faster than the same tool in another language could be.

### Libraries, in one direction only

The library stanzas on 2026-12-15 give this build order, including test dependencies.
Each row can use libraries on earlier rows. Libraries on one row can build independently.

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
| `lfm_testkit` | Shared test fixtures and generators, unreferenced once the release build strips tests |
| `lfm_base` | Source positions, `Diagnostic.t`, rules and their catalogue (`Rule`, one severity each), JSON with positions, UTF-8, language tags, numbers, slugs, files, ZIP, `Prof` |
| `lfm_par` | The pool of domains every per-page and per-file stage runs on |
| `lfm_tty` | Terminal capabilities, colour, width, hyperlinks (fennec `tty.ml`) |
| `lfm_native` | The bridge to the native engines for style and layout (Blitz), HTML5, CSS, images, print and PDF, math, citations, XSD, regex, deflate, watch, and HTTP with TLS for fetching a page or a reference |
| `lfm_vocab` | Language pack and tell parsing shared with the data generator |
| `lfm_html` | Our tree for pages we build and its serialiser |
| `lfm_tmpl` | The Jinja subset: lexer, parser, input inference, formatter, renderer |
| `lfm_lang` | Language packs, the copy engine, copy.machine, the leak scan, tells, placeholders, typography, Markdown in its profiles |
| `lfm_research`, `lfm_concept` | Research and concept parsers and checks |
| `lfm_site` | Discovery, the config schema, inheritance with origins, the page graph |
| `lfm_check` | The rule catalogue over pages: facts once per page, one walk, every family, Lighthouse, site rules |
| `lfm_office` | What documents, decks and papers share: faces, themes, papers, CSS, the concept reader, the start guide, glyph coverage, the OOXML package check |
| `lfm_deliver` | What every deliverable shares: the page's `Context` in, the `Product` out, settings, listings, shops, the download page and archive, listing images, words, `deliver.*` rules |
| `lfm_book`, `lfm_deck`, `lfm_document`, `lfm_paper`, `lfm_printable`, `lfm_spreadsheet` | Each builds its own kind of product from the selling page's context |
| `lfm_bundle` | Resolves units from the selling page and other pages and packages their goods |
| `lfm_migrate` | Plans and applies migrations of Go projects and compares their output |
| `lfm_compile` | The pipeline, assets, verify, publish, the `.lfm/` cache and lock |
| `lfm_agent`, `lfm_dev`, `lfm_skills`, `lfm_tools` | The harness hook and gate, the dev server, the skills, `lfm tools` |
| `lfm_cli` | Commands, arguments, reports, exit codes; the only place that knows argv |

**Native code belongs to its job.** Engine calls and request frames live in `lfm_native`.
Pixel kernels stay beside the checks, the thread priority hint in `lfm_par`, terminal width in
`lfm_tty`, directory listing and atomic folder exchange alongside `Fs` in `lfm_base`. The
runtime-independent part of `Fs` provides metadata for hook routing before OCaml starts and
event-only handles and directory names for watch registration. Neither needs source contents.

**Generated data.** The rules in `lib/lang/dune` run `gen/embed.exe` to build the frequency, class,
vector, leak, tell and pack tables from `lib/lang/data/`. The checked-in Lighthouse table
`lib/check/lighthouse_data.ml` comes from `scripts/lighthouse-data.mjs`.

**Design goals**

- **Read through `Fs`.** The current stage records file contents, misses, directory listings and
  resolved paths. Native engines receive bytes in request frames. Path labels identify diagnostics
  and resolve references. The Go archive binds esbuild's internal filesystem interface in a
  temporary vendor tree built from the pinned module. Both option validation and bundling use
  that binding. Test trees and recorders are scoped to a thread and inherited by stage workers.
- **Writes and external effects belong to the commands.** Compile, dev, agent, CLI, migrate,
  skills and tools own them. Compile provides listing cache storage and collects its unused
  files. Paper receives a fetch function. The command fetches before locking, then merges and
  writes the returned bibliography and registry contents while holding the page lock.
- The fennec PPX rejects raw file, process and socket operations in core libraries before
  stripping tests. Exceptions for real OS tests and independent oracles are listed in the rule.
  Clippy rejects filesystem operations in the runtime Rust crate. The archive build checks it.
- **Rules read lazy typed facts.** `Ctx.Fact.v` allocates a typed key at module initialisation.
  `Ctx.Fact.get` computes a value on first use and shares it within that page's context. A fact
  may request others. A cycle names the fact that is already being computed. Element checks
  share the DOM walk, and whole-page rules request only the values they use.
- Catalogue invariants (unique IDs, standard help, every reported ID registered) are inline tests.
- One concept per file, `.mli` for every module, internals private.

### OCaml's full power, where it pays

- **Types that make illegal states unrepresentable**: sum types for every state machine; private types
  for validated values (`Page_id.t`, `Url.t`, `Rule_id.t`, `Slug.t`); GADTs where they remove a runtime
  check (typed template values, fact keys with their value type).
- **Modules and functors** for the rule families, the harness registry and the deliverable pipelines, so
  a new kind is a new module, never a change to the core.
- **Effects** for diagnostics collection and for Eio's direct-style concurrency.
- **Domains through `lfm_par`'s own pool** for pages in parallel; Eio only where there is I/O to wait on.
- **Allocation discipline in hot paths**: bytes buffers reused per domain, no intermediate lists in the
  walk, `[@inline]` and unboxed floats where measurement says so. The release profile passes `-O3`.
  Flambda depends on the OCaml switch.
- **Small inline C stubs for hot paths** are welcome when measured to help and safe: UTF-8 scanning,
  byte search, hashing glue, tight loops over buffers. Rules for them: no OCaml-heap pointers kept
  across allocation, `[@@noalloc]` only where valid, every index bounds-checked, every stub covered by a
  property test and the fuzz corpus.

### Concurrency: Eio

Eio is the concurrency baseline: direct-style IO for the dev server, the watcher, SSE, the agent hook and
fetches. Compiling pages across domains needs no event loop: `lfm_par` is a pool of domains of its own,
and a command starts Eio only when it does I/O that waits (a check of a URL). Backend `eio_posix` on macOS and
`eio_linux` (io_uring, linked statically) on Linux, with `eio_posix` as fallback where io_uring is
unavailable.

### Dependencies

| Package | For | In the `lfm` binary |
| --- | --- | --- |
| eio, eio_main (and their dependencies) | Concurrency and IO | yes |
| digestif | SHA-256 for reference documents, fonts, hooks and skills | yes |
| chatoyant | Training corpus generator in `train`, installed with the development setup | no |
| fennec-hunt's inline tests (`unit`, `ppx`, `prop`), with ppxlib and qcheck-core | `let%test` and `let%prop` next to the code, stripped from release builds | no |
| MiniJinja 2.24.0 | Test-only differential oracle in a separate Rust workspace, outside `lfm-native` and release builds | no |
| ocamlformat (pinned) | Formatting lfm's own code | no |
| dune | Build | no |

- **Each library's runner runs only that library's tests** (decided while building, 2026-12-06): a dune
  inline-test runner links every dependency's tests too, which ran the native tests in every runner
  and broke fixture paths. `Fennec_hunt_unit.own_roots` scopes the generated runner to its own folder
  (sandboxed or not); worth upstreaming with fennec-hunt.
- **Dev knobs, never in a report:** `LFM_PROFILE=1` prints each compile stage's time to stderr;
  `LFM_DOMAINS=n` caps the domains, for measuring and for checking that output never depends on
  scheduling; `LFM_BENCH_KEEP=1` keeps the benchmark's generated site for `bench/compile_loop.exe`.
- **The archives' C parts target macOS 13** (`MACOSX_DEPLOYMENT_TARGET` in `native/ensure.sh`), not
  the build machine's version: consumer binaries run on older macOS, and the linker no longer warns.
- **fennec-hunt** is vendored as a subpackage (`vendor/fennec-hunt/`: unit, ppx, prop, about 840 lines)
  so tests are organised properly from day one. Note for later: fennec-hunt's testing library will be
  published as its own opam package; lfm then switches to it. Not today.
- Everything else is ours (JSON, argument parser, template engine, HTML tree, research parsers) or
  native.

### Native archives

| Archive | Holds |
| --- | --- |
| Go c-archive | esbuild, and nothing else. (`lfm check <url>` fetches in OCaml, see below: amended 2026-12-07 with the owner.) |
| Rust staticlib (one umbrella crate) | Lightning CSS; `image`, moxcms, fast_image_resize, libwebp, mozjpeg, oxipng, resvg; Blitz (Stylo, Taffy, Parley, vello_cpu), which brings hypher, harfrust and ICU4X (segmenter, normaliser, case mapping for CSS `text-transform`); Krilla, which brings `subsetter`; hayro; rustls with ring for HTTPS (`src/fetch.rs`); `regex` (regex-automata: Go-compatible syntax, one automaton per language pack); zlib-rs (through flate2 and hayro); `notify`; rquickjs (quickjs-ng) with Lighthouse's Lantern bundled as JS; flate2; mimalloc as the allocator. Formualizer (default features off, `xlsx-recalc`), which brings Apache Arrow's compute crates and chrono. Planned, not linked yet: BLAKE3. Test oracles only, never linked: MiniJinja (`native/rust/oracle`), rdocx (`native/rust/docx-oracle`) |
| C, built with the archives | quickjs-ng (by rquickjs); libxml2 2.15.4 (vendored in `native/rust/vendor/libxml2`, only what XML Schema validation compiles, built by `build.rs` with `cc`; no system libxml2 on any platform) |

**Selection: the best result first, the licence second.** A library is chosen because it is genuinely
the best at its job; licences are reviewed later and only acted on if one turns out to be a real
problem. (This reopens epubveri, AGPL, as an EPUB validator candidate in 6.6.) Size and throughput per
library are measured in the spike.

### Build once: native archives never slow the loop

The archives build once per version set and are never rebuilt during normal work:

- **The key** is a hash of everything that decides the archives' bytes: the Rust and Go manifests,
  lock files, toolchain pins and sources, `ensure.sh`, the platform, and the pinned compilers'
  versions, and cargo's profile. Nothing else invalidates them; `native/ensure.sh --key` prints it.
- **Two profiles**: development, tests and CI link `quick` archives (each crate optimised, no
  whole-program LTO, 16 codegen units, incremental): a change to lfm's engine code rebuilds in about
  half a minute, on top of dependencies cargo compiled once. Shipped binaries link `release`
  archives (fat LTO, one codegen unit), about 8 % fewer cycles on a compile for a 15-minute build;
  `release/build.sh` sets `LFM_NATIVE_PROFILE=release`. CI keeps cargo's build folder per lock
  file, so a new key builds only lfm's own crate. macOS links with `-dead_strip`, so code only LTO
  would have removed (chrono's time zone lookup) never asks for a framework.
- **Outside `_build`**: archives live in `native/_prebuilt/<key>-<os>-<arch>/` (ignored by git), so
  `dune clean` never drops them; dune links them with `foreign_archives`. The three most recently
  used keys of a platform stay, so switching branches does not rebuild.
- **Fetched before built**: a machine whose key has been published downloads the archives from the
  release asset `native-<key>` of `Anonyfox/lfm`, unpacked only when its `.sha256` matches and
  `gh attestation verify` proves lfm's CI built it; anything else builds them. The key includes the
  C compiler and libc or SDK version, and only the Linux CI job publishes (`release/publish.sh
  native-pack`, without a token, then `native-upload`), so in practice CI runners of the same image
  fetch; a developer's machine builds once per key.
- **The opam switch** is cached by setup-ocaml in CI. Release images pin their base by digest, and
  with it the opam-repository snapshot the dependencies come from.
- **Targets**: CI per push restores switch and archives, then `dune build` and `dune test`: within
  C2 (≤ 3 min), aiming at about 1 min.

### Platforms and static linking

- Linux x64 and arm64, macOS arm64 and x64. No Windows.
- **Zero dependencies for users**: Linux binaries are fully static, with every engine inside. They
  link glibc statically, not musl: a Go c-archive reads argc and argv from the arguments libc passes
  to `.init_array` functions, which musl does not pass, so it crashes at start-up (golang/go#13492).
  The static glibc binary runs on glibc and musl distributions alike (checked on Debian and Alpine for
  every release). macOS binaries link only libSystem and system frameworks, which every Mac has;
  nothing to install. macOS x64 builds on an Intel runner. Releases run by hand (the Release
  workflow, `release.yml`).

### Same verdicts on every platform

A page gets the same findings, scores and output bytes on a Mac and on Linux, x64 or arm64; CI runs
on Linux x64 and the golden files are written on Macs. Floating point is where platforms part, in
two ways, and lfm closes both (2026-12-20):

- **Fused arithmetic.** ocamlopt on arm64 turns `a *. b +. c` (and its `-.` forms) into one
  instruction rounded once; x86-64 rounds the product and the sum apart, and no flag turns it off.
  The white of a page came out with lightness 1.0 on a Mac and 0.9999999999999999 on Linux, which
  moved design scores. lfm's OCaml writes such a sum as `Float.fma a b c` where it wants it fused (a
  call, rounded once on every platform), or binds the product first; `test/floats` disassembles every
  module on arm64 and fails on a fused instruction the compiler chose. The C parts are built with
  `-ffp-contract=off` (clang fuses within an expression by default, GCC across them); Rust never
  fuses on its own.
- **The math library.** `cbrt`, `pow`, `sin` and the rest are approximations, and macOS's and
  glibc's disagree in the last bits: `cbrt` on 58 % of inputs (most colours' OKLab), `hypot` on
  10 %, the others on up to 4 % (measured over two million inputs each). The binary defines these
  functions itself from the `libm` crate (musl's, with CORE-MATH's correctly rounded `cbrt`;
  `native/rust/src/floats.rs`), so OCaml's runtime, Stylo, Blitz and QuickJS all call one
  implementation that computes the same bits everywhere; the exact functions (`sqrt`, `floor`,
  `fmod`…) stay the system's. A test pins inputs where the three libraries answer three ways.

What is left: a compiler may still fold a math call on constants with the build machine's library,
and Go (esbuild, which does no float arithmetic that reaches a verdict) fuses on arm64.

### Speed of lfm's own development, watched

fennec's lessons carry over (fastdev profile, cached archives, warm test workers), and speed is checked,
not hoped for:

- every inline test has a default budget of 50 ms; a slower test fails unless it is annotated with a
  reason and its own budget;
- the whole `dune test` stays ≤ 10 s warm (C2), and the runner prints the slowest tests;
- `bench/budgets.ml` guards against regressions on push. The measurements of the C1
  and C2 targets run separately on demand and nightly (see the status table above).
  A warm compile has its own guard to catch losing the persistent image index.
- a build or test step that starts taking seconds is treated as a bug: something is naive and gets
  optimised, never accepted;
- a budget judges the test's own time: its wall clock without the time its threads waited, runnable,
  for a CPU other processes held (macOS `proc_pid_rusage`, Linux `schedstat`), never less than the CPU
  it used; sleeps count. A loaded machine or every library's tests at once fails no budget.

### Measuring a compile

Compile time is measured, never guessed, and every optimisation is proven to change nothing:

- `LFM_PROFILE=1`: each stage's wall time and the minor collections it caused, the native engines'
  stages summed over threads (`p flush` with a histogram of the scripts' layouts), tallies per rule,
  and the GC's counts at exit.
- `LFM_MEMPROF=1`: where the OCaml heap is allocated, sampled, by function and the first caller in
  another file, minor and major apart. Every minor collection stops every domain, and direct major
  allocation paces the major slices that force them: allocation is what parallel phases pay for.
- `LFM_DOMAINS=n` caps OCaml's domains and the engines' threads alike. Counts of instructions and cycles
  (`/usr/bin/time -l`) are the measure on a busy machine; wall time is only trusted on an idle one.
- The oracle is the verdict: the sorted findings of a real 135-page site (`compile --json`) must be byte
  identical before and after a change, on one domain and on all. Equal results are proven, not argued:
  a rewritten numeric kernel keeps its old version as a fixture and a property test compares them.

Where a compile of the 135-page anonyfox.com site stood on 2026-12-15 (M5, 4 performance and 6
efficiency cores): about 9 s wall and 50 s of CPU, down from about 12 s and 70 s; one page about
0.26 s, down from 0.52 s. About 80 % of the CPU is the native style model: per page, seven styled
variants (each width light, then dark, then reduced motion), the critical rules and their own document,
a paint, and the scripts' probe, which loads the page five times (the first run on the styled
document, a walk at each width, reduced motion, input) and lays it out after every change the scripts
make. A page's independent documents run at once on the engines' pool. C1's 150-page budget (1 s) is
not met by this design on today's Blitz; the remaining levers are in the engine: a document forked
with its styles and layout instead of loaded again, and stylesheets shared between a page's documents.

How the engines are fed, since 2026-12-22:

- **A layout is stored once.** The style answer holds each layout that can differ (each width light;
  dark and reduced motion only where the page or a sheet names them) and says which one each variant is.
  `Styles.variants` lists the distinct ones, so a check never measures the same page twice.
- **What lfm lays out itself links its fonts and pictures**, and hands them over as files: megabytes of
  `data:` text would be encoded, crawled through and decoded for every document. Only a page that must
  stand alone (the previews of `lfm dev`, a paper's HTML edition) carries them inline.
- **Reduced pictures are for checks alone.** `MemNet` shrinks a picture for a check's paint; a print or a
  screenshot, which people see, asks for them `whole`.
- **A run starts by the clock files are stamped by** (`Fs.clock`): Linux stamps with its last tick, up to
  10 ms behind `gettimeofday`, so by the wall clock a file saved just after a run began looked older
  than the run, and what was made from it could be kept. Every other comparison of a stamp with the
  time leaves two seconds.
- **An idle dev has one domain.** A collection stops every domain several times, and on a busy machine
  each stop waits for the slowest to be scheduled: with ten domains, two majors of a small heap took
  80 ms and 280 ms of CPU; with the workers ended first (`Lfm_par.rest`), 2 ms. Larger minor heaps, which
  stop the domains less often in a compile, gave nothing measurable at 2M and 4M words but memory.

### Development loop

- `dune build` with the `fastdev` profile (no `-g`; fennec measured relinks about 7× faster), warnings
  as errors.
- `dune test`: inline tests, property tests, golden reports; no browser, network or Java.
- Fuzzing: every parser of author or LLM input has generators and mutations of a real corpus; a short run
  in `dune test`, long runs nightly.
- CI per push: one Linux job, `ocamlformat --check`, `dune build`, `dune test`. Nightly: fuzzing, the
  Chrome and Lighthouse oracle, the Office, EPUBCheck and veraPDF canary. Releases on tags.

## 11. Skills, scaffold and distribution of lfm — Decided (2026-12-06)

- Every skill, the root `SKILL.md` and the `AGENTS.md` template are rewritten for the new design (Jinja,
  `page.html`, `_shared`, sites, `lfm dev`, frames, intensity, site research, `data-reason`). New skill:
  `lfm-site` (sites, components, links).
- `[[ ]]` placeholders filled from code constants stay (Jinja's `{{ }}` appears in skill text).
- The skill tests carry over: the spec test, no planted defaults, real command names, a skill per
  deliverable, examples parsed by the real parsers.
- `lfm init` writes `page.html`, `page.css`, `page.js`, `lfm.json`, `research/`, a share card template,
  `.gitignore` (`output/`, `distribution/`, `.lfm/`; at a site root `_output/`, `_distribution/`, `.lfm/`), and once per site root `AGENTS.md` and `CLAUDE.md`.
  Since 2026-12-13 it also installs the skills into the new page where its agent loads them
  (`.agents/skills`, or `.claude/skills` under Claude Code): Codex's workspace-write sandbox keeps
  a project's `.agents/` read-only, so an agent sandboxed there can never install them itself
  (spec/spreadsheet.md 12).
- `install.sh` with checksums and the four platforms; a Homebrew tap; no `go install` fallback. After
  installing, it runs `lfm agent attach`, outside any agent's sandbox, so every harness on the machine is
  hooked before its next session starts.

## 12. Research and concept — Decided (2026-12-06)

The research phase and its standard carry over in every detail. Go lfm's `internal/research` and
`internal/concept` are the specification; their tests become ours. Two additions come from production.

### What carries over exactly

- **Files**: `research/human-voices.md` and `research/competitor-analysis.md`, nothing else in `research/`.
- **Grammar**: the line grammar where only heading, field, table and `>` lines carry structure; the
  separator ` · `; batch headings (`from zero` or `ongoing: <trigger>`, `queries:`, `unreachable:`,
  optional `shortfall:`); voice headings with six fields (platform with place in parentheses, author,
  `posted` at day, month, year or `unknown` precision, `fetched`, `via`); the quote, the `<URL>` line,
  optional `Observer note:` and `Imported:` in that order; peer headings with five fields, the ten peer
  facts, `Grid after this batch`, `Baseline` and `Gaps`.
- **Vocabularies**: authors `buyer adjacent creator brand expert`; methods `connector fetch browser user`;
  peer facts `Opening Palette Type Imagery Motion Mechanism Proof Price Tone Takeaway`.
- **IDs**: `V` or `P` plus 3–6 digits, consecutive across batches, never reused.
- **Rules and numbers**:
  - `research.format`, `research.substance` and `research.balance`;
  - 60 voices, 5 platforms, 12 peers; no platform above 40 %; no posted day above 30 %;
  - the fetch window of the batch date −1 to +7 days with one day of time-zone slack;
  - duplicate quotes and peer URLs; grid counts equal the number of peers;
  - the cross-file rule (voices without peers and the reverse);
  - `shortfall:` waives minimums but never the dominance rules.
- **The research summary** in the report and in `--json`.
- **`concept.md`**:
  - its 20 sections in fixed order and every minimum (8 voice notes, 3 path steps, 2 rejected
    mechanisms, 10 facts, 5 axes, 3–5 sparks, 8 directions with exactly one chosen and never one of the
    first two, 3 spine items, 3 colours, 3 copy items);
  - `concept.format`, `concept.evidence` (a third of the voices up to 20, three platforms, five peers),
    `concept.open`, `concept.defaults` and `concept.ground` (an error);
  - `concept.fidelity`: every font and colour on the page declared, every declared font used, the
    planned images shown, `Use:` phrases present (with the English inflections), `Avoid:` phrases absent
    outside quotations.
- **Books and fiction**: their concept formats, minimums (8 voices, 3 peers cited), `book.concept`,
  `book.evidence`, `book.open`; the book adds an `ongoing: book` batch to the same research files.
- **Phases**: research → concept → implementation, the next-step lines and the skill pointers.
- **Tests**: the skills' example blocks are parsed by the real parser; the quote round trip is fuzzed.

### Addition 1: site research

Production copies research from page to page: on horizon 593 voices come from `site/`, and afterwork
imports 51 of its 64. On anonyfox.com 106 leaf pages declare a `shortfall:` only to lower the minimums.

- A site root may hold `_research/` with the same two files in the same grammar. Its IDs are `SV001` and
  `SP001`, so both layers append independently and never collide.
- A page's concept cites page IDs and site IDs alike. The minimums, the balance rules and
  `concept.evidence` apply to the research the page stands on: the site's plus its own.
- A leaf page therefore collects only what is specific to it. `shortfall:` again means that research
  came up short. `Imported:` stays readable for existing projects and is no longer needed.

### Addition 2: site concept, inherited by section

- A site root may hold `concept.md` with the sections the whole site shares (typically Palette, Type,
  Copy, Imagery direction).
- A page's `concept.md` inherits each section it omits; a section it writes replaces the site's section
  whole. This is the config merge (section 2) with the section as the key, one level, never recursive.
- Every concept rule and the page-to-concept checks run on the merged concept, and each finding names
  the file the section came from.

### Gaps closed

- `Intensity reason:` must cite a research ID or a fact (the level itself lives in config, section 14).
- Links in the `Source` cells of Palette, Type and Imagery are checked like links in Facts.
- `lfm check --source` reports research and concept findings instead of discarding them.
- Any `research.*` finding keeps the project in the research phase; today only empty research does.

### Addition 3: deliverables are planned like the page (2026-12-11)

Why. The shop's pages and Horizon were judged against their process (2026-12-11). Pages got distinct
from one detail of the buyer's world made the centre (the bar binder's line plan from one buyer's "4
taps and the kegs in the cellar"), from striking the obvious, from measured gates for each complaint,
and from a second, stake-free look at the frames; long citation lists and directions written after the
fact did nothing. Deliverables were asked only to be correct: their Go concepts were a quarter of the
page's, a "Look" of three lines, a deck citing no voice, and they came out flat. A codex agent given a
printable brief went straight from brief to template in 17 commands and landed on the marketplace
default. Agents build what is checked; nothing checked a product's craft.

What, lean (no new minimums, no second concept file):
- **`concept.deliverables`** (error, fixed): every folder in `deliverables/` has a `### <Kind>` block in
  the concept's optional `Deliverables` section: `Spark:` (its organizing idea, citing a voice),
  `Better:` (what buyers miss in the products they have, cited) and at least two obvious versions
  struck with a reason. Before the page has a concept its phase holds it, as for the page.
- **The concept's look holds for the product**: `printable.look` (warning, fixed) holds a printable's
  typefaces and colours to the concept's Type and Palette, as `concept.fidelity` holds the page's;
  greys pass on paper (black ink at a lower density).
- **Measured gates from what shipped badly**: `printable.space` (a page after the cover leaving over a
  third of its height empty: one page in five of the shop's binders, each visibly so in Go's PDFs).
- **Seeing the whole product**: `lfm tools shot <pdf> -o dir/` writes contact sheets of twelve pages
  beside the pages; the skills ask for a craft review by a second agent with only the concept, the
  research and the sheets (where does the Spark show; which page could sit in a competitor's product).
- **No planted structure**: the printable skill's lists of what best sellers include by kind went; what
  buyers expect comes from the listings and reviews the agent opens, into `Better:`.

Not done, on purpose: prescribed signatures (they made the most generic page), volume minimums per
product, naming any cliché in guidance. Watch: one correct rule repeated in the same shape on every
product is the next template.

Second round, after a codex run that followed the new process (2026-12-11): the plan came from the
buyers and the product got specific (readable dates, a cited organizing idea on every week), but it
stood on 15 voices behind a `shortfall:` note and looked like any planner.
- **A shortfall halves the minimums, never lower** (`research.balance`): an agent's own note waived
  everything before. The research progress line shows the halved targets.
- **`Device:`** in each deliverable plan: the visual mark from the Spark that recurs on every page, so
  one page alone names the product; the craft review asks whether it is on every page.
- **Thin lines on the pixel grid** in raster painting (blitz-paint `snap.rs`), as browsers paint them;
  a PDF keeps its exact geometry. Cells of a collapsing table no longer paint their half of each edge
  under the table's (invisible until snapping split them into lines of one and two pixels).

### Addition 4: one detector per concern, every pathway (2026-12-11)

Why. The owner asked whether every rule for technical failures and generator defaults also reaches
the deliverables. It did not: printables had their own copies of contrast (judging a varied ground by
its median where pages take its worst part), ids and `#id` links (no percent-decoding, no empty or
spaced ids), glyph gaps (silent when another of the printable's fonts drew a character mid-word) and
text size (0.05 pt of slack, rounded); and neither the copy rules nor any design check ran on a
printable or a shop listing. A pattern added to a page rule reached no product.

What:
- **One judgement, each medium its own measurement.** `Contrast` (threshold by size and weight, the
  text's opacity over its ground, the worst part of a varied ground), `Ids` (empty, spaced, repeated;
  fragments found as written or percent-decoded, in the check and in the PDF's links), `Glyph_gaps`,
  `Text_size` and `Word_break` serve pages and printables. Each medium keeps only how it finds what is
  under the text (screen frames, paper) and its own floor (9 px, 10 pt, 12 pt on the tablet).
- **The copy rules on every prose lfm ships.** `Text_check.check_blocks` runs the copy engine with the
  project's `copyAllow`, its unscoped `copyBans`, placeholders, triplets and copy.machine on a
  printable's text (one edition, tables left out) and on `listing.md`'s title and description, at
  their lines, under the copy rules' own IDs. `data-reason` excuses copy as on pages, never a leak.
- **The page's checks on paper, by the same engine.** A printed document reads as the paper in every
  variant a page has, so the catalogue runs on an edition as on a page. `Catalogue.media` decides
  every check: run on paper (design, design.media, html.content-model, html.references), judged by a
  shared detector under the printable's rule, or screen only with its reason. A check missing there
  fails the tests, so a new rule is decided for printables when it is added. Findings come once per
  rule and template line, with how many more the line printed.

Found at once on the three codex planners: eyebrow labels over nearly every heading, the planned
Device as `A · B · C` chrome (excused by `data-reason`, as a deliberate choice is on a page).

Second round, one pipeline (2026-12-11). The first round left two finding pipelines (the printable's
own checks in one function with their own grouping, the page's checks on paper beside them), a table of
check names as the guard, every screen variant judged again on paper, and copy orchestrated twice.
- **Media at the definition.** `Check.t` carries `media`: `Both`, `Screen of why` or `Paper`; every
  constructor requires it, so a check is decided for paper where it is written. A screen check that
  another rule judges on paper says so as `paper: <rule>, …`, and a test holds that rule to exist.
- **A printed document is a page.** `Page.paper` (edition, tablet or paper, the sections, the files, and
  whether the plan calls for pictures) makes `Ctx` read it as paper: `Styles.variants` is the paper
  alone, `Ctx.page_of` maps elements to pages. The printable's rules are engine checks
  (`Paper_checks`) beside the page's that hold on paper, run on every edition, ink-saving ones
  included.
- **One grouping.** On paper `Ctx.findings` gives one finding per rule, template line and fix (numbers
  aside), naming its pages ("52 pages from 4 to 106") and how many more like it a loop printed. Two
  findings on one element that ask for different fixes stay two.
- **Copy once.** The page's copy checks run on paper; the copy as written counts each distinct text
  once there (a loop's instruction on every page is written once), so repetition and copy.machine read
  the author's prose, not the loop. Triplets and copy.machine come from `Site.check` on the edition,
  scoped "this printable"; `copyRequires` stay a site page's. Text files and listings keep
  `Text_check`, built from the same steps.
- **Art is planned and held.** Each deliverable block names `Art:`: the pictures and their source
  (drawn by the agent, the owner's, licensed, generated) or `none:` with a reason. `printable.art`
  (error) holds a printable whose plan names pictures to one at least 20 mm on each side; a shop
  listing declares AI-made pictures (`Images:` not none for drawn or generated art).

Third round, from codex run 4 (gpt-6.3-astra, 2026-12-11): 138 pages built in eight minutes with a
drawn Device and art (added after `printable.art` fired), a week finder, menus with their grocery list
behind them for duplex, recipes paired by a shared purchase. What it met in lfm, fixed:
- **Every link goes somewhere.** A link to an empty marker (`<span id>`) was dropped from the PDF
  without a word; it now opens where the marker stands, and a link the PDF cannot place is a
  `printable.refs` error. A `page-ref` written as a span links like one written as a link.
- **Figures in the tagged PDF.** Images with alt text and drawings with a title or aria-label are
  `Figure` tags carrying it, in reading order; decorative ones stay artifacts.
- **Honest CLI.** `lfm skills install` says when it installed nothing and points to
  `lfm skills <topic>`; `lfm config <dir> <key>` shows an unset key's default instead of an error.
- **Findings read once.** Editions join the pages note: "(page 2, in US Letter)", a whole paper by
  its name.

Fourth round, from codex run 5 (2026-12-11): 136 pages, art of its own per part (a jar, an apple, a
bowl, a basket) after the review question on art, a kids' task on every recipe. What it met:
- **Drawings take their paint from the document's CSS.** An inline `<svg>` is drawn by usvg from its
  serialized source, which never saw the page's stylesheet: CSS fills printed as black silhouettes,
  and the proof agreed, reading the same drawing. The serializer now writes each SVG element's
  computed paint (fill, stroke, their opacities, width, caps and joins) into its `style`; paint
  servers keep their attribute. A test paints the written PDF back and reads the colour.
- **Messages name the medium**: "this printable" and "buyers" on paper.
- Left as designed: `data-reason` on a recipe index of equal rows and on stove-side imperatives (true
  peers, a genre), each decision visible in the template.

Fifth round, from codex run 6 (2026-12-12): 138 pages, a drawn harvest bowl on the cover and a picture
per section after the craft review, a two-inch and a five-centimetre print check. One defect of lfm's:
- **SVG written as XML is no repair.** html5ever gives `xmlns` on an inline `<svg>` an empty prefix,
  which the native tree wrote as `:xmlns`; the repair check then saw attributes differ and blamed a
  repeated tag, an error that sent the agent after the wrong cause. Names with an empty prefix are
  written bare, and an attribute difference now names what the browser lost and has instead; only
  extra attributes alone are a repeated tag's.

## 13. Generator defaults ("slop") — Decided (2026-12-06)

Detecting and blocking the look and the wording of generated pages is a core promise of lfm. Everything
Go lfm detects carries over; what it misses is closed. The measuring parts that need layout and pixels
depend on the 6.5 spike.

### What carries over

- **The shared copy engine**: the 17 rules (`copy.tells`, `reveal`, `negative-list`, `superlative`,
  `hype`, `food-filler`, `trailing-clause`, `triad`, `comma-chain`, `unsourced-number`, `emoji`,
  `internal-leak`, `german-dash`, `duplicate-sentence`, `rhythm`, `filler`, `vague-source`), the 51 tells
  with their thresholds, `copyBans`, `copyRequires` and `copyAllow`.
- **Checker copy rules**: `copy.machine` (the AI-text estimate, redesigned and refit: see "copy.machine"
  below), `copy.placeholder`, `copy.actions`, `copy.triplets`, `copy.cross-page`.
- **Added after a survey of about 40 public slop checkers** (2026-12-27), each measured on 127 generated
  and 539 human pages before it was kept; none fires on a human page:
  - `copy.placeholder` reads the label of a picture still to come in 8 languages (32 % of the generated
    pages), on pages only: a printed form may leave room for a photo.
  - `design.numbering` (error): three to nine labels counting 01, 02, 03 (36 %). A list that reaches 10
    is left alone: there the zero lines the figures up. It was a weak signal inside card grids before.
  - `copy.cadence` (warning): two or more headings built only of short full-stop sentences (6 %; one such
    heading, on 28 %, is a decision).
  - Hard offset shadows and repeating stripes are weak signals of `design.surfaces` (13 % each).
  - `copy.internal-leak` knows what chat assistants leave in pasted text and links (`Lfm_lang.Residue`);
    none in the corpora, but nobody writes these tokens.
  - Tried and left out, because human text shows as much of it or modern sites share it: em-dash bans and
    single-word lists ("delve"), staccato and short closing sentences, tight tracking, very large
    headlines, line length.
- **All 22 design rules** with every stock list: 25 stock accents, the violet gradient, 28 shadcn
  tokens, 15 stock sans, 9 display faces, 21 mono families, traffic-light dots, eyebrows, icon-card grids,
  stat strips, stripes, glass, glow, surfaces, scroll reveal, arrows, chrome, proof furniture, stock
  section sets, `design.kit`, `design.defaults` and `design.ground`.
- **Book prose checks** in all 8 languages (`book.copy`, `book.value`, `book.machine`, `book.listing`).

### Every rule reads computed styles

Go lfm reads raw CSS values and only the base context: a glow written through `var(--glow)` passes
(the production kit documents this), and `max-width` queries, dark mode and print are never checked.
Here every design rule reads Stylo's computed values from Blitz (6.5) at the three viewports, in light and
dark. A selector-level trick that changes nothing on screen changes nothing in the verdict.

### One exemption, with a reason

- `data-reason="<text>"` exempts an element and its subtree from copy and design rules alike. It
  replaces `data-slop-skip` and `data-design-reason`.
- The value must be real text (no placeholder, no ellipsis); a citation of a research ID or a concept
  section is the expected form.
- The report counts exemptions per page, so overuse is visible.
- `design.ground`, `copy.internal-leak` and AI-image provenance cannot be exempted.
- Structure that is not prose needs no exemption: breadcrumbs, `<time>`, navigation, quotations of
  research. (Today 128 of 144 `data-slop-skip` uses sit on one breadcrumb partial.)

### Pixels and images (new)

Go lfm never looks at what an image shows. lfm decodes every image anyway (6.2) and Blitz paints every
frame (6.5):

- **Painted ground**: the warm-light ground and noise, paper and grain textures are judged on painted
  pixels, not on CSS values or file names.
- **Visual estimate** (`design.machine`), the visual twin of `copy.machine`: a small calibrated model over
  the frames, with features such as hue concentration, violet and blue gradient area, blurred orbs and
  bokeh, surface uniformity, centred-formula composition, repeated card geometry and empty stretches.
  Calibrated to about 1 % false alarms on two corpora kept in lfm's test data: production pages as the
  human set, and pages from current site generators as the generated set.
- **Image provenance**: C2PA manifests and IPTC `trainedAlgorithmicMedia` metadata identify generated
  images. The concept's Imagery `Source` column states each image's kind (photo, generated,
  illustration, render). A generated image where the row says photo, or standing in for the product, a
  place or a person, is an error.
- **Stock hosts**: Unsplash images, Pexels, Shutterstock and iStock join the placeholder hosts.
- **Sameness within a site** (`design.cross-page`): perceptual hashes of each section's frame flag
  near-identical sections on different pages; shared components are excluded.

### Every surface a buyer sees

The copy engine and the AI-text estimate run on decks, documents, printables, spreadsheet start guides,
listings and download pages. The design rules also run on printables and download pages. Decks and
documents get a stock-theme check: default Office themes, their colours and their stock fonts.

### Language packs

One data set per language, for all 8 languages: tells, filler, superlatives, hype, weak action labels,
section headings, proof claims, stock names, hedges. Pages, books, decks and documents share it; page
copy covered only German and English until now. Every entry carries examples that must and must not
match, run by the tests. Language detection covers the same 8.

Built so far (2026-12-13): the tells of generated text are one vocabulary per language,
`lib/lang/data/tells/<lang>.txt` read by `Lfm_lang.Tells`: copy.machine's habit counts, the copy
rules (`copy.filler`, `copy.tells`, `copy.vague-source`), papers' excess vocabulary and unsourced
claims, and the prose of every Markdown deliverable (`deck.content`, `document.content`,
`book.reader`, `paper.writing`) read the same entries. Stand-in text is one `Lfm_lang.Placeholder`,
brand names one `Lfm_lang.Brands`, emoji one `Lfm_base.Utf8.emoji`, number marks one
`Lfm_base.Numbers` (CLDR), quotation marks and units one `Lfm_lang.Typo`.

### Severity: teeth by default

- Strong signals are **errors**: the violet gradient, stock accents in use, eyebrows, icon-card grids,
  gradient text, internal leaks, placeholder hosts, AI-image provenance, `design.machine` and
  `copy.machine` above threshold.
- Weak signals warn and add up in `design.defaults`.
- Production raised these by hand on every horizon page; that is now the default.

### Speed

All patterns of a language compile into one automaton that scans the text once. Design rules are facts
of the one fused walk (6.1). `copy.machine` stays at about 2 ms a page; `design.machine` reads frames
Blitz paints anyway.

### copy.machine — Decided (2026-12-07)

Go lfm's estimate (`internal/aitext`) is not ported number for number. Three of its 29 features are
DEFLATE sizes from Go's own compressor, and its weights, human baselines and thresholds were fitted to
exactly those numbers on a corpus that is not in the repository. Reproducing a compressor's quirks to
keep weights nobody can refit is the wrong trade. The estimate is rebuilt from what each feature
measures, on a corpus rebuilt from its documented sources, with training as a reproducible tool.

**What it estimates.** Whether a text shares the measurable habits of generated prose. It reads running
prose only: blocks of ten words or more that hold a sentence, never headings, labels, buttons or short
list items, the same in the corpus and on a page. Prose is cut into windows of about 500 words; below
150 words there is no estimate. A window is likely when its log-odds exceed its language's threshold
for either profile; a text of two windows or more is judged on the mean of its windows' log-odds,
against a document threshold where the language has 100 human documents or more to calibrate one, else
against the window threshold. The score shown is the sigmoid of that margin, so 50 is the threshold. A
flag names up to three signals in words, from the window that scores highest, and up to three passages:
the paragraphs whose removal lowers their window's score most, with their lines.

**Features.** 30 per window: counted in OCaml from each paragraph once (`lib/lang/machine.ml`), plus
predictability from Rust.

- *Rhythm*: sentence and paragraph length variation, mean sentence length, the shares of sentences
  under 6, 8 to 20 and over 30 words, one-sentence and two-to-four-sentence paragraphs.
- *Punctuation*: commas, semicolons, parentheses, colons, questions and dashes per sentence, asides
  (semicolons, parentheses, dashes, questions, exclamations) per sentence, punctuation entropy.
- *Vocabulary*: moving-average type-token ratio (100 words), word-length spread, sentence-opener
  diversity, repeated trigrams, the share of the ten most common words.
- *Language habits* (`lib/lang/machine_lang.ml`, 8 languages): participle clauses after a comma,
  abstract nouns, first- and second-person words, fillers and particles (evidence only above the human
  mean), the habits of current models (over-used words and phrases, gap constructions such as "it's not
  X, it's Y", corrective framing across two sentences). Elisions (French j', m', n') match as prefixes.
- *Predictability* (`native/rust/src/predict.rs`): bits per byte under an adaptive byte context model,
  orders 0 to 5 interpolated with Witten-Bell weights, alone and primed with three reference texts of
  the window's language: stock generated copy and plain current-model output (both written for lfm), and
  human prose (Wikipedia, CC BY-SA, from articles the corpus does not hold), in
  `native/rust/assets/references`.
  Priming adds a reference's counts, built once per process, to the window's growing counts, so one
  pass scores the window alone and after each reference. Four features: bits alone, and the bits each
  reference saves.

**Engine and orchestration.** The site rules collect every page's prose and send all windows in one
call to the pattern engine and one to the predictability engine, which scores windows in parallel and
returns bits per paragraph; passage ranking recounts a window without one paragraph from the
per-paragraph counts (later paragraphs keep the bits they cost with it, an approximation) instead of
calling the engine again. Measured (`bench/machine_loop`): 1.9 ms for a 700-word page and 3.6 ms for a
2,400-word chapter, passages included. The first call of a process also compiles the language's
patterns and builds its reference tables; in a one-page compile with 700 words of prose,
copy.machine adds about 5 ms in all (35 ms against 30 ms for the same page without prose).

**Model.** Two logistic profiles over features standardized against each language's human writing:
`older` (the even, repetitive prose of older models) and `current` (polished prose that never repeats a
phrase and drops asides). Shared weights are fitted on all languages; each language refines them, held
close to the shared fit by an L2 penalty toward it. Languages without a pack are read against an
`other` baseline with the language-specific features left out. Signals are the features that
contribute most above a floor, each described in the direction it moved, against the human median.

**Corpus.** Kept outside the repository (`~/.cache/lfm-corpus`); the repository holds the fetcher
(`train/corpus.ml`, sampling through Hugging Face's dataset API), the manifest of every human
document with its hash, the prompts (`train/prompts.jsonl`) and the generator.

- *Human*: Wikipedia (2023-11), Project Gutenberg and multilingual C4 (crawled 2019) in all 8 languages,
  and the human texts of the COLING 2025 multilingual MGT set (English, German, Italian). C4 pages pass
  the quality and repetition rules of Gopher's MassiveText (Rae et al. 2021, `train/gopher.ml`),
  and paragraphs two pages of a sample share are removed as template text. Web copy and books are
  tagged as lfm's genres.
- *Generated*: 600 texts in lfm's genres (book chapters, landing pages, blog posts, shop listings,
  newsletters, columns), half of them asked to sound human: 480 across the 8 languages and a second
  round of 120 in Portuguese and Italian on new topics, written by Claude Opus 5.5, Sonnet 5.5 and Haiku
  5.5 (one Message Batch each round) and GPT (gpt-6-luna, gpt-6.2-sol) through chatoyant. The `older`
  profile learns from COLING's older-model texts.
- Each source is a group; no group is split across fitting and evaluation.

**Training and calibration** (`train/train.ml`, never shipped): features with the code the rule
runs, a fit with every source group held out in turn, and `--write` for `lib/lang/machine_model.ml` and
`train/report.md`. Baselines (two moments a feature) come from all human text, so holding out a
large source does not move its language's baseline; weights and thresholds never see the held-out
source. Thresholds keep at most 1% of unseen human windows above them (2% in lfm's genres), with the
false-alarm budget split between the profiles where it catches the most generated text. The report's
rates are cross-calibrated: thresholds from one half of the documents, measured on the other, both ways.
`--diagnose LANG` prints how far generated windows sit from human ones per feature and the human windows
that score highest. Known limits are the report's: Portuguese and Italian catch least, and the older
profile has data in three languages only.

## 14. Intensity — Decided (2026-12-06)

Intensity is the scale of a page's ambition and the most important setting in lfm. **Restrained** is
professional and lean. **Immersive** pulls every register of web design to make every section a rich,
interactive, gorgeous experience. The build measures the level and enforces it.

### Today

It is declared in `concept.md` (`## Motion`), and one warning differs by level (media in every section,
immersive only). Restrained and balanced behave alike; an invalid value behaves like restrained. Every
production page is immersive, set by the owner; horizon raises the rules to error by hand. `design.motion`
still tells immersive pages to have one orchestrated moment.

### Where it lives

- `"intensity": "restrained" | "balanced" | "immersive"` in `lfm.json`; `lfm-root.json` sets it for a
  site. Default: `restrained`.
- Pages only raise it (section 2, limits only tighten): the site's level is a floor.
- The concept keeps `Intensity reason:` with a citation; the level is stored once, in config.

### The registers

Each section of the built page gets a profile, measured with Blitz geometry and the script tier's virtual
clock (6.5):

| Register | Measured as |
| --- | --- |
| Media | Real media (photo, video, canvas, illustration, render) covering a share of the section; icons excluded |
| Motion | Distinct moments running on the virtual clock: entrances, scroll-linked scenes, loops, sequences |
| Interaction | Elements that respond to input with more than a colour change: toggles, sliders, calculators, drag, reveals, cursor- or scroll-driven scenes (synthetic events, state compared before and after) |
| Typography | Display scale (largest to body ratio), type roles in use, a typographic moment in the section |
| Composition | The section's layout skeleton (from geometry); variety across sections; full bleed, overlap, layering |
| Colour and depth | The section's ground and surfaces; change between sections; depth through layering and light |
| Detail | Art-directed assets, custom drawings, micro-details (borders, rules, textures from the concept) |

### The contract per level

Starting numbers, calibrated on the production corpus (horizon's 22 pages as the immersive reference):

| | restrained | balanced | immersive |
| --- | --- | --- | --- |
| Registers per section | lean: consistent skeleton, one type system | at least 2 beyond text | **all**: media, motion and interaction in every section, plus composition, typography, colour and detail |
| Media | first screen | at least half the sections | every section, at least 20 % of its area |
| First screen (phone and desktop) | a sized image or poster | media covers ≥ 30 % | media covers ≥ 50 %, and it moves or responds |
| Motion | exactly one orchestrated moment, plus feedback | 2–4 moments | at least one per section, with scroll-linked scenes |
| Interaction | forms and feedback | at least 1 interactive element beyond forms | at least one per section |
| Composition | consistent | no three consecutive sections share a skeleton | no two consecutive sections share a skeleton |
| Default budgets (`imageKiB`, `firstScreenKiB`, `videoKiB`, `jsKiB`) | tighter than today | today's | higher, so immersive pages need no hand-raised budgets |

Budget defaults follow the effective intensity. The tighten-only check (section 2) compares a page's
budgets with the root's after the intensity defaults are applied, so raising intensity is not a
loosening.

- Restrained has a **ceiling** as well as a floor: more than one moment, or decoration beyond the
  concept, is a finding. Lean means lean.
- Contract findings are **errors**. Each names the section and the registers it lacks:
  `intensity.section  "Pricing" lacks motion, interaction (immersive: every section has all)`.

### The concept plans it

For balanced and immersive, each Spine item names what its section brings, for example
`Pricing: compare plans · media: … · moment: … · interaction: …`. The Imagery table has a row per
section that needs media. The page is checked against the plan, and the plan against the level.

### Applies at every level

- Under `prefers-reduced-motion` movement really stops (measured on the virtual clock).
- Anything moving longer than 5 s can be paused.
- Animations touch only `transform` and `opacity`; none triggers layout or paint on every frame.
- Informative loops are captioned; content reads without animation and without JavaScript.

These are what make immersive affordable: rich, and still fast, cool and accessible.

## 15. Order of work

1. **Skeleton.** The tooling, DX and OCaml setup in shape first: dune project and profiles, the
   native-archive pipeline (build once, fetch by key), `lfm_tty`, diagnostics, the complete CLI surface of
   section 7 with every command answering "not implemented yet" in the final report format, the test
   runner with time budgets, benchmarks, CI as one job. The intended UX and DX are fixed before any
   feature. Then each feature lands as a small, modular, measured step, and the next starts only when the
   last is excellent; nothing is rushed in for speed of progress.
   **Done (2026-12-06):**
   - Layout: `bin/` (the `lfm` executable), `lib/{base,tty,native,cli}`, `native/` (one Rust crate, one
     Go module, `ensure.sh`, `emit_flags.sh`), `vendor/fennec-hunt/`, `bench/`. The Go implementation
     stayed beside it until the cut-over (2026-12-22, version 0.3.0), which deleted it: tag `v0.2.12`
     keeps it.
   - The command line of section 7 is complete as data (`lib/cli/spec.ml`); the parser, every
     `--help`, the guide and every usage error come from it. Usage errors are `lfm.usage` findings
     with a did-you-mean fix and exit 2; `build`, `serve`, `doctor` and `help` point at their
     replacements. `version` already reports both archives.
   - Native archives: keyed by a hash of their sources and lock files, built once into
     `native/_prebuilt/<key>-<os>-<arch>/` (about 20 s), fetched from a `native-<key>` release asset
     when one exists, and only copied into `_build`; `dune clean` keeps them.
   - Tests: inline `let%test` everywhere, a 50 ms budget per test, lean output with the slowest
     tests. `dune build @bench` checks the product budgets on the built binary.
   - CI: `.github/workflows/rewrite.yml` (now `ci.yml`), one Linux job (format, build, test, budgets) with the
     archives and the opam switch cached.
   - Measured on the M5: process start 3.1 ms (budget 10 ms; the Go runtime adds 0.9 ms); clean
     build with archives present 2.1 s; incremental build after one edit 0.27 s; `dune test` 0.8 s.
2. **Templates and the site.** Jinja subset, site, inheritance, links, components, build and publish.
   First target: one production site (anonyfox.com or horizon) ported by hand as the reference and built in
   under a second.
   **Progress (2026-12-06):** done and tested: positioned JSON; discovery with every rule violation;
   inheritance with origins; the schema (lfm's keys, root-only keys, tighten-only, unused keys); the
   Jinja subset's parser; the HTML-aware structure pass and contextual escaping; the static checker
   (every branch, shapes, component inputs, calls both ways); the tree renderer; the page model
   (paths, parent, children, ancestors, site); links against the page graph, sitemap and robots;
   targeted compiles; the site lock; atomic publish; `lfm config`, `lfm compile`, `lfm init`. A
   150-page site compiles in about 90 ms on one thread. CSS and JS assets are done (2026-12-06): Lightning
   CSS and esbuild linked, batched per compile, CSS and JS as templates, the three bundling
   modes, components shipping exactly where they render; the 150-page benchmark with CSS and JS on
   every page compiles in about 125 ms. Images and files are done (2026-12-06):
   - **References.** Every file reference resolves from the folder of the file it is written in. The
     renderer marks component output and slot content with its origin. A config value resolves from
     its config file's folder. CSS `url()`s resolve through Lightning CSS's dependency report. The
     boundary checks are `assets.outside` and `assets.missing`.
   - **Images.** One header-only probe call and one encode call per compile: orientation, sRGB through
     moxcms (identical to LittleCMS on a P3 test), metadata dropped, Lanczos, WebP q78.
     - `srcset` is 1× and 2× from `width`; otherwise the fluid steps up to the source; `images.sizes`
       when neither is given.
     - An authored `srcset` keeps its candidates.
     - AVIF, animated images and static SVG ship as they are.
     - SVG templates are rendered per owner.
   - **Sharing.** Share cards come from an SVG template named by `socialImage.src`, rendered per page
     with resvg as a 1200×630 mozjpeg JPEG. `og:image:*` comes from the real file; the X tags and
     `og:image:alt` are filled.
   - **Icons.** Favicons from one source: ICO, apple-touch, manifest 192/512 and maskable, the web
     manifest, `/favicon.ico`, and the identicon.
   - **Fixed-URL files.** `public/` and `_public/` ship as they are.
   - **Cache and timings.**
     - The cache is `.lfm/img/` with mark-and-sweep after full builds.
     - Cold: 30 six-megapixel photos (245 variants) take 4.4 s on all cores.
     - Warm: 6 ms. One changed width costs about 0.1 s.

   Pages run in parallel on Eio (2026-12-06), which completes step 2.
   - **The pool.** `lfm_par` is one `Eio.Executor_pool`, one worker per core beside the main domain.
     It starts on the first map large enough to need it.
   - **What runs per page in parallel:** config loading, rendering, the page CSS/JS templates,
     reference collection and rewriting, placement, link checks, serialisation, and publishing's
     writes and deletes. Each page returns its own findings and the fields it read; the few shared
     tables in the media rewrite sit behind one lock.
   - **Determinism.** Output and reports are byte-identical on one domain and on all; an inline test
     holds it.
   - **Measured** on a loaded M5 (medians):
     - 150 pages: 117 → 101 ms.
     - 1,000 pages with a footer linking every page (a million anchors): 1.87 → 1.05 s.
     - Render scales to about four domains. Past that, minor collections that pause every domain set
       the limit; a 1M-word minor heap gained about 10 %.
     - Publishing is bound by filesystem metadata: about 25 ms per 300 entries on APFS, parallel or
       not.
     - Deleting the old output in the background of the next compile, under `.lfm/`, would hide that
       part. Not done for that reason; a later change keeps the replaced output on purpose, as the
       spare the next compile builds in (step 3, "Publish keeps a spare").
   - **Along the way:** tree walks share unchanged subtrees instead of copying them, a loop builds
     `loop` only when its body reads it, and placement measures a page without serialising it.

   Recorded for step 3:
   - Lightning CSS keeps an unparseable value or an unknown property as tokens without a warning, so
     the CSS facts check them (a known property whose value does not parse, a near-miss property name).
     Done as `assets.css-dropped` (`lib/compile/compile_rules.ml`): an unknown property or value and a
     broken selector are warnings at their line. A near-miss name is not suggested.
   - Image `width`/`height` inference waits for the style model: adding a dimension attribute is safe
     only where no author CSS sizes the image on one axis alone. Go lfm needed a selector-matching
     screen for this; the style model answers it exactly.
   **Consolidation before step 3 (2026-12-06).** Two independent reviews of the new code, then one
   pass over all of it. What it settled:
   - **The rule catalogue exists.** Every finding is made through a rule defined once, with its
     severity and summary: `Base_rules`, `Site_rules`, `Tmpl_rules`, `Compile_rules`, `Cli_rules`.
     - No rule ID is a string at a call site.
     - A duplicate ID fails at start-up.
     - The catalogue is written only while modules initialise, on the main domain.
     - Step 3 adds families to it rather than creating it.
   - **Locations are honest.** A finding's location is a file with an optional position. A
     whole-file finding no longer claims line 1.
   - **Engines fail loudly.** Answers are decoded strictly. A malformed answer, a panic or an
     engine's own error is a `build.engine` finding; none falls back to an empty default (a Rust
     panic used to ship pages without CSS, silently).
     - Rust isolates every image task: a panic used to hang the worker pool.
     - Go recovers panics.
     - The archive key includes the compiler versions; toolchains are pinned in
       `rust-toolchain.toml` and `go.mod`.
     - The three most recent keys stay.
   - **Templates.**
     - **Linear.** A 240 KB single-line template went from 2.7 s to 5 ms; a 390 KB comment from
       2.3 s to 4 ms. Statements split at any whitespace, and every expression is located exactly.
     - **Typed.** Filters and tests are variants, so parser, checker and renderer cannot disagree.
     - **Components.** A component that calls itself is a `template.render` finding with its path
       (it used to hang the checker). Errors inside a component are located in its own file.
     - **Scoping.** One rule, as in Jinja: elements and `if` branches share the scope, while loops
       and call bodies have their own. After an `if`, a name counts as set only when every branch,
       `else` included, sets it.
     - **Text.** String filters and slices count code points, with simple case mapping for Latin,
       Greek and Cyrillic.
   - **Compile.**
     - **Attributes.** `Html.Attr` reads attributes as plain text and writes them escaped; no other
       code escapes by hand.
     - **Smaller modules.** Media splits into `Head`, `Ext`, `Index`, `Variant` and `Bundling`.
     - **Orchestration.** `lfm compile` runs from `Lfm_compile.Compile` with a typed summary.
   - **Effect.** The 150-page benchmark went from 106 to 78 ms. All 152 tests run in about 1.5 s.
   - **Every remaining item, then.** No partial function is left where a value can be missing.
     - The template builder keeps its root apart from the open elements, the Site model links pages
       to their parents directly, and render groups cannot be empty.
     - The parallel map's chunks return their own results. This also fixed empty trailing chunks,
       which failed on 50 pages with 3 domains.
     - Folder discovery classifies each entry as page, group, shared, skipped or violation, then
       folds.
     - Site settings (URL style, base URL) live on the model, decided in one place.
     - Every command answers with one `Report`; `lfm config` and `lfm version` carry their values
       as `data`.
   - **Releases.**
     - `release/build.sh` makes `dist/lfm-<version>-<os>-<arch>.tar.gz` with a `.sha256` beside it.
     - Linux builds on Debian in Docker and must be fully static (glibc; section 10 says why not
       musl). Each binary then creates and compiles a page on a plain Debian and a plain Alpine.
     - Archives are reproducible (fixed owner and time, gzip without name or time); base images are
       pinned by digest.
     - macOS may link only libSystem and system frameworks.
     - `release/publish.sh` uploads binaries and native archives. `ensure.sh` unpacks a fetched
       archive only when its `.sha256` matches.
     - Go builds with `netgo,osusergo`, so no libc NSS is needed.
     - The Release workflow (`release.yml`) runs all of this by hand.
     - The CI budgets re-measure a budget that is over, up to three times, and print the machine's
       process-spawn floor beside them.
   - **Review round 1: 76 findings, all fixed.** Two independent reviews, with every item fixed, each
     with a test where it could have one.
     - *Security*: expressions in `srcdoc` and in a refresh `<meta>` are refused. An SVG's image
       files are read only beside it and inside the site. CSS `@import`s and JS imports stay inside
       the site. A page's `null` cannot remove a limit.
     - *Correctness*:
       - Discovery resolves `.`, `blog/` and `..`.
       - JS bundles under non-ASCII paths, and lazily imported scripts ship.
       - The site lock is a kernel record lock.
       - Publishing recovers an interrupted swap and swaps in one step where the OS can.
       - The index keeps the stamp taken before reading.
       - `srcset` parses as the spec says, and public files collide without case.
       - Floor modulo, filter signatures checked from one table, `sort` with `reverse` and
         `case_sensitive`, negated guards.
     - *Robustness*: decoded pixels fit a memory budget, and the JPEG probe reads markers only. CMYK
       JPEGs and unreadable fonts are reported. Unexpected exceptions become `lfm.internal` (exit 3).
       A vanished reader keeps the exit code.
     - *Releases*: the Linux binary is glibc-static (section 10), tested on Debian and Alpine.
       Archives are reproducible and checksummed.
     - *Hygiene*:
       - Test fixtures are `let%fixture`, absent from release builds; a stripped build in CI proves it.
       - One walk each over expressions and nodes; one component record; shared `Url`, `Fs.relative`,
         `Fs.absolute`, `Text.at` and `Utf8.begins`.
     - *Budgets* are measured as C1 states them: cold, and a failing run fails. One page went from
       36 ms to 14 ms once the root search stopped listing parent folders and icon PNGs were tuned.
     - 214 tests.
   - **Review round 2: 49 findings, all fixed.** Two fresh reviews of the result.
     - *Security*: the JS tracker knows regexes and template literals, and printed literals are inert
       in any context (`/`, `'`, `` ` ``, `$` escaped). CSS values cannot open comments. No
       expressions in framework attributes (`@`, `:`, `x-`, `v-`, `hx-on`) or in SVG animations of
       `href`.
     - *Data safety*: publishing builds beside a live output it never touches until the swap. A
       symlinked output folder is published where it points; nothing is deleted through a link.
     - *Releases*: macOS binaries target 13.0, checked. CI jobs are split by permission. Only drafts
       take binaries. The archive key includes the C toolchain and libc.
     - *Correctness*: `| items` is a list; filter arguments and `selectattr` tests are checked; set
       and for bind fresh names; nesting caps instead of stack overflows; Python's `replace("")`;
       overflow is a finding; dotted config keys resolve against real keys. Usage mistakes exit 2
       everywhere, and lost output is an error. Index stamps carry ctime and a format header.
     - *Engines*: one copy fewer per blob each way, `LFM_DOMAINS` caps them too, and the memory
       budget counts what a decode really holds.
     - *Tests*: properties over generated template pieces for parser, structure, checker and
       renderer. Engine tests through the FFI: colour profiles, JPEG markers, malformed frames, random
       bytes. A warm budget. 255 tests.
   - **Review round 3: 60 findings, all fixed.** Two fresh reviews; one finding (colliding script
     names) proved not to happen, and a test now pins that.
     - *Security*: the JS tracker knows condition parentheses and escapes in code; `tojson` is refused
       inside literals; comments end where browsers end them; holes are refused in more framework
       attributes.
     - *Data safety*: an output folder that is a mount point is published inside it. An exchange that
       worked but whose cleanup failed is a warning, not a lost publish. Unreadable or vanished files
       are findings at their reference, never `lfm.internal`.
     - *Correctness*: one rule for a base URL with a path: `page.path` is where the page is served
       (`/docs/pricing/`), and links, the link check and the sitemap all use it; a root path outside
       it is another site and must come from the config. `srcset` candidates are at least 10 % apart.
       CSS `url()` findings carry line and column. `page.jsx` is an entry like the others.
     - *Engines*: the image cache key is the native archive's key. Encode failures say whether the
       disk or the image failed, from Rust, not from English text. An engine's answer stays in its
       memory and each blob is copied out once. Same-size images are not copied before encoding.
     - *Releases*: native archives are keyed and cached by `ensure.sh --key`, built without a token,
       attested and verified against `Anonyfox/lfm`. Releases tag their own commit and upload only
       their own version. Script failures inside `$( )` reach their message; temporary files go on
       every exit.
     - *Tests*: a warm compile probes and hashes nothing (the media test fails if the index stops
       answering); the warm benchmark has its own 250 ms budget. 279 tests.
   - **Review round 4: 50 findings, all fixed.** Two fresh reviews.
     - *Security*:
       - No expression where a raw element's end tag could begin (`</sty{{ … }}`), which also
         crashed the parser.
       - The JS tracker knows postfix `++`/`--`, property names that look like keywords (`x.in`) and
         the `-->` line comment of classic scripts.
       - SVG and MathML `<script>`/`<style>` are ordinary elements, as browsers parse them, and take
         no expression.
       - A CSS value goes only into a declaration's value, never where it could add rules or an
         `@import`.
       - Terminal control characters in findings are made visible.
     - *Data safety*: bind mounts on the same device are found in `/proc/self/mountinfo` and
       published inside; a dangling output link gets its folder; symlinked public folders leading out
       are reported once, never walked.
     - *Supply chain and CI*:
       - `cargo --locked` and `go -mod=readonly`.
       - Archives are fetched with a token and built without one.
       - Release builds can only read; one job attests and publishes.
       - Third-party actions are pinned by SHA.
       - Published keys are not rebuilt.
       - The budgets measure the release binary.
       - Rust and Go unit tests run in their own job.
     - *Engines*: the answer block is allocated before the engine runs; Go answers are freed without
       entering Go; problems decode strictly; a header over 100 MP gets lfm's message; the JPEG probe
       skips segments unread; fonts and SVG images are keyed through the index.
     - *Correctness*:
       - `checkout` takes any https URL.
       - `site.url` is the normalised base.
       - `for` and `set` names are snake_case.
       - `upper` gives SS for ß.
       - Integer `%` cannot overflow, and numbers beyond the float range are refused.
       - Fragments match percent-decoded.
       - `--json` after `--` is a positional.
     - *Speed*: search and `replace` are linear (KMP); fuzzy matching skips words too far apart in
       length. 300 tests, 6 Rust, 2 Go.
   - **Review round 5 (the last): 40 findings, all fixed.** Two fresh reviews.
     - *Security*:
       - Blocks inside an SVG script or style no longer get past the refusal.
       - The JS tracker reads on past a printed value. A "/" it cannot decide (after `}`, `of`,
         `yield`, `await`, `let`) refuses values on its line.
       - A character reference where a URL's scheme is read is refused, and so is a value in
         `style=""` after one.
       - CSS values cannot form a comment at their edges.
       - HTML tags that break out of SVG are refused there.
       - C1 control characters never reach the terminal.
     - *CI*:
       - One architecture name and `ensure.sh --asset`, so published keys are seen.
       - `build.rs` lets plain cargo build.
       - Attestations are trusted from the publishing workflow only.
       - The Docker image reads the toolchain pins from their files.
     - *Robustness*:
       - Inside a mount point, a swap that fails midway is rolled back.
       - Lock failures are typed, with an in-process guard per site.
       - A vanished file ships as a file, never an empty data URL.
       - Base URL hosts and paths are validated.
     - *Types*:
       - `Lit.lang = Js | Css` replaces `~js:bool` and element names.
       - Flags are looked up by their spec value.
       - `Schema.Key` spells lfm's own keys once.
       - One inert JSON escaper serves both `tojson` and scripts.
     - *Tests*: value fixtures must be written out (a ppx rule), so no binary computes test data at
       start-up. KMP and `replace_all` properties use a two-letter alphabet. The attack property has
       11 contexts. 306 tests, 9 Rust, 2 Go.
   - **Consolidation after the reviews.** `Placement` holds the whole escaping policy: every place
     a value is refused is one typed reason with one wording, and Structure only decides which one
     applies. Redundant memo tables and clumsy helpers left by fixes were folded away.
   - **Media split into its stages (2026-12-06).** `Media.run` was one 800-line function whose five
     stages shared closures. It is now a 30-line orchestration over four modules, each with its own
     interface:
     - `Media_state` holds the run's sources, findings, lock, cache and index, with probe and digest.
     - `Media_resolve` collects and resolves references and finds icons.
     - `Media_plan` decides what ships and encodes it.
     - `Media_place` inlines or ships every reference and rewrites the pages.
     Each stage hands the next an abstract result with accessors, so no stage reaches into another's
     tables. A media site in all three bundling modes, cold and warm, gives byte-identical output,
     index and findings before and after.

3. **HTML parser and the rule catalogue**, ported family by family; `lfm check`.
   **Progress (2026-12-06):** taken module by module; each lands tested and measured before the next.
   - `lfm_html`: the tree, escaping, attributes and the serialiser are a library of their own, so the
     parser and the rules build on them without the template engine. `escape_text` counts first and
     writes once into a string of the exact length; on text with references that halves its time.
   - `lfm_native` is one module per engine over one C boundary (`Engine`): `Css`, `Js`, `Image`,
     `Html5`.
   - **`Html5`: html5ever behind the boundary.**
     - Bytes are decoded as browsers decode them, in this order: a byte-order mark, the transport's
       charset, the spec's `<meta>` prescan over the first 1024 bytes, then UTF-8. Decoding uses
       `encoding_rs`; invalid bytes are marked.
     - Pages are parsed by html5ever into an arena sink (Rc nodes, weak parents, names borrowed
       from their node). Nesting is capped at 512 as Blink caps it, and template contents count
       through their template.
     - The tree crosses as a compact pre-order stream. OCaml reads it strictly (every length checked
       against what is left) into lfm's own tree, escaped as lfm's pages are. Raw-text bodies stay
       as written, SVG and MathML names keep their case, and `alt=""` stays distinct from a missing
       alt.
     - Each element's line goes in a side array in pre-order. Implied elements take the line of the
       token that implied them. The first 200 parse errors are kept with their lines; all are
       counted.
     - Many documents go in one call and are parsed in parallel; their trees are read on the pool.
     - Measured: a 2.2 MB news homepage (7,848 elements) parses in 15 ms in Rust and reads in
       4.6 ms. 30 copies of it in one call take 155 ms. Linking html5ever changes neither start-up
       nor compile times (old and new binaries measured back to back).
     - The Rust side scales about 4.3× on 10 cores: memory and the allocator. A faster allocator is
       the candidate when `lfm check` on large sites asks for it.
   - **The oracle (6.1), on every compiled page.**
     - Every page's shipped bytes are parsed by `Html5` in one call, as UTF-8 (lfm says so, so
       nothing is sniffed).
     - `Lfm_html.Repair` compares the result with the tree every rule saw, as structure: elements by
       name (case aside) and attribute names, and runs of text by place. Spaces between elements,
       comments and doctypes do not count. Elements with an optional start tag (html, head, body,
       tbody, colgroup) stand for their children. Raw-text bodies (noscript, iframe and others,
       with scripting on) are not compared.
     - The first difference becomes `html.syntax`, at the page's template, with a message for each
       repair a browser makes: a block in `<p>`, body content in `<head>`, nested links or forms,
       stray table content, repeated tags.
     - The compare walks both trees through reusable per-depth cursors and allocates nothing as it
       steps. A first version built a list per level and spent 3.5 ms on the 150-page site; this
       one spends 0.46 ms. Walking both trees bare takes 0.2 ms.
     - The whole stage takes about 6.9 ms of that site's compile. html5ever takes about 5 ms of it,
       reading the trees about 1 ms.
     - Writing it found two bugs in `Structure`'s test for foreign content.
       - `foreignObject` was matched only as written, so `<foreignobject>` (which the parser reads
         the same) left its HTML children treated as SVG. Names are now compared case aside with
         `Text.equal_ci`, which allocates nothing.
       - An integration-point name (`title`, `desc`, `mi` and others) evaluated the rest of the open
         elements twice. Deep nesting of such names took exponential time. Now each open element is
         looked at once.
   - **Every element knows where it was written.** `Html.Element` carries `at = {file; line}`.
     - The renderer sets it from the template being rendered: a page's, a component's, or the
       caller's for a slot.
     - html5ever sets the source line.
     - Elements lfm adds itself are `nowhere`.
     - Html5's separate line array is gone.
   - **The rule engine (`lfm_check`)**, as 6.1 describes it:
     - **Rules see the browser's tree.**
       - The oracle's compare also aligns the two trees (`Repair.align`). Each element of the
         browser's tree gets the `at` of the page element it matches.
       - So checks see implied `html`, `head`, `body` and `tbody`, and any repair, as visitors
         get them.
       - Findings still name the template file and line the author wrote, inside components too.
       - Implied elements, and those after a repair, point at the page's file.
     - **`Dom`** flattens a page in one walk into arrays in pre-order.
       - Each element has its parent, depth and last descendant, so a subtree is a range and
         children and siblings are array steps.
       - Names are as the parser reads them; namespaces follow the integration points.
       - Flags are computed on the way down: in a template, hidden, inactive (hidden, inert,
         template, closed dialog or details, a details' summary excepted).
     - **`Tag`** interns HTML element names; dispatch is an array per tag.
     - **`Ctx.Fact`**: typed facts keyed by `Type.Id`. Each is computed once per page on first use,
       and a fact that needs itself is refused by name. There is no central object.
     - **`Check`** is rules as data: the rules a check reports, and the tags it visits (every
       element, some tags, or none for a whole-page check).
     - **`Engine`** works per page:
       - one walk dispatches each element to the checks that asked for its tag;
       - each check's `finish` reports what needs the whole page;
       - checks whose rules are all off do not start;
       - a failing check becomes one `lfm.internal` finding and the others go on.
     - **Levels** come from the page's `rules` config: off drops a finding, warn and error set its
       severity. A rule never picks its severity: where Go mixed one concern's warning and
       error, there are two rules.
     - **`Scope`** keeps the nearest open ancestor of a kind as the walk goes down, so nesting
       checks are constant time however deep the page.
     - Rules have `help` (what `lfm rules <id>` explains). `lfm.internal` moved to `lfm_base`.
   - **The html family**:
     - `html.document`: the doctype (missing, legacy, repeated; legacy-compat allowed) and the
       encoding declaration (not UTF-8, repeated, or ending after byte 1,024; comments skipped,
       http-equiv included).
     - `html.charset` (warning): no encoding declared. It was a warning inside `html.document`.
     - `html.content-model`, `html.ids`, `html.references` and `html.json` as in Go, with three
       differences:
       - template content may hold any element, so its parent is not checked;
       - nesting uses `Scope` instead of walking up from every element;
       - a same-page fragment without a target is `links.fragments`, already checked site-wide.
     - `html.syntax` stays with the oracle. `html.client-shell` comes with the text facts.
     - The Rust stream now carries a doctype's public and system identifiers.
     - Cost on the 150-page site: the check stage takes 2.5 to 5 ms.
   - **`Href`: URLs as browsers read them.** It follows the WHATWG URL Standard's basic parser,
     in OCaml:
     - special and opaque schemes;
     - credentials;
     - IPv4 in its legacy forms and IPv6, serialised canonically;
     - the percent-encode sets;
     - dot segments;
     - relative resolution, including scheme-relative URLs and backslashes in special URLs.

     Non-ASCII hosts are kept and marked rather than mapped through IDNA. Tests are drawn from
     the web-platform-tests URL data, plus a property: never raise, and an `href` parses back to
     itself. Every links, seo, sharing and commerce rule reads URLs through it.
   - `Lang_tag`: BCP 47 syntax. Language subtags of four to eight letters are refused, so a
     language's name written by mistake fails.
   - `Web.public`: Go's public-URL policy. It accepts an absolute http(s) URL; it refuses local
     names, private, loopback and link-local addresses (IPv4-mapped ones included), credentials
     and fragments.
   - **The seo family, head part**:
     - `seo.metadata` (errors): a repeated or misplaced title; a missing, repeated, misplaced,
       non-public or query-bearing canonical, or one that is not the page's url (compared after
       parsing, so `X.dev:443` equals `x.dev`).
     - `seo.listing` (warnings, split from Go's mixed `seo.metadata`): a missing or empty title
       or description, a repeated or misplaced description, a missing or malformed html lang.
     - `seo.indexability` and `seo.snippets` read robots meta tags and `X-Robots-Tag` headers
       (`Page.robots_header`, filled by `lfm check`).
     - `seo.headings` and `seo.content` come with the accessibility facts.
     - Pages now carry their configured `url`.
   - **Measured, then fixed.** A per-check profile of the 150-page site showed three costs:
     - `html.references` asked for 14 attributes on every element. It now passes once over the
       element's own attributes: 4 ms became 0.1 ms.
     - The nesting check built a list per element.
     - The encoding scan compared strings at every byte instead of jumping between `<`.

     The check stage takes 1.5 to 3 ms for 150 pages. Building the page arrays (2 ms of
     sequential work) is now the largest share.
   - **`A11y`: the accessibility facts.**
     - Roles: the first known token.
     - Accessible names from aria-labelledby, aria-label, native values, content, an SVG's
       title, alt and title. Control names fall back to their labels.
     - Facts: the ids, labels and managed descendants.
     - Labelable elements, disabled ones (a disabled fieldset's legend excepted), the native
       keyboard controls, and the Tab order.
     - `Dom` gains `aria_hidden` and `closed` flags, inherited on the way down. Go's walks up from
       every element became flag reads.
     - Names are memoised per page, because several checks ask for them.
   - **The a11y family**, as in Go:
     - `a11y.images`: no alt, a file name or generic word, one alt for different images.
     - `a11y.controls`: controls and roles without a name.
     - `a11y.relationships` (errors): labels and references aimed at the wrong kind of element.
     - `a11y.aria`: tokens, numbers, the state of custom widgets, ranges.
     - `a11y.focus`: tabindex, autofocus scopes, focus inside aria-hidden, keyboard reach,
       click handlers.
     - `a11y.link-purpose`: one name, one destination.
   - **seo.headings and seo.content**: the outline and the main landmark with initially readable
     text. Shown means not hidden, aria-hidden or in a closed dialog or details.
   - **Cheap tests first.** Measured per check:
     - Each a11y check first asks the cheap question that rules most elements out: a tag in a
       precomputed set, any `aria-*` attribute, a role or onclick, the aria-hidden flag.
     - `a11y.aria` reads only `aria-*` attributes.
     - A name made of one text node is that text, and a clean name is not copied.
     - What is left is computing link names. The bench pages have 153 links each, about
       0.3 µs per link.
     - The check stage takes 4 to 6 ms for 150 pages, with 22 rules.
   - `Probe` holds the families' shared test fixture.
   - **The ux family, markup part**:
     - `ux.forms`: button types, implicit submits, and number fields' bounds as HTML numbers.
     - `ux.disclosures` (errors): summary order, and command targets.
     - `ux.summary` (warning, split out): a details element without a summary.
     - `ux.media`: autoplay that starts with sound.
     - `ux.hidden-start` and `ux.reduced-motion` come with the style model.
   - **`Sections`**: content sections as a fact. They are the outermost sections in main, else
     the content grouped at each h1 and h2, with navigation, footers and templates aside. An
     array gives each element's section; `perf.video` and later `design.media` read it.
   - **The perf family, page part**:
     - `perf.html-size` (error above 2,000,000 bytes) and `perf.html-heavy` (warning from
       1,800,000), split from one mixed rule.
     - `perf.inline-assets`: data URLs over 32 KiB counted across their occurrences, and srcset
       candidates embedded in the page.
     - `perf.images`, `perf.viewport` and `perf.video`.
     - `perf.budgets` covers the DOM's element count and depth, from the page's `budgets`
       config, which pages now carry.
     - CSS, JS, image, video and first-screen bytes, `perf.image-assets`, `perf.fonts` and
       `perf.font-assets` come with the asset facts from assemble.
   - **Measured again.** `perf.inline-assets` visits only img and source, and its data-URL scan
     jumps between the letter d. `a11y.link-purpose` keeps one mutable group per name and
     builds a table only once a second destination appears.

     Link names remain the largest cost, about 160 ns per link on the bench's 23,000 links. The
     check stage takes about 6 ms for 150 pages, with 33 rules.
   - **links.behavior**: crawlable links, HTTPS resources on HTTPS pages, same-origin downloads.
     The page's URL is parsed once per page. Same-page fragments stay with the site-wide
     `links.fragments`.
   - **seo.social** (warnings) and **seo.social-url** (errors: share URLs and images are public
     absolute URLs), split from Go's mixed rule.
   - **`lfm init` scaffolds the share card.**
     - The page writes the Open Graph tags.
     - `socialImage` names a shapes-only `share.svg` that needs no font (`_shared/share.svg` in a
       site's root config).
     - A new page still compiles clean.
     - Config files indent nested objects.
   - **commerce.legal and commerce.secrets.**
     - Pages carry their offers from config (inherited, as section 2 decides).
     - `commerce.secrets` scans every config value (at its exact key) and every text file that
       ships, in parallel. A page's own HTML points at its template. The value is never printed.
   - **`Text.scan` without allocation.** The Knuth–Morris–Pratt search allocated a closure per
     byte. It now skips to the pattern's first byte between partial matches. Every `Text.find`,
     `contains` and `replace_all` gained, and the secret scan of 150 pages takes 1 ms.
   - **One root cause, one finding.** A check may declare which findings it explains.
     - The engine folds the explained warnings into its finding's fix ("Missing in the initial
       HTML: …").
     - Errors are never folded away, so a rule's severity is never raised or lowered behind the
       catalogue's back. Go raised the shell finding to an error instead.
     - `html.client-shell` explains the seo family's "missing" findings. Those messages are
       constants in `Seo_rules`, used both to report them and to match them.
   - **The style model: Blitz's Stylo cascade, linked now** (owner's decision, 2026-12-06; it
     pulls step 6's engine forward, and layout and frames build on it).
     - **`blitz-dom` is vendored** in `native/rust/vendor` with lfm's patches, each to be offered
       upstream:
       - raw pixels for images (from the spike);
       - the HTML standard's `[hidden]` rules, missing from its UA stylesheet.

       The archive key covers the vendored source and the bundled fallback font.
     - **One native call per compile.**
       - It takes every shipped page with its URL, and the site's stylesheets and fonts once.
       - It styles pages in parallel at 390, 768 and 1440 px, light and dark.
       - It answers each element's values for the properties asked and its border box.
       - Interned strings and rows keep the answer small. Elements come in document order with
         template contents in place, and are checked against the page's tree (count and names)
         before any rule reads them.
     - **Deterministic fonts.** The page's own fonts plus lfm's bundled ones; system fonts are off
       in the build itself, so no platform font library is linked. The generic families measure
       as browsers draw them (2026-12-20): Liberation Serif, Sans and Mono (OFL), whose letters are
       as wide as Times New Roman's, Arial's and Courier New's, serve `serif` (the default),
       `sans-serif` (and `system-ui`, `cursive`, `fantasy`) and `monospace`, in four styles each;
       Go Regular (BSD) follows for what they lack. A page naming Arial, Helvetica, Times or
       Courier without shipping it gets the metric twin, as Linux browsers substitute them, and
       `-apple-system` is `system-ui` on every platform. An `@font-face` `src: local(Arial)` (or
       Times New Roman, Courier New, Helvetica, by full or PostScript name) is that twin, and the
       metric descriptors apply as browsers apply them: `size-adjust` scales the face (a smaller
       `unitsPerEm`, within 0.04 %), the ascent, descent and line-gap overrides are written into its
       `hhea` and `OS/2` tables, scaled by `size-adjust` too. That is how pages (and Next.js for
       every page using its font loader) size the fallback a web font swaps in for. Before, every
       family measured in Go Regular, about 7 % narrower than Times: a column of serif text Chrome
       lays out 120 px wide came out 112; and such fallbacks did not exist. A test pins widths and
       line heights to Chrome's.
     - **What browsers have on, Stylo has on.** `backdrop-filter`, `-webkit-text-fill-color` and
       `mask-image` sit behind Servo preferences; they are turned on before the first document.
     - **"Rendered" means it has a box.** `display: none` itself, as well as everything inside it.
     - **`Styles` in `lfm_check`:**
       - a closed `prop` type (41 longhands), so a rule names `Color`, never a string;
       - `get`, `rendered` and `box` per variant;
       - without styles, rules that need them say nothing.
     - **Measured and made fast.** On the 150-page bench site the first version took 400 ms and
       broke the warm budget.
       - `getComputedStyle` per element and property, which parsed the property name every time,
         became direct serialisation of the computed values.
       - Each row is keyed by the addresses of the ten style structs holding the properties.
         Stylo shares those among elements styled alike and keeps them across restyles that
         change nothing, so a style is serialised once per page.
       - The cache keeps each keyed style alive, so no address can be reused.
       - Dark mode is styled only when the page or a stylesheet names the colour scheme
         (`color-scheme`, `prefers-color-scheme`, `light-dark()`); otherwise it is light, as in
         browsers.
       - Boxes are memoised along containing blocks.

       The stage now takes 40 to 60 ms in the compile (one page about 1 ms on one thread), and
       the warm 150-page compile is within budget.
     - **Next:**
       - ~~restyle only what a viewport change affects~~, done 2026-12-12: where a device change
         flips only author `@media` results, each style rule inside them is notified as inserted
         and only the elements its selectors may match restyle (Stylo's stylesheet invalidation),
         instead of the whole tree. Every variant's values and boxes are byte for byte the same on
         horizon's 22 pages and on edge pages (nested `@media`, `:root` custom properties, `@import`
         with media, keyframes and `*` inside `@media`); styling the 22 pages one by one
         (`Style.compute`, scripts stripped, five runs per page, ten interleaved rounds on a loaded
         machine) went from a median 774.8 to 667.9 ms a round (−13.8 %, 9 of 10 rounds faster),
         every page faster (−0.8 to −20 %);
       - better scaling across cores (3.8× on 10). mimalloc gave about 20 % on styling
         alone; adopted 2026-12-12 with the owner's approval as Rust's global allocator. A whole
         cold 150-page compile: 937 → 858 ms (−8.4 %, faster in 9 of 10 interleaved rounds at load
         7–10), warm unchanged within noise, peak memory 291 → 324 MB.
   - **Stylo vendored too, for `prefers-reduced-motion`.**
     - Servo's Stylo lacks the media feature, so every `@media (prefers-reduced-motion: …)` rule
       was dropped. A page that animates only under `no-preference`, the common pattern, got
       wrong values in every check.
     - `vendor/stylo` and `vendor/stylo_atoms` now carry the feature (a value, the device's media
       data, the evaluator). Blitz gains `set_prefers_reduced_motion`, a device change like the
       colour scheme. Both patches are to be offered upstream.
     - The style call answers a seventh variant: the phone, light, with reduced motion
       requested. It is styled only where the page or a stylesheet mentions the preference;
       otherwise it is the first variant, as in browsers.
     - Blitz's own Stylo preferences (backdrop-filter, masks, scroll-behavior and more) are set
       before any property name is read, so no preference of lfm's own remains.
   - **Keyframes from the stylist.**
     - Blitz gains `with_keyframes`. Each animation a page runs is answered by name: whether it
       changes a position or transform, and whether its first frame has opacity 0 or
       visibility hidden.
     - This replaces Go's brace-counting scan of raw CSS.
   - **`ux.hidden-start` and `ux.reduced-motion` on computed styles.**
     - The heading check walks up from the first rendered h1 and names an invisible first frame
       before the opacity it computes to.
     - Reduced motion is no longer "the page never mentions the preference". It is: an element
       still moves in the reduced-motion variant, through a moving animation, a transform or
       position transition of 400 ms or more, or smooth scrolling.
     - A page whose scripts mention the preference is trusted until scripts run in the checks
       (tier 3). Superseded by slice 8b (step 6): the scripts now run with the preference set, and
       mentioning it trusts nothing. Pages read their loaded scripts through `Page.asset`, a lookup of what ships at
       a URL.
   - **The catalogue had silently lost two families.** `Commerce_rules` and `Shell_rules` never
     reached it, because an edit missed its formatted list; a test now holds every family's
     checks in it. The 150-page budgets are 152 ms cold and 153 ms warm.
   - **The design family on computed styles (section 13).** All 22 design rules are ported.
     - **`design.ground` reads real boxes instead of Go's size guesses.**
       - Warm off-white is checked on the page ground and on any visible surface of 256 px² or
         more, at each light variant.
       - Inline elements count, because their size is unknown.
       - Paint at opacity 0, hidden, clipped to `inset(50%)` or off the page does not count.
       - Textures count on a ground or a layer that fills the screen: feTurbulence (in data URLs,
         in shipped SVGs through `Page.asset`, or in file names) and ruled lines.
       - Torn edges are checked on any element's background or mask.
       - `data-reason` does not exempt it.
     - **`design.media`** finds text walls over 300 words per content section, from `Sections`.
       - Its immersive half is not this rule's: it becomes `intensity.section`, part of the
         intensity contract (step 8).
     - `Base64.decode` joins the base library, for data URLs.
   - **`perf.fonts` reads `@font-face` as the browser parsed it.**
     - The style call walks each page's author sheets in Stylo and answers every `@font-face` rule:
       - its owning `<style>` or `<link>`, its sheet and line;
       - whether it sits under `@media`, `@supports` or `@container`;
       - its family, display and unicode-range;
       - its sources, resolved to absolute URLs.
       Imports are followed. Blitz gains `with_author_sheets`.
     - Go tokenised CSS by hand for this. A descriptor Stylo drops (an invalid `font-display`, a
       bad `src`) now counts as missing, because that is what the browser does.
     - **Sources are identified by their bytes**, as shipped or as a data URL holds them, never by
       name. A `.ttf` marked `format("woff2")` is caught under its hashed name.
     - **Preloads** are checked for:
       - `as=font`, `crossorigin` and `type` against the bytes;
       - whether any face loads the URL;
       - faces chosen by `unicode-range`, `local()` or a condition;
       - more than two preloads.
     - `Page.asset` answers stylesheets and fonts from the bytes the style stage already holds, so
       no page reads a font from disk again. `Style.base` keeps the URL each page was styled at,
       so preload links resolve exactly as Stylo resolved the faces.
     - Go's `@font-feature-values { font-display }` default is not carried over: no browser
       implements it, and Stylo does not parse it.
     - `perf.font-assets` (file sizes, container inspection) comes with the asset facts.
     - `stylo_traits` is named as a direct crate. It was already in the build, at the same version.
   - **Asset facts: what a phone downloads.**
     - **`Page.shipped`**: each file the page loads, by absolute URL, with its bytes and a raster's
       pixels.
       - Media placement records every encoded variant (width from the variant, height from its
         source's aspect) and every copied source (its probe).
       - The build adds every other output: CSS and JS by their length, other files by a single
         stat.
     - **The `Transfer` fact** is what a 390 px phone at density 2 downloads, each file once:
       - for each `<img>`, the candidate the browser picks;
       - `<picture>` sources with a simple width condition;
       - posters, CSS backgrounds the phone paints, videos, scripts and stylesheets.
       - Whether an item is on the first screen comes from its phone box (above 844 px); without
         styles, from the first content section.
       - A `w` candidate is chosen from `sizes` (default `100vw`) as browsers do, because they
         fetch before layout. Only `sizes="auto"` uses the laid-out width. My first version used
         layout, which is not how browsers choose.
       - Go summed every candidate. This counts the one a phone fetches, so a page with
         responsive images is no longer charged for its desktop files.
     - **`perf.budgets`** now covers CSS, JS, images, video and first-screen bytes against the
       page's `budgets`, next to the DOM. Checked end to end: an image with eight variants counts
       as the 960w one a phone fetches (6.3 KiB).
     - **`perf.image-assets`** judges every image file the page can load: each candidate, poster
       and CSS background.
       - It reports files over 512 KiB, rasters over 4,096 px or 12 MP, and an img source more
         than twice its width and height attributes.
       - Unreadable sources stay with the media stage.
     - **`perf.font-assets`**:
       - files over 128 KiB, a page total over 256 KiB, and over 8 MiB of declared font data;
       - container checks ported from Go's `fontcheck` as `Font_file`: bounded header and
         directory reads, nothing decompressed, and a property test that random bytes never
         raise.
     - Fixed along the way: the placement must not register a source under the state's lock
       (it deadlocked). A read-only pixel table is built before the rewrite.
     - Budget defaults stay Go's until intensity lands (section 14).
   - **JSON-LD, emitted from config and expanded offline (5.7).**
     - **Emission:**
       - The page's `jsonld` is rendered while the page renders. Each string is a template,
         parsed text-only (`Structure.build_text`: values, no blocks) and rendered by
         `Render.json`.
       - A string that is exactly one value keeps its JSON type (`"{{ page.price }}"` gives
         `990`). Any other string gets the values spliced in as text.
       - Missing paths are `template.bindings` errors naming the `jsonld` path. A value that
         selects null or `""` is `jsonld.empty`, a warning.
       - The block goes at the end of `<head>`, with `<` written as `<`.
       - A handwritten block in a page or component template is `jsonld.block`, reported at its
         line.
     - **`Ld`: expansion of the subset pages use.**
       - The pinned Schema.org context (30.1) coerces no value types. Every term but `HTML` maps
         to its own name under the vocabulary. So the context reduces to the vocabulary, 73
         prefixes, the `id`/`type` aliases and one term, generated into `Schema_org`, and
         expansion against it is exact without the 210 KB file.
       - Inline contexts are covered: `@vocab`, `@base`, `@language`, prefixes, and terms with
         `@id`, `@type` coercion and `@set`/`@list` containers, defined in any order.
       - Also covered: `@graph`, node and value objects, lists and sets.
       - Beyond that (remote contexts, scoped contexts, `@reverse`, `@nest`, `@included`, maps) is
         `jsonld.context`: not verified, never guessed at.
       - A property test feeds it random documents.
     - **Rules ported on the expanded graph**: `jsonld.block`, `structure`, `context`,
       `dropped`, `graph`, `identity` and `faq`.
       - FAQ answers that hold HTML are compared by their text, parsed by html5ever.
     - **Built since:** Organization and WebSite `@id`s are compared across a site's pages
       (`jsonld.identity`, with the site rules), and `commerce.structured-data` checks Offer
       prices against offers (the commerce batch below).
   - **Commerce, complete.** Offers agree across config, visible page and JSON-LD.
     - **The rules are split as the severity principle asks** (one concern's error and warning are
       two rules):
       - `commerce.checkout` (the link cannot work) and `commerce.payment-link` (test mode,
         Session URLs, parameters Stripe drops, form targets);
       - `commerce.structured-data` (negative or different price, non-https BuyAction target) and
         `commerce.offer-data` (incomplete or other-currency facts);
       - `commerce.sku` (two offers share one) and `commerce.config` (missing facts, ID shapes,
         shared links);
       - `commerce.price` (not a currency code, ISK/UGX not in hundredths) and
         `commerce.price-unchecked` (half a price, or a currency lfm does not know);
       - `commerce.fields` (Stripe's custom_fields bounds).
     - **Config-time checks** (`Offers`) run once per offer however many pages inherit it, at the
       key's own line.
     - **`Checkout`**: the Payment Link rules ported from Go, with values never printed.
     - **`Money`** (base library):
       - ISO 4217 exponents with Stripe's charge units on top (MGA zero-decimal, ISK and UGX in
         hundredths);
       - exact decimal agreement as canonical text, so no floats;
       - amounts as people write them (`1.200,50 €`).
     - **Page checks**:
       - checkout anchors (usable as the page loads, no download, no form target);
       - the price written with its currency in the visible text;
       - an Offer in the expanded JSON-LD, matched by sku (inherited through offers,
         potentialAction and itemOffered, and through @id references) or by checkout link;
       - prices compared exactly in minor units; BuyAction targets.
     - **Price derivation (5.4's open point, decided in its own direction):** each offer's
       template value gains `price.decimal` (`"12.90"`, in the currency's minor units), so
       `"price": "{{ page.offers.kit.price.decimal }}"` in `jsonld` and the visible text both come
       from `amountMinor`. Locale formatting stays open.
     - Checked end to end: a page selling one kit compiles with its link, price and Offer in
       agreement; only `commerce.legal` asks for the privacy link.
     - Pages that sell nothing pay nothing for this: only Stripe hosts and the offers' own links
       are parsed, and `commerce.legal` names links only once the page is known to sell (the
       family went from 0.15 to under 0.03 ms on a bench page with 150 links).
   - **Sharing, complete**, split by severity:
     - `sharing.discovery` (errors) and `sharing.placement` (warnings), for platform tags and
       placement;
     - `sharing.card` and `sharing.media`, the share image's size and alt text, judged on the
       shipped file's real pixels;
     - `sharing.x-player` and `sharing.x-player-fallback`;
     - `sharing.discord` and `sharing.discord-return`, the component-embed schema with Discord's
       limits;
     - `sharing.farcaster` and `sharing.snapchat`, payloads and media limits;
     - `sharing.unchecked`, for platform media this site does not ship: lfm never fetches.
     - Platform JSON is read strictly: duplicate keys and depth over 64 are errors.
     - `Image_head` reads format and size from PNG, JPEG, GIF and WebP headers (and spots SVG),
       with a property test over random bytes.
     - Late share tags are found by their first byte offset in what ships (32 KiB).
   - **Site rules over summaries (`Site`).**
     - `Engine.run_ctx` hands back each page's context. `Catalogue.run_site` turns it into a small
       summary on the page's own domain and drops the tree, then runs the site rules. Compile
       uses it.
     - **`seo.duplicates`** (new, design §2's warnings): a title, description or canonical shared
       by indexable pages; noindex and error pages are left out. The message names the other page
       by its URL path.
       - The bench's 150 pages all inherit one root description and are reported. The finding is
         right; the bench is unchanged.
     - Across pages, `jsonld.graph` compares the first Organization and WebSite @id, and
       `jsonld.identity` compares an Organization's name, url and logo.
     - A site finding takes the level of the page that holds it.
   - **`lfm check`** (section 7) for pages lfm did not build, and for lfm's own output.
     - **Targets:**
       - a folder: every `.html` page under it, served at the origin plus its path, with the
         origin taken from `--origin` or the home page's canonical;
       - an `.html` file, checked beside its folder's files;
       - a URL, fetched by the Rust engine (`src/fetch.rs`, below). That covers the page, then what it loads
         (stylesheets, scripts, images, share images, preloads), then the imports and fonts its CSS
         names.
       - Limits: 8 MiB a file, 32 MiB in all, 512 files, 5 redirects, 15 s a file, 8 at a time.
       - The user agent is lfm's own.
     - **Checks:**
       - every page gets the whole catalogue, styled by Blitz, then the site rules;
       - a folder's `sitemap.xml` is checked by `seo.sitemap` and `seo.lastmod`;
       - parse errors are `html.syntax`;
       - what cannot be read is `check.read`.
     - **`Page.served`** separates where a page is served (its references resolve against it,
       through `Page.base`) from `url`, the canonical lfm expects; that is `None` for pages lfm did
       not build.
     - **Pairing:**
       - `output/` beside an lfm.json and `_output/` beside an lfm-root.json are paired with their
         source automatically; `--source` pairs anything else, a URL included.
       - The source is compiled in memory. Each page is checked with its own config's levels,
         budgets and offers (`Build.result.configs`, by output path).
       - The folder is compared with that build: `build.stale` lists the changed, added or removed
         files.
     - **Without a source**, the report lists the rules that did not run and why.
     - Checked end to end: an output folder, a single file, a foreign folder with a sitemap, a
       page served over HTTP (with `--origin` and `--source`), and a 404.
     - **The fetcher is in the Rust engine (amended with the owner, 2026-12-19)**, replacing the
       OCaml client of 2026-12-07: ocaml-tls verified RSA through zarith and the C library gmp,
       which kept the macOS binary from linking only the system, and its 106 modules were a third
       of every start's initialisation.
       - `native/rust/src/fetch.rs` is our own HTTP/1.1 GET client over blocking sockets, 8
         threads at a time. It handles sized, chunked and to-the-end bodies; at most 5
         redirects; 8 MiB a file; a deadline a file that bounds the name lookup too; and proxies
         from `HTTPS_PROXY`/`HTTP_PROXY` through CONNECT, honouring `NO_PROXY`.
       - TLS is rustls (1.2 and 1.3) with ring's cryptography: no post-quantum key exchange,
         which a check of public pages does not need, and no build tool beyond a C compiler.
       - The engine reads no file: `Lfm_compile.Fetch` passes the roots as PEM, read once a
         process from `SSL_CERT_FILE`, the macOS keychains (`security find-certificate`, roots an
         administrator added included) or the distribution's bundle.
       - No HTTP/2: every server answers HTTP/1.1.
       - Tested against real local servers: sized and chunked bodies, a redirect, a redirect
         loop and one to another scheme, the size cap, a body to EOF and one cut short, a 404,
         hostile lengths, a non-HTTP answer, a timeout, a CONNECT tunnel and a refused one, and
         HTTPS with a test root trusted and with another root refused. Real HTTPS sites check,
         and expired, self-signed and wrong-host certificates are refused.
     - **`blitz-html` vendored with scripting on**, as browsers parse. Its `<noscript>` held
       elements while html5ever's held text, so on lfm.cash the trees did not align and the style
       rules could not run.
     - **`jsonld.faq` reads collapsed `<details>`** as Go did; an answer in a closed `<details>`
       is visible to readers and accepted by search engines.
     - **The copy family** (2026-12-07): the shared engine's rules over the page's copy, block by
       block, through Rust's regex; `copy.tells`, `copy.placeholder`, `copy.actions`; `copyBans`,
       `copyRequires` and `copyAllow` read with one `copy.config` finding per mistake; pages only
       add to the site's bans and requirements; `copy.triplets` and `copy.cross-page` across a site.
     - **`copy.machine`**, redesigned and refit (section 13): features in OCaml, predictability in
       Rust, a corpus rebuilt from public sources and 600 generated texts, a reproducible trainer.
     - **Text targets**: `lfm check` on `.txt` and `.md` (`Prose` reads Markdown as a page's blocks)
       runs the copy rules at the lines of their blocks; `--lang` names the language.
     - **`template.empty` and `template.unused`**; `template.inactive` is retired (section 6.1).
     - **HTML compaction** in the serialiser, proven by the oracle (`html.compaction`).
     - **`links.declared`** also reads URLs typed into visible copy.
     - **`concept.fidelity` moves to step 5**: it compares a page with its `concept.md`, which the
       concept checks of step 5 read first.
     - **Copy patterns run folded to ASCII** (`Lfm_lang.Fold`): text is lowercased, each non-ASCII
       letter becomes a token of three capitals and each named mark a control byte, and the
       patterns are rewritten to match, so the sets compile without Unicode classes (the copy set
       about 2 ms cold, from 5 to 7). A pattern that cannot be rewritten exactly is refused, never
       approximated. On the 270,504 paragraphs of copy.machine's corpus, folded and Unicode matching
       find the same matches at the same offsets; letters are lfm's (`Utf8.word`), so an accent mark
       stays in its word. `copy.placeholder` and the triplet endings run folded too: placeholders
       match in any case, TODO, TBD and FIXME only in capitals as before (checked in the text);
       a triplet's "and"/"und" now counts in any case, like every other copy rule.
     - **`lfm fmt [target…]`** (2026-12-07): the templates and config of a site or page in
       canonical form.
       - Templates (`page.html`, `page.css`, the page's script entry, components' `.html`, `.css`,
         `.js`): every tag written one way, everything else byte for byte. `{{ expr }}` with one
         space inside and the expression printed from its parse (double quotes, spaced operators
         and pipes, parentheses only where precedence needs them); `{% if %}`, `{% for a, b in %}`,
         `{% set x = %}`, `{% call c(k=v) %}` and their end tags; `{# text #}`; trim markers kept;
         `{% raw %}` blocks as written; Python's `True`, `False`, `None` lowercased, as the parser
         asks. Text, HTML and white space are the author's: in inline content white space shows,
         so reflowing it could change the page. The lexer drops comments and applies trimming, so
         the formatter is a lossless pass over the source, not an AST printer.
       - Proven, not trusted: a file is written only when its canonical form parses to the tree the
         original parses to (locations aside). Properties hold it: any generated template that
         parses formats to a fixed point; 1,000 random expressions over every precedence level
         print and parse back to themselves (six deliberate precedence mutations of the printer are
         each caught).
       - Config (`lfm.json`, `lfm-root.json`): two spaces a level, one key a line, an array of plain
         values on one line where it fits in 100 columns, keys in order, numbers as written; also
         proven by reading the result back.
       - A file that does not parse is left as it is and reported. `compile` warns
         `fmt.unformatted` for every file fmt would change (6 to 7 ms on 150 pages, light work on
         the pool). `lfm init` writes canonical files.
     - **`lfm rules [id|family]`** lists the catalogue by family (warnings marked), one family, or
       one rule explained: its summary, its help, its default level and the `rules` entry that
       changes it; an unknown name is `lfm.usage` with the nearest rule or family. `--json` carries
       every rule's ID, family, level, summary and help. Every rule now has help that opens with
       what it does at its default level ("Errors when", "Warns when"), which a test holds; the 44
       rules that had none got it, and their summaries say the state a check wants, like the rest.
     - **`assets.hint`, ported**: a `<link rel=preload>`, `prefetch` or `modulepreload` to a local
       file makes nothing ship. One whose file ships at an address of its own (something else uses
       it) is pointed there; any other (the page's bundled or inlined CSS and JavaScript, an image
       in sized variants or inline, a file nothing uses) is removed in the assemble stage and
       reported as a warning. Before, such hints shipped naming source paths that do not exist in
       the output.
     - **Work by its cost** (one page, cold, about 3 ms less): the domain pool is plain domains
       with a job queue, not `Eio.Executor_pool`, so a compile no longer starts an Eio loop (0.6 to
       1.3 ms) it never used; a map of light work (files scanned, hashed, written) never starts the
       domains and uses them once running only from 64 elements; copy.machine compiles a
       language's habit patterns only for a page that has prose in it; files under 64 KB from the
       image cache are copied into the output, not linked (cheaper, and an edit to the output can
       never reach the cache).
     - **Publish keeps a spare**: the output a compile replaces stays in `.lfm/output`, and the next
       output is built in it: only files that changed are written and files no longer produced
       removed, then it is exchanged with the live output, which becomes the spare. Manifests
       (`.lfm/output.live`, `.lfm/output.spare`) record each file's content key with its size,
       modification time, inode and device as written; a file is kept only when both still match,
       so anything changed by something else is written again, and a symlink is removed, never
       followed. A mount point, an output on another device, or no `.lfm/` builds fresh as before. A
       warm publish of 150 pages: about 30 ms to 5 ms. The cost is one more copy of the output's
       small files on disk; large assets are links.
     - **Less work per page**: the copy engine splits each text into sentences once and searches a
       tell's keys only where its pattern matched; folding all-ASCII text is a lowercase copy; a
       regex scan starts threads by its bytes (256 KB), not by its number of texts.
     - **Start-up and icons**: the macOS executable no longer links CoreFoundation, Security and
       libresolv, which nothing used and which cost 0.65 ms of every start; PNG icons go to oxipng as
       pixels, not as a PNG it inflates again (byte-identical files, a cold page about 1 ms faster).
     - **Fixes speak to the page at hand**: a page lfm built is told the template line
       (`href="{{ page.url }}"`), any other page plain HTML; shared help texts name both.
     - **Timing budgets under load**: the tests that style pages or walk deep trees overran their
       budgets when dune ran every library's tests at once. Since 780bf96 (2026-12-10) a test over
       budget runs once more and is judged by its faster run (`vendor/fennec-hunt`), so one noisy
       sample no longer fails it. Still to do: re-measure the budgets themselves on a quiet machine.
     - **One analysis per page** (`Design_rules`, a fact) finds signals:
       - A strong signal is an **error** of its own rule.
       - A weak signal only counts towards `design.defaults` (a warning). The thresholds are Go's:
         four kinds with one strong, or five weak.
       - `data-reason` exempts an element and its subtree. The defaults finding counts the kinds
         it justified. A rule turned off in config does not count.
     - **Every visual signal reads Stylo's values at every variant**: accents in text, background,
       border, shadow and SVG paint; gradients, glows, orbs, glass, shadows, stripes; dark-only
       colours too.
       - Go's raw-CSS and Tailwind-class matching is gone. A class that changes nothing on screen
         changes nothing.
       - Exceptions: reveal hooks (`data-aos`, reveal classes) stay, because a script acts on
         them.
       - Reveal now also counts any animation whose first frame is invisible.
     - **The stock lists carry over**, in `Stock`: 25 accents, window dots, 15 sans, 9 display, 21
       mono, 28 kit tokens. The stand-in hosts gain Unsplash, Pexels, Shutterstock and iStock, in
       markup and in CSS backgrounds.
     - **New helpers:**
       - `Color`: OKLab, WCAG contrast, parsing of computed colours.
       - `Value`: lengths, lists, shadow layers.
       - `Styles.row` and `Styles.custom`.
     - **The style call answers the root's and body's custom properties** in every variant. That
       is how `design.kit` sees untouched shadcn tokens, light and dark.
     - **Speed:**
       - Each predicate is judged once per distinct style row.
       - A variant whose rows all equal an earlier variant's is skipped; for most pages that
         leaves the phone alone.
       - Text is read only after the style test passes.
       - Result: 0.17 ms a page (from 0.78 at first), and the 150-page budgets are 155 ms cold and
         159 ms warm.
       - The bench's generated heading colours had hit Bootstrap's blue on two pages; they now sit
         in a band no stock accent uses.
     - **Gaps:**
       - Pseudo-elements: closed (2026-12-07). The style answer carries each `::before` and
         `::after` that exists in any variant, with its row and box per variant; `design.glow`
         counts orbs and glows they draw, `design.arrows` an arrow they add through `content`.
         Style rows are now keyed on every style struct, not ten of them: two styles that differed
         only in `content` (or `padding`) had shared a row.
       - Hover lift: closed (2026-12-07). The style engine walks the author rules (imports and
         conditional blocks included), keeps the `:hover` rules whose `transform` or `translate`
         moves the element up, and counts the elements their selectors match with `:hover` taken
         out (a `:hover` inside a function such as `:is()` cannot be taken out exactly and is
         skipped). Six or more is the weak `design.motion` signal "hover lift everywhere", as in
         Go; restyling each element in a hover state would cost a restyle per element.
       - `design.mono` reads the concept's declared faces since step 5.
       - Proof claims and section headings are English and German until the language packs.
4. **`lfm dev`** and the agent hooks.
   **Progress (2026-12-07):**
   - **The compile service** (`lfm_agent`) computes the source digest (one stat per file,
     5 to 7 ms for 756 files). Only a whole project with unchanged sources can supply a stored
     verdict. Step 10 records the current storage layout.
   - **The hook** finds the site from the edited file or the working folder, reuses or compiles, and
     tells only what changed since the session's cursor: nothing, `lfm ✓ page · N ms`, counts with
     the first new finding, or the first error with its line, an excerpt and the fix. The Stop hook
     blocks a turn that ends with errors in a touched site, once per verdict.
   - **Adapters** after fennec's fastlane for Claude Code, Codex, Gemini CLI, Cline, Cursor and
     Mistral Vibe, on lfm's own JSON; the hook runs after edit tools and shell commands. Codex trusts
     a hook by a SHA-256 of its entry, keyed by the entry's place in its event's list; the formula is
     pinned to a hash Codex wrote, a Stop entry hashes without a matcher (Codex's source), and attach
     then detach leaves `~/.codex` byte for byte as it was. `lfm agent status` self-tests every
     adapter offline in a throwaway home. Verified end to end with `codex exec`: feedback after a
     shell command and after `apply_patch`, and the Stop hook blocking once. `lfm init` inside a
     harness hooks it and says so in one line.
   - **The hook as one atomic step**: every edit, delete or shell command returns with its result, or
     with a plain reason it was not checked; nothing hangs and nothing is half-written.
     - Harnesses give it 60 s, Cursor included.
     - The compile and its verdict happen under `.lfm/lock`. After waiting for another compile, the
       hook takes the digest again and reuses a verdict that compile stored, so parallel tool calls
       on one edit compile once (six racing hook processes: one compile, six answers).
     - A hook waits at most 36 s for the lock. Past that it answers `not checked: …` and keeps its
       cursor, so the next tool reports the change. `lfm dev` prints the same reason and keeps
       serving.
     - A compile that could not take the lock or write its output (`build.failed`) is never stored
       as a verdict, so it cannot stand in for the sources.
     - A hook killed anyway leaves nothing to clean up: the kernel releases the lock, publish
       renames, state files are written atomically.
     - A terminal on stdin answers nothing at once instead of waiting.
     - Cursor's hook covers `Write`, `Delete` and `Shell`, reads the CLI's `workspace_roots`, refuses
       a hooks file that is not JSON instead of replacing it, and gets the Stop gate through
       `followup_message`.
     - A site lfm cannot read as a site (a page's `lfm.json` deleted, a file where only pages
       belong) used to make the hook silent and the Stop gate blind. Its discovery findings are now
       the verdict, under a digest of them: told once, and blocking the end of the turn.
     - Re-verified on Codex 0.174 and Claude Code 2.1.332 (edits, a shell `rm`, the Stop gate) and
       on the Cursor CLI 2026.12.04 with a global attach (an edit, a `Delete` that breaks the
       structure). Cursor shows `additional_context` to the model. Its stop event did not fire in
       `-p` mode, so its Stop gate is checked only with replayed payloads.
   - **The watcher** uses kqueue directly on macOS and `notify` with inotify on Linux.
     FSEvents would load CoreServices into every macOS process. A kqueue watch raises the open-file
     limit for its per-file descriptors. Background changes coalesce for 12 ms (section 9).
   - **`lfm dev`**: Eio on 127.0.0.1 (first free port from 8080, `--port 0`, `--open`), a Host check,
     GET and HEAD only, clean URLs, the client injected into served HTML only. After each compile,
     every page's HTML is compared with what browsers last got: changed pages reload (scroll kept),
     pages whose change is all in their stylesheets swap them in place, and a compile with errors
     keeps the last good output under an overlay of the page's errors (`file:line`, fix,
     `lfm rules <id>`); warnings are a count in a corner. `/_dev/` lists every page with its counts;
     `/` redirects there when no page serves it. One terminal line per change; a second `lfm dev` on
     the site prints the running URL; Ctrl-C leaves nothing behind. Checked in a browser: the overlay,
     the reload when the error is fixed (10 ms), the stylesheet swap (5 ms).
   - **Compiles again in one process (2026-12-08).** lfm dev and the agent service keep, in memory
     only, what is pure and expensive, under a key of everything it was computed from (`Memo`,
     generational: a run keeps exactly what it used):
     - each page's verification (the oracle, Blitz styles, the rule catalogue), keyed by its tree,
       config, concept, URL and the stylesheets not named by content; scripts and files the checks
       read outside `_assets/` are recorded and compared again before reuse;
     - the esbuild bundle, keyed by the request and valid while every file esbuild read keeps its
       stamp (kept only when each was older than the build, as git treats racy files);
     - whether each source is canonical, by path and stamp.

     `lfm dev` compiles fresh at start so its first save is warm. A save on the 150-page bench went
     from about 150 ms to 48–57 ms end to end in `lfm dev` (45 ms in process); a one-shot compile is
     unchanged (A/B 226 vs 221 ms). Public files now join the files pages load before verify, so a
     page's public stylesheet is styled and checked (it was not).
   - **The terminal (2026-12-08).** `Lfm_tty.Log` is lfm dev's one writer: the event log, and below it
     the open problems pinned and repainted in place (each error with rule, place and message, at
     most five, then the counts and `/_dev/`), every line cut to the terminal's width so none wraps;
     piped, the log alone. A verdict of other sources than the one shown last is always told (an edit
     undone to a known error used to be silent). A page that did not render no longer turns every
     link to it into `links.unknown` (one template error was 150 errors on the bench).
   - **Cold image encodes stay in the verdict (decided 2026-12-08).** Section 8 planned a child that
     finishes them after the hook answers, on the premise that checks need only dimensions. They do
     not: the image weight budgets (`perf.*` through `Transfer`) read encoded sizes, so a verdict
     before the encode would be another verdict. Encodes already run one task per variant on every
     core; a single 12-megapixel photo takes about 0.9 s, bound by libwebp's one-thread encode
     (`thread_level` measured: same bytes, no gain). The hook's bounded wait and "not checked yet"
     cover an unusually long batch.
   - **The installer (2026-12-08).** `install.sh` fetches the rewrite's archives
     (`lfm-<version>-<os>-<arch>.tar.gz` and its `.sha256`), resolving the latest tag through the
     release redirect, with no `go install` fallback, and runs `lfm agent attach` afterwards
     (`LFM_NO_ATTACH=1` skips it). An e2e case installs from a file:// mirror. The Homebrew tap waits
     for the first release. `/_dev/`'s frames, Lighthouse-like
     scores and intensity wait for steps 6 and 8, deliverable previews for step 7.
   - **Release packaging (2026-12-20).** The archives take Go lfm's names again,
     `lfm_<os>_<arch>.tar.gz` with one `checksums.txt`: the installer lfm.cash serves today, the
     tap's cask and every link to `releases/latest/download/` keep working across the cut-over, and
     the new `install.sh` reads `latest/download/` directly (no tag resolution) and works with Go
     lfm's releases too, so lfm.cash can serve it first. `release/build.sh` refuses a binary whose
     version is not `lib/cli/version.ml`'s; `release/publish.sh` refuses a checkout that is not the
     tag's. `release/cask.sh` writes the cask from `checksums.txt` in Homebrew 7's form
     (`postflight_steps`), which `brew style` and `brew audit --strict --online` pass; CI checks it
     parses. Caches: CI keeps the opam switch with lfm's dependencies and ocamlformat, since
     setup-ocaml saves its own before they are installed. A release job keeps its native archives by
     their exact key and the macOS switch, which serves a rerun of the same tag (GitHub scopes caches
     to the ref that saved them; one tag cannot read another's). Cargo's build folder is not kept for
     releases: whole-program LTO with one codegen unit is most of that build and no cache shortens it.
   - **Print and shadow speed (2026-12-20).** GitHub's runners are about twice as slow as a
     developer's Mac, which put the 200-page book (300 ms budget) and the image tests over budget.
     A book now prints in two stages: this thread paints a page while a second writes the one
     before into Krilla's document (neither Blitz's document nor Krilla's may change threads, so
     what writing asks of the layout, alternative texts and each block's tag, travels with the
     page), and a page paints only the lines replay keeps (blitz-paint's text band), about 30%
     less time for the same bytes. vello_cpu paints a blurred box shadow with three `powf` per
     pixel, and the libm crate's `powf` took about 50 ns; floats.rs now carries Arm's (musl's
     current one), about 8 ns and more exact, which makes the image and deck tests 2 to 4 times
     faster. Not done: parley queries the font stack once per character (about 8% of a print);
     caching that would mean carrying a patched parley.
   - **Engineering sweep, first pass (2026-12-08).** Six read-only reviews (rule engine, rule
     families, compile, templates and HTML, base libraries, CLI/agent/native), then fixes:
     - Bugs: `Fold.text` overran its buffer on invalid UTF-8 (a Latin-1 file through `lfm check`);
       copy-engine failures read as a clean page; `width="0x40"` passed `perf.images`; a file
       changed mid-compile could ship unchecked (outputs now carry the stamp the compile took and
       publish refuses a changed one, `Publish.Changed`); a page lost to its `lfm.json` made false
       `links.unknown`; `cp -p` could reuse a stale verdict (stamps carry ctime and device;
       `Fs.settled`); `lfm dev` compiled a project discovered at start and blocked its event loop
       while compiling (`Service.judge`, a system thread); Ctrl-C exited 0; a symlinked harness
       config became a plain file; `Content-Length: -1` crashed `lfm check`; the template
       structure pass was quadratic on deep HTML and chains had no depth limit; CSS values with
       unbalanced brackets broke out; `o'neil.html` was refused as a scheme; negative prices
       printed `-12.-50`; `2026-13-45` passed as a date.
     - Types where strings, flags or positions stood in: style variants, copy requirements, copy
       rule kinds, Organization identities, intensity, research IDs, records and layer stacks,
       copy.machine features, template filters/tests/targets, CLI verbs, skill actions.
     - One of each: base URL and resolution (`Ctx.url`, `Ctx.base`, `Ctx.resolve`,
       `Ctx.asset_at`), the page head (`Head`), percent-decoding (`Href`), stamps (`Fs`), HTML
       words (`Text`), interned tags in rules, settings per page (`Settings`), harness adapters
       (a builder), template reasons (checker and renderer word findings alike).
     - `Build.compile` composes stages with typed hand-offs: `Rendering`, `Assets`, links and
       schema, `Served`, `Verified.pages`, `Secrets`. 653 tests; A/B at load 6: 357.6 vs 354.6 ms
       warm on the 150-page bench.
     - Second pass, done: `Readable` (what a reader sees) for seo, shell, JSON-LD and copy (the
       client-shell check skipped a closed `<details>` that seo, which it explains, read);
       `lfm check --source` compiles under the site's lock; the sitemap finds pages by path in one
       lookup; `Human` (plural, places) and `Discover.template` in one place each.
     - Looked at and left: the design rules' ancestor walk runs only for monospace elements, so a
       DOM pass would not pay; `Site` and `Text_check` already share the copy helpers, and what
       differs is their context (summaries per page, one text file).
     - The open items, closed (2026-12-08):
       - `Html.node` is private: text enters through `Html.escaped` or, named as HTML already,
         `Html.source_text`, whose one production use is the template's own text.
       - The engine's walk allocates nothing per element and computes the explainers once: the
         catalogue's sequential pass over the bench went from about 79 to 71.5 ms
         (`bench/engine_loop`).
       - `Url.base` (origin and path, split once) replaces the base URL as a string where `""` meant
         none; assets and media take it instead of a base path and a URL derived from it.
       - `Fs.write_atomic ~durable` syncs the file and its folder for what only the user has
         (`lfm fmt` rewriting a template, harness configs).
       - The stubs now live with `Fs.exchange` and `Tty.width`. `Color` and `Stock` are
         `lfm_palette`, below the catalogue and the concept checks.
       - `Config.value` stays beside `Json_src.value`: it is a projection that adds each value's
         file and source (root or page), and a shared parameterised type would cost type parameters
         at every config match for about 30 lines of conversion.
5. **Skills, research and concept checks**, site-level concept included.
   **Progress (2026-12-07):**
   - **Research** (`lfm_research`): the grammar, `research.format`, `.substance` and `.balance`, every
     number of section 12, and the summary. All of Go's test cases carry over, plus two fuzzed
     properties (the blockquote round trip; parsing never raises, with problems inside the file).
     - A site's `_research/` uses `SV`/`SP` IDs. Each layer's files are checked where they are.
     - The minimums, balance and the cross-file rule judge the research a page stands on: its site's
       plus its own, reported in the nearest file with a batch. A page repeating its site's research is
       named.
   - **Concept** (`lfm_concept`): format, evidence, open, defaults and ground, ported with Go's tests.
     - A site's concept.md is inherited by section; findings name the file a section came from, and a
       site section citing one page's research is named.
     - The intensity level lives in config: an `Intensity:` line points there, and a raised level needs
       an `Intensity reason:` that cites.
     - Balanced and immersive Spine items plan `media · moment · interaction`, with images to match.
     - Links in Facts and in the Source cells of Palette, Type and Imagery must name files inside the
       site, links resolved.
   - **concept.fidelity** (`lfm_check`) holds a built page (not init's starter) to its concept,
     through computed styles of every variant:
     - the typefaces setting its text, both ways;
     - the colours shown (text where there is text, backgrounds, borders, shadows, SVG paint), tints
       of the palette and translucent black or white as shading passing;
     - the planned images;
     - Avoid phrases outside quotations, and Use phrases with their words in order and English
       inflections.
   - **The brief and the phases.** Every compile reads each page's brief, held to its `rules` levels
     (research and concept rules are fixed, so config never moves a page past a phase),
     with the site's files reported once (3 ms for 150 pages without research). The next step is:
     - errors first;
     - then the earliest phase, naming pages and skill: research while research is empty or has
       findings, design without the page's own concept.md, implementation while page.html is init's
       starter;
     - then warnings, then deploy.

     A page short of built holds the Stop gate once and fails `--strict-warnings`, even at 0
     errors and 0 warnings.

     `--json` carries `step` and each page's brief. The hook says the next step once when it changes,
     and the research progress when its numbers move. `lfm check` with a source reports research and
     concept findings.
   - **Skills.**
     - `lfm skills` lists, prints a topic and installs: the folder choice, the stamps and the
       created, updated, kept, replaced and removed actions as in Go, with atomic writes. Installing
       hooks the agent it runs in.
     - `lfm compile` notes outdated copies once per folder and version, and `--json` always lists the
       copies.
     - The skills are `files/<topic>/SKILL.md`, embedded at build time: research, design,
       implementation and the new site skill, rewritten against what the rewrite builds and checked by
       the ported tests.
   - **The texts agents read.** The root SKILL.md, the `AGENTS.md` lfm init writes, the guide and init's
     next line were rewritten.
   - **Deliverable skills** land with their deliverables in step 7.
   - **Fixed along the way: a page compiled from a linked folder lost its script.** Go's `os.Getwd`
     answers the shell's spelling (`$PWD`, macOS's `/var`) and OCaml's `getcwd` the real one
     (`/private/var`), so esbuild's entry points matched no entry. The bridge now gives every path one
     spelling. `test/e2e/` runs the built binary in fresh processes for cases like this one, which
     only a real process shows.
   - **lfm init writes `page.css` and `page.js`** (decided 2026-12-08, section 11 stands): comments
     only, planting no defaults, and a stylesheet or script that compiles to nothing ships no tag.
6. **The layout and script tiers** (Blitz, quickjs-ng), as soon as the spike passes. In slices, each
   shipped with its rules, tests and a check against real pages and Chrome (decided 2026-12-08):
   1. **Geometry and the first layout rules** (done, below).
   2. **Line geometry**: where each text run breaks, from Parley's lines, for `layout.split` (a
      number torn from its unit, a short compound torn at its hyphen).
   3. **Paint order and frames of the page**: what paints over what, from Blitz's stacking contexts,
      for `layout.covered` (text under a pinned layer in every frame) and `layout.empty` (a stretch
      of the page with nothing legible).
   4. **Contrast** on the ground the text really has: flat colours first, then the recorded paint
      commands (gradients, images with their known pixels).
   5. **Engine gaps reported as unverified**, under a rule that names the gap (sticky, scrolling
      boxes, container queries, subgrid, 3D transforms, SVG internals), until each is closed.
   6. **Image hints and critical CSS** from first-screen geometry, in the assemble stage.
   7. **Frames** rendered on demand and served by `lfm dev` at `/_dev/frames/`.
   8. **Scripts** (tier 3): quickjs-ng with a DOM bound to Blitz and a virtual clock; the runtime
      probe, scripts on against off, script-driven motion. The engine crate (rquickjs 0.15,
      quickjs-ng 0.18) was approved by the owner on 2026-12-08.
   9. **Lantern metrics and the four Lighthouse scores** (`lighthouse.*`).
   10. **CPU and animation rules**: the CSS ones from the style model, the JS ones measured as the
       scripts run (no syntax tree needed).

   **Slice 1, geometry and the first layout rules** (2026-12-08):
   - **Boxes are where things show.** The style model's box is now what `getBoundingClientRect`
     answers on the unscrolled page:
     - every 2D transform on the way applied (Blitz resolves them during layout);
     - an inline element without a box of its own (a link in a paragraph) gets the union of its
       line fragments, from one walk of each inline root's lines.
   - **Engine gaps found by checking real pages against Chrome, and closed** (each a vendored patch,
     to be offered upstream):
     - The bundled fallback font was registered but answered no generic family, so text without a
       shipped font had no glyphs and laid out at zero width. Every generic family is the fallback
       now. Text measures as it should, and boxes are real.
     - Blitz hid `<noscript>` only under `@media (scripting)`, which Stylo's servo mode never
       matches; since lfm parses with scripting on, its markup showed as one long line of text. The
       UA stylesheet hides it unconditionally.
     - **Taffy 0.16.1 is vendored** with one patch: a single-line flex container sized against
       definite space (a button in a column aligned to the start, an inline-flex box, an absolute
       box) took its max-content width; it is fit-content now, as in browsers. Two false
       overflow findings on horizon came from this.
   - **Rules that guessed around the missing geometry dropped their guesses**: `design.ground`
     counted every inline element as "size unknown", `design.media` and the text-wall check counted
     every zero-sized SVG as media. Inline elements and SVGs have real sizes now; only a page without
     styles is unknown.
   - **The layout family** (`layout_rules.ml`), each a warning at phone, tablet and desktop width,
     ported from Go's `release.layout` and split into one rule per defect:
     - `layout.overflow`: the page scrolls sideways; names the outermost elements past the edge.
       Fixed layers, clipped and scrolling content, and a root that clips are left out, as browsers
       leave them out.
     - `layout.first-screen`: no legible h1, or no link, button or field, before scrolling. A page
       without any h1 is left to `seo.headings`; a heading that starts hidden folds in under
       `ux.hidden-start`, and a script's empty shell folds both findings in under
       `html.client-shell` (one root cause, one finding).
     - `layout.small-text`: text rendering under 9 px, SVG text scaled by its viewBox and transform
       attributes, text in `title`, `desc`, `defs` and other unpainted SVG elements left out.
   - **Checked on horizon's 20 built pages**: one finding remains, SVG labels at 8.96 px, the size
     Chrome measures. 137 → 145 check tests; budgets: one page 21 ms, 150 pages cold 254–280 ms, warm
     207 ms.
   - **Every element has a scale and SVG internals have boxes.** Each box carries the scale from the
     element's own units to the page (the square root of its transforms' area scale): CSS transforms
     for HTML, and inside an inline SVG the viewBox fit times usvg's own transforms. Blitz's SVG
     serialiser tags elements without an id (`lfm-<node>`) so usvg's nodes trace back to them; a
     group usvg leaves out spans its children, a span takes its text's box, and what SVG never
     paints (`defs`, `title`) has none. `layout.small-text` multiplies font size by scale for every
     element, so its own transform-attribute parser went away.
   - **usvg's font database named system fonts for every generic family**, so SVG text without a
     shipped font was dropped entirely (no box, nothing in frames). Its generic families are the
     fallback now, as in the HTML font context.
   **Slice 2, line geometry and `layout.split`** (2026-12-08):
   - **Every inline root's text as laid out**: what it reads after white space collapses, each
     line's byte range, and each glyph run with its element, its line and where it shows. One walk
     of the lines serves this and the inline boxes; anonymous blocks (inline content beside blocks)
     count as roots, owned by their nearest element.
   - **`layout.split`** (warning): a number torn from its unit or currency, or a short compound torn
     at its hyphen, at any screen size; the patterns are Go's. Rust's regex has no lookaround, so a
     third pattern marks where letters and numbers start and the boundaries are checked against it;
     units are tried longest first, which gives the backtracking original's answers. Only texts
     with more than one line are matched.
   - **Checked against Chrome on horizon**: "48 Std." breaks in a narrow column (Chrome agrees);
     "450,40 €" breaks in the HTML as shipped, where a script adds the no-break space only later
     (Chrome agrees once the script's change is undone). Finding messages print UTF-8 as written.
   - **`layout.broken-words`** (warning, 2026-12-11): a word a line breaks inside without a hyphen
     (`overflow-wrap: anywhere` or `break-word`, `word-break: break-all`), the page twin of
     `printable.broken-words`, one detector (`Word_break`) for both. Not addresses, paths, numbers or
     scripts that break between any letters. A break at a soft hyphen is a hyphenation, and lfm
     hyphenates `hyphens: auto` as browsers do, so the fix it names is real. On the shop's 24 built
     pages: two, both cut by Chrome too ("Übergabeprotoko | ll" in a phone-width button,
     "Kalkulation | s-Mappe" in a heading at 768 px).

   **Slice 3, paint order and frames** (2026-12-08):
   - **Paint order from Blitz**: each element's index in the order blitz-paint walks the paint tree
     (negative z-index boxes, children in paint order, positive z-index boxes), so "what paints on
     top" is Blitz's own answer, stacking contexts included.
   - **`Frames`, the page as a visitor scrolls it**: frames every half screen from the top to the
     bottom, as Go's probe took them; fixed boxes stay in the viewport, sticky boxes stick at their
     `top` or `bottom` inside their parent's content box. Blitz lays sticky boxes out as static, so
     the sticking is computed here; a test pins Chrome's positions for top, bottom and nested
     sticky boxes at six scroll positions, all equal. One model per page and screen, shared by the
     checks; opacity is computed there once.
   - **`layout.covered`** (warning): a fixed or sticky layer at least a fifth of the screen tall,
     with its own background or media, painting over text in every frame that shows it; suspects
     are read again in finer steps, as Go did, so text that only passes under a header is fine.
   - **`layout.empty`** (warning): stretches with no legible text, image or large background, or
     only faded content, merged as Go merged them. Pages with scripts are judged once scripts run
     (the script tier, below in this step).

   **Slice 4, contrast on the real ground** (2026-12-08):
   - **`layout.contrast`** (warning): legible text under 4.5:1 (3:1 from 24 px, or 18.7 px bold) at
     every screen size, in light and in dark. Flat grounds are composed exactly: the colours that
     paint under the text in Blitz's paint order, inline highlights and table rows and columns
     included, on the canvas (the root's background, else the body's, which browsers spread over
     the whole canvas, else white or, where the page allows dark, Chrome's dark canvas). Where an
     image, gradient, media, filter, backdrop filter or blend mode is under or around the text, the
     ground is painted: blitz-paint and vello_cpu (the Blitz raster the design names) paint each
     band of such text once, at half scale, with text left out, and the text is judged against
     the worst tenth of its pixels.
   - **The painter, vendored with two patches**: a switch that leaves text out, and `paint_region`,
     which paints any band of the page as the unscrolled page has it (fixed boxes included where
     they stand).
   - **Engine gaps found against Chrome on horizon, and closed**:
     - `unicode-range` was ignored: a family split across faces (a digits subset, a letters file,
       both weight 200) answered every character from the first, so letters fell back and lines
       broke where Chrome's do not. Each ranged face is now registered under an alias of its own,
       its character map cut to its range, and every font stack that names the family tries the
       aliases first, the last defined first, as CSS Fonts says.
     - An element that is a block at one width and inline at another kept the lines and the
       inline-root flag of the other width; Blitz clears them now when it rebuilds the lines that
       hold it.
     - The root's text did not take `CanvasText`, so a page allowing dark read black on the dark
       canvas; the UA stylesheet sets it, as browsers do.
     - Glyph runs reported their whole shaping run's bytes; each run now has exactly its own (a
       link inside a paragraph is its own run).
     - Table rows, columns and their groups had no boxes; they span the cells they hold, where
       their backgrounds paint.
   - **Clipping**: every run of text is cut by the boxes around it that clip their overflow, and
     hidden by `clip-path: inset(50%)`, so screen-reader text and honeypot fields are not read as
     page text. `Frames.visible` serves the covered, empty and contrast checks alike.
   - **Speed**: each root's lines are walked once per document and reused in every variant where
     their shape (each line's bytes, advance and baseline) is the same; colours are parsed once per
     style row; per-element facts are computed once per page. One compile of the bench site does
     12 % more work than before this slice (instructions retired, one domain); `engine_loop
     --styled` times the style model and the catalogue apart for profiling.
   - **Checked on horizon**: the five contrast findings were all engine gaps above; none remains.

   **Slice 5, engine gaps: closed, or named** (2026-12-08):
   - **Closed**:
     - **Container queries.** `@container` parsed only in Gecko builds and Blitz answered no
       container size. The rule parses with Servo's preference on, `query_container_size` answers
       each container's content box from its last layout, as Servo does, and a page with containers
       is resolved again, restyling their subtrees, until their sizes settle (three rounds at most;
       pages without containers pay nothing).
     - **3D transforms** were dropped unless strictly 2D. Without perspective, a 3D transform is
       flattened onto the page as browsers do outside a 3D rendering context: its matrix's 2D part,
       so `rotateX(60deg)` paints half as tall.
     - `@property`, `@scope` and `@starting-style`, which Chrome has and Stylo implements behind
       Servo preferences, are on.
   - **Named, until closed** (all closed by 2026-12-20; the rules went with the last, never released):
     **`layout.unverified`** (warning) named each element that used
     subgrid (Taffy does not lay it out), a 3D perspective (projective, which an affine map cannot
     hold), multi-column layout (`columns`, named since 2026-12-11; printables err on it as
     `printable.unsupported`) or an SVG filter through `filter: url()` (parsed now, so it is seen, but
     not painted).
     `Frames.gap` marks the subtree; the layout checks leave geometry gaps out, contrast leaves
     every gap out, so nothing there is judged on wrong geometry and nothing passes silently.
   - **Checked on horizon**: weihnachtsfeier's hero photo uses `filter: url(#messinglicht)`, reported
     as unverified.

   **Slice 6a, image hints, and images in the style model** (2026-12-08):
   - **Images lay out and paint.** The style engine received stylesheets and fonts only, so every
     `<img>` laid out as a failed image (no height) and painted nothing; text over a photo was
     judged against no photo. A compile now hands each raster over as its natural size and its
     source's smallest variant, an image the pages load as it ships otherwise; `lfm check` of a
     folder paints each `<img>` from the smallest candidate of its `srcset`. The engine decodes each
     rendition once per process, shrunk to at most 480 px wide (a bounded cache), and Blitz, patched,
     keeps the natural size for layout apart from the pixels it paints from. `data:` URLs (lfm
     inlines small images and fonts) decode too.
   - **Loading hints** (`Hints`, an automatic repair shown in the report as "hinted N images" and
     `hinted` in `--json`): an image no screen size shows before scrolling gets `loading="lazy"`,
     the phone's largest first-screen image (from 100×100 px) `fetchpriority="high"`; what the author
     wrote stays, templates and `data:` images are left alone. They are decided on the styled page,
     written into lfm's tree and the browser's (the same images in the same order), and the bytes
     are serialised again, so the checks read what ships.
   - **Grounds as readers see them**: the painted ground is blurred at a quarter of the font size
     before its percentiles are taken, so paper grain under a word averages out while a dark patch
     under part of it still counts (a horizon coaster's texture had read as 4.4:1).

   **Slice 6b, critical CSS** (2026-12-08):
   - A page that blocks on stylesheet files (they ship as files in `efficient` mode, or when large
     or shared) gets the rules its first screen needs inline, and loads the files without blocking
     (`media="print"`, switched to `all` on load; the links as they were inside `<noscript>`). An
     automatic repair: "critical CSS for N pages" in the report, `critical` in `--json`.
   - **Part of the style model** (`critical.rs`, called from `style.rs`): the model lays every
     page out with its full stylesheets at the three widths anyway; in each light width it also
     records what the first screen shows, with every element around it, which is what the rules
     must style. A style rule stays when one of its selectors, dynamic pseudo-classes and
     pseudo-elements taken off, matches such an element through Blitz's own selector matching (a
     selector it cannot parse stays). Font faces, registered properties and statements stay;
     keyframes stay when a kept rule names them; conditional rules keep the children that stay.
     Several stylesheets are reduced each in place, so their cascade holds. A separate pass with
     its own layout cost 1.4 ms a page; sharing the layout makes the split free when nothing is
     split, and one more layout when something is.
   - **Verified, deterministic**: the page laid out again with each stylesheet replaced by its
     critical rules; every element of each first screen must keep its box (as the screen shows it)
     and paint the same values (fifty painted properties), compared in document order. Otherwise
     the files keep blocking and **`critical.split`** (warning) names the element and what changed,
     such as a grid column sized by content far below. When the first screen needs nearly
     everything, nothing is split and nothing is said.
   - **Applied in the verify stage**, beside the image hints: the head's own blocking links are
     rewritten, the page is read again by the oracle, and the model (of the page before the
     rewrite, which is the page once its stylesheet arrived) is realigned with the unrendered
     elements the rewrite inserted (`Style.realign`), so the checks read what ships. A rewrite the
     browser would read otherwise keeps the stylesheet blocking and is reported as an lfm bug.
     Results are kept with the page's verification, by everything they are computed from.

   **Slice 7, frames in `lfm dev`** (2026-12-08):
   - `/_dev/frames/<page>/` (the home page's at `/_dev/frames/`) shows a page's frames at phone,
     tablet and desktop width, half a screen apart from the top until its bottom shows (at most 40
     per width), at half size side by side, with every page a link away. Each frame is the same URL
     with `?w=<width>&k=<n>`. Linked from `/_dev/`.
   - **Native** (`frames.rs`): one layout per page and width, with the style model's files, images
     and container settling; each frame scrolls the viewport and paints the whole scene, so fixed
     boxes stay put and sticky boxes stick where browsers stick them (pixel-tested against the
     cases Chrome shows), composited on white and encoded as JPEG.
   - Painted when a page's view is asked for, off the server's event loop, and kept in memory by
     what they show (the page's bytes and every file it loads): a compile that left the page alone
     paints nothing again. Nothing is written to disk. The dev pages keep a light canvas when the
     browser prefers dark.

   **Slice 8a, the script engine** (2026-12-08, `native/rust/src/script.rs`, `script.js`):
   - **QuickJS-ng through rquickjs**, a DOM bound to Blitz's document: about forty native
     operations (nodes, attributes, text, markup, selectors, geometry, computed values, scrolling,
     local files, URL parsing), and over them a prelude in JavaScript with the web platform
     landing-page scripts use: nodes and elements with their reflected properties, events with
     capture and bubbling, `classList`, `dataset`, `style`, forms with constraint validation and
     number inputs, tables, `template`, `dialog`, `details`, media, timers, animation frames,
     `IntersectionObserver`, `ResizeObserver`, `MutationObserver`, `matchMedia` (sizes, input
     kind, the preferences), Web Animations, `fetch` and `XMLHttpRequest` of local files, `URL`,
     storage, cookies, history, `Intl` numbers, plurals, dates (time zones by the EU and US
     daylight rules) and lists, each format checked against Chrome's output.
   - **Virtual time**: timers, frames, observers and CSS animations share one clock that advances
     to the next task, never in real time. `Date.now` and `Math.random` are fixed by seed: a run is
     the same every time. A first load runs classic scripts in order, then deferred and module
     scripts, `DOMContentLoaded`, `load`, then the clock until nothing is scheduled or two seconds
     pass. Scripts of other sites are not run and no request leaves the build.
   - **Never faked**: an API not implemented is reported by name as unverified (a throwing one
     stops the script there; drawing on a canvas or a font loaded by script goes on, undrawn).
     A `ReferenceError` on a page that loads scripts from other sites names those scripts instead
     of reporting an error. A file whose existence is unknown (`lfm check <url>`) is unverified,
     never a 404.
   - **Bounded**: a budget of about 200 million operations per page (an endless loop is reported
     and stopped), 256 MB, and 20 000 tasks.
   - **Cost**: the prelude is compiled once per process to bytecode without source text or line
     tables, and one runtime serves each worker thread (each page gets its own context and
     globals); a runtime that held a stopped page's failed jobs is dropped, never reused. A page's
     whole run is about 1 ms; 150 scripted pages add 35–50 ms to a compile (warm 301 → 335 ms).

   **Slice 8b, the first load as checks** (2026-12-08):
   - Part of the style model: a page with a script runs once more at the phone, on the model's
     own document after its variants were read (finite CSS animations ended), and a second time on
     a fresh document with reduced motion asked for, only when its scripts moved anything or asked
     for the preference.
   - **`script.error`** (error): uncaught exceptions and unhandled rejections, with the script's
     path, line and column. **`script.console`** (warning): `console.error`. **`script.request`**
     (error): a local file a script fetches or loads through an element it adds that the build does
     not serve. **`script.unverified`** (warning): an API the engine lacks, by name. Release's
     `release.runtime` is these four.
   - **`layout.no-script`** (warning): without scripts no legible main heading on the phone's
     first screen while scripts show one (it explains `layout.first-screen`'s missing heading), or
     fewer than half the words (from 40).
   - **`ux.reduced-motion`** judges a page whose scripts did something about motion as they leave
     it with the preference set: what scripts animate (`element.animate`) or scroll smoothly, and
     every element's CSS motion. The old trust in any script that mentioned the preference is gone:
     a script that asks and then throws no longer silences the finding.
   - The engine gets the build's scripts and data files and the list of every URL it serves (pages
     included, their HTML answered empty and named unverified). What a page's scripts read, found
     or not, is recorded with its verification, so changing a script or a data file verifies again
     only the pages that read it.
   - On Horizon, every script finding was an engine gap until closed (`valueAsNumber`, table rows,
     `Intl.DateTimeFormat` and `ListFormat`); with them closed the engine agrees with Chrome's
     console on every page: no findings.

   **Slice 8c, scroll scenes with scripts** (2026-12-08):
   - **The walk**: after the first load the engine scrolls the page half a screen at a time, as
     frames do; at each position a scroll event, observers and frames run for a second of virtual
     time, CSS animations and transitions with them, before the document is handed on. A frame's
     callbacks are rendered by the next frame, as in browsers (a class an observer adds starts its
     transition then).
   - **`layout.empty` with scripts**: a page whose scripts changed what a frame can show (an
     element's display, opacity, visibility or box, or an element added) or that respond to
     scrolling (observers, scroll or touch listeners, running frames) is judged as the walk leaves
     each position, at every screen size. Scripts that changed it once, without reading the screen
     or responding to scrolling, leave the same page at every size: that page is restyled per size
     and scrolled through, without running the scripts again. A page whose scripts change nothing
     visible is judged as served, exactly as before. Each position is judged as the static check
     judges a frame (legible text, media of 64 px with 48² px on screen, a background image over a
     quarter of it; at half opacity or more; outside fixed bars and thin sticky headers; sticky
     boxes where the painter puts them).
   - **Frames in `lfm dev`** of a page with scripts are painted from the same walk.
   - Engine fixes on the way: the window's event methods work when called bare
     (`addEventListener(...)`), a scroll event fires only when the position changed, and the page
     is brought to rest (transitions started, ended, their end values shown) before it is read.
   - **Cost**: 150 scripted pages whose scripts set only a data attribute: warm 274 → 327 ms
     against slice 7, 17.3 G instructions against 14.4 G on one core.

   **Slice 9, Lantern metrics and the four Lighthouse scores** (2026-12-09):
   - **Lantern** is the copy in Chrome DevTools' trace engine (`@paulirish/trace_engine` 0.0.70,
     BSD-3-Clause), bundled with esbuild into `native/rust/assets/lantern.js` (`lantern-bundle.sh`
     rebuilds it). lfm runs it ported to Rust (`lantern_sim.rs`, 2026-12-21): the same operations
     in the same order, with JavaScript's rounding, `Math.max` and Map orders, 0.2 ms a page
     against 7 ms in QuickJS. The bundle and the driver run only in the tests, which hold the
     port to the bundle's numbers bit for bit on thousands of generated loads.
   - **The load lfm knows** (`lantern.rs`): from the styled document, the requests a phone makes
     (the document, blocking and async stylesheets and scripts, fonts the first screen uses, the
     images Chrome would load at 412 px and DPR 1.75: `srcset` and `<picture>` media evaluated,
     lazy images within 2500 px of the screen, preloads), their sizes as shipped and text
     compressed as hosts serve it, what each waits for, and the main thread's work: parse, style,
     layout and paint per element, and the scripts' tasks with the work QuickJS counted for them.
     The driver lays out the observed load, builds Lantern's requests and trace events from it, and
     runs Lighthouse's mobile simulation (150 ms RTT, 1.6 Mbps, CPU ×4) for FCP, LCP, Speed Index,
     TTI and TBT. CLS is the shift lfm measures: images without a size, and what scripts move.
     Speed Index, TTI and TBT simulate the same graph, which runs once.
   - **Scores**: Lighthouse 13.7's log-normal curves and weights for performance; its audit lists
     and weights for accessibility (58), best practices (13) and SEO (10), each audit answered by
     lfm's DOM, cascade, layout and script facts. ARIA roles and attributes come from axe-core
     4.14.1 (MPL-2.0) and the generic link texts from Lighthouse, generated into
     `lighthouse_data.ml` by `scripts/lighthouse-data.mjs`. Audits a build cannot know (the
     served headers, HTTPS, the console of the real network) pass.
   - **Reported**: a `lighthouse` line after every compile and `lfm check` (the four site-wide
     scores, the lowest page named), each page's scores and metrics in `--json`, and
     `lighthouse.<audit>` findings for each failing audit and each metric under Lighthouse's good
     threshold, said once per page.
   - **Calibration** against Lighthouse 13.7 (Chrome, mobile, served gzipped) on the Horizon site:
     every page within one point (two at 100 against 99, four equal), no false findings. FCP lands
     within about 60 ms once Lighthouse's HTTPS handshake is allowed for. LCP differs most where a
     script-driven tab layout lazy-loads its images.
   - **Cost**: the 150-page bench warm 370 ms and cold 401 ms (budgets 500 and 1000), one page 29 ms.
     Gzipped sizes are computed once per call, the audits share one list of elements and their
     roles, and the target-size audit fetches each box once.

   **Slice 10, CPU and animation rules** (2026-12-09):
   - **From the style model** (one finding per page, the first three named):
     - `perf.layout-animation`: a keyframe animation or a transition with a duration that changes a
       size, position, spacing, border width or text metric (`Style.relayout`, sent with the
       request so the keyframes Stylo parsed and the computed transitions are judged by one list).
       Shapes inside an SVG drawing repaint the drawing, not the page, and are left out.
     - `perf.transition-all`: `transition: all` (or no property) with a duration.
     - `perf.will-change`: on the root or the body, or layers covering more than three phone
       screens together.
   - **Measured as the scripts run** (each per script or element):
     - `perf.passive-listener`: a touch or wheel listener that is not passive (passive: false, or
       none on an element other than the window, document and body, which Chrome makes passive)
       and whose source never calls `preventDefault`, Lighthouse's own test.
     - `perf.scroll-layout`: a scroll listener in the walk that changes the page and reads its
       geometry in the same event. The layout is brought up to date before each listener, as a
       rendered frame would have, so only the listener's own write then read counts.
     - `perf.frame-loop` and `perf.interval`: frames still requested, or a timer repeating more
       often than every 100 ms, at the end of the phone's walk (seconds after load, scrolled
       through), or at the end of the first load where no walk ran. A loop's message gives its
       script work per frame in milliseconds on Lighthouse's phone.
     - `perf.offscreen-video`: a video a script plays that is entirely off the screen at a
       position of the walk; a playing video makes the page walk.
   - The oxc parser, approved for these rules, was not added: measuring sees exactly what runs.
   - On the Horizon site: one finding, `left` transitions on rooftop's day/night toggle. The bench
     is unchanged (warm 371 ms, cold 393 ms).

   **Slice 11, missing glyphs and fonts as browsers match them** (2026-12-09, found while building
   `lfm tools shot` against Horizon and checked in Chrome):
   - **`layout.glyphs`**, the Tier 1 missing-glyph check the slices had left out: each glyph run of
     the layout knows the font file that drew it. A run drawn by another font than the family its
     element names first (one the page ships a font file for with `@font-face`; a family only
     `local()` sources give is whatever font the visitor's machine has, not judged), or drawn in that family with characters its
     character map lacks, is a character browsers draw in another face. One finding per family and
     replacement, naming the characters and the elements; emoji, which every browser draws from an
     emoji font, are left out. On Horizon it found six real defects: a non-breaking hyphen, ↗, ▸
     and ↑ missing from Nexa, and two pages that set the site name at weight 200 without an
     ExtraLight face, so the browser picks the digits-only subset and draws the letters in Helvetica.
   - **Font matching as CSS does it** (vendored blitz-dom, `lfm_fonts`): the face set is chosen by
     weight and style first (CSS Fonts 4, 5.2), `unicode-range` splits faces within it, and a
     character no face of the matched weight covers goes to the next family, never to another
     weight of the same one. Faces are recorded per document and dropped with it, so pages that
     declare a family differently never mix (in tests, and in a long `lfm dev`).
   - The page-file reader loads what inline `<style>` blocks and `style` attributes reference.

   **Slice 12, fidelity found by `lfm tools inspect`** (2026-12-09, on python.org and Stripe):
   - **`:has()` and `:nth-child(… of S)`** were behind Stylo preferences left off, so the cascade
     dropped every rule using them; every current browser applies them. Both are on.
   - **Classic scripts are sloppy**, as in browsers: rquickjs evaluates strict by default, so `this`
     in a plain call was `undefined` and UMD wrappers and html5shiv threw (`script.error` on
     python.org's Modernizr). Modules stay strict.
   - **Text runs and inline boxes are the content area** (the font's ascent and descent around the
     baseline), where an inline background paints and browsers measure an inline box, not the line
     box with its leading. Contrast had measured the leading's ground beside an inline button.
   - **Inline boxes as browsers lay them out and paint them** (vendored blitz-dom and blitz-paint):
     an inline element's horizontal margin, border and padding are a zero-height inline box at each
     edge (`lfm_inline`), glued to its text by a word joiner and a line-break rule parley honours, so
     the text around it moves over and an edge wraps with its word. Each fragment paints its shadow,
     background (colours, gradients, images), border and radii through the block painter, its cut
     edges straight (`box-decoration-break: slice`). The painter had drawn an inline background's
     colour only, over the content area, without padding; layout had ignored the edges.
   - **A border styled `none` takes no room**: Stylo keeps `border-*-width: medium` (3 px) computed
     there; lfm's inline layout and painter read the width through the style, as browsers do.
   - Contrast samples only the pixels wholly under a run, in the painter's scale: with runs that hug
     their glyphs, a pixel a run only touches shows what is around it.
   - **Screenshots use the machine's fonts** for what no page font and not lfm's covers: its symbol,
     math and CJK faces from the standard font folders (no font service, no new dependency), its
     emoji face only for a page with emoji. Text lfm's font covers lays out as the checks measure it.
   - **A checked URL's images reach the engine**, as a folder's do: the fetcher kept only
     stylesheets, fonts and scripts, so a hero image was missing from every ground contrast measured
     on it and from every screenshot. An image counts by its extension or the type it was served
     with.
   - **`target-size` counts only targets that show**, as axe does: a carousel's clipped slides had
     crowded the text link beside them (Stripe: 90, now 93 again).
   - **2× screenshots drew text at half size** (found in the cleanup after slice 12): frames laid the
     page out at 1× and only painted at 2×, so text, which Blitz lays out in device pixels, came
     out at half the size of the boxes around it. The page is now laid out as a HiDPI screen at the
     painting scale; lfm reads Blitz's scrollable overflow, kept in device pixels, in CSS pixels.
   - **One inline fragment function** (`lfm_inline::fragments`) serves lfm's box model and the
     painter; percentages of an inline element's edges resolve against its inline root's content
     box in layout, measuring and painting alike (they had resolved against the root's parent, and
     against 0).
   - System fonts are read only for a page with characters lfm's font lacks.
   - **`lfm tools inspect --after <ms>`**: a page's scripts run at each width up to that time after
     load, the document written back as HTML (`script_settle`, its doctype kept) and read as any
     page.
   - `accessible_name` names headings from their content and images from `alt` (HTML-AAM);
     `A11y.exposed_role` gives the implicit role. `Foreign.read` reads pages as `check` does
     without running a rule, for tools that read the model.
   - python.org's Lighthouse performance score went from 91 to 84 (Lighthouse: 83); Stripe stays
     69 (69).

7. **Deliverables, one at a time**: printable, book, spreadsheet, document, deck, paper, bundle (6.6). The
   paginator comes with the book. **Done 2026-12-14**; each spec is also its record:
   - **Printable**: done 2026-12-11 (`lib/printable`), [printable.md](printable.md).
   - **Book**: done 2026-12-12 (`lib/book`, `lfm book next`, the paginator in `native/rust/src/book.rs`),
     [book.md](book.md).
   - **Spreadsheet**: done 2026-12-13 (`lib/spreadsheet`, Formualizer and libxml2 as second opinions),
     [spreadsheet.md](spreadsheet.md).
   - **Document**: done 2026-12-13 (`lib/document`, `lib/office`), [document.md](document.md).
   - **Deck**: done 2026-12-13 (`lib/deck`), [deck.md](deck.md).
   - **Paper**: done 2026-12-13 (`lib/paper`, added by the owner before the bundle), [paper.md](paper.md).
   - **Bundle**: done 2026-12-14 (`lib/bundle`, where goods go decided once in `Lfm_deliver`),
     [bundle.md](bundle.md).
8. **Generator defaults and intensity** (sections 13 and 14): the language packs, the human and generated
   corpora, then calibration of `copy.machine`, `design.machine` and the intensity contract on them.
   **Done 2026-12-14**: the spec and its record are [defaults.md](defaults.md) (language packs in eight
   languages, image provenance and `images.generated`, every surface, `office.theme`, intensity
   measured and enforced, `design.machine` fitted, `design.cross-page`, `html.reason`). Horizon is
   balanced as built (owner, 2026-12-14) and is redone with the new lfm in production.
9. **`lfm migrate`** for Go-lfm projects — Done (2026-12-14, `spec/migrate.md`): `lfm migrate
   [path] [--write]` plans, translates and proves every page against its old output in memory, and
   writes on a committed git tree only, leaving nothing of Go lfm or itself behind; `lfm skills
   migrate` (printed, never installed) covers the agent's part. Horizon and the shop migrate with
   every compared page rendering the same; an unsupervised Codex trial migrated the shop end to end.
10. **The fast loop** (sections 8 and 9, revised 2026-12-15): lfm dev started by the first hook and
   ended when idle, reached through `.lfm/dev.sock` by the hooks, the Stop gate, `lfm compile` and
   `lfm agent wait`; pre-tool marks and the attribution of changes and findings to sessions; recorded
   reads as the dependency graph of every stage; the asking session's pages first, early first errors,
   stale work dropped; each page published on its own; frames of changed pages in `.lfm/frames/`.
   **Done (2026-12-15).**
   - `Fs`, `Snapshot` and `Stage` keep the reads and results of each stage per page. Each compiler
     thread passes its recorder to its parallel jobs. A watcher lookup on the same domain used to
     count as a read by the page being compiled, giving another session its errors.
   - Generated variant names now hash their encoded bytes. The private key still includes
     the encoder version. Warm and cold builds agree after edits to fonts, SVG-linked images,
     CSS imports, book illustrations and JavaScript package manifests. Scoped in-memory trees
     exercise the same reads and invalidation as disk. The 150-page and four-product fixtures
     retained identical cold outputs after the name migration, including all 459 rendered frames.
   - One locked `lfm dev` per site, started by the first hook or in a terminal. The adapters mark
     tool windows. The ledger, finding owners and session cursors decide the difference each hook
     gets and which errors block its Stop. Without dev, the hook and compile still use the digest.
   - Verification in priority batches, the first owned error sent early, two cancellations at most
     before a page finishes. The preview keeps each good version and its assets. Only a wholly good
     site replaces the output folder. The newest version supplies the three PNGs even on errors.
   - Both properties passed on macOS. All 5,840 findings on the 135-page site matched byte for byte
     on one domain and all. On a copy, two and five concurrent Claude sessions each heard their own
     link error and blocked once. The first could finish after its repair while the rest still had
     errors. Five further rounds of five passed.
   - The C1/C2 table records current timings. Save to browser load includes the page's
     verification. The hook row includes the process and reply, and the first error includes
     writing the edit. The private fixture receives a fresh copy for each benchmark session.
   - Unnamed shell hooks now synchronise with a watcher cookie on local volumes. On the same
     one-page fixture, 31 unchanged post-tool calls had a median of 36.43 ms before the change
     (21.40 ms in dev, load 6.2) and 15.87 ms after it (0.70 ms in dev, load 20.0).
     The shell replay saw all 200 writes both alone and with 12 busy processes. See `bench/watch.py`.
   - With all 135 pages using the same head component, changing it took 9.83 s to answer and
     24.48 s to finish the 405 PNGs. A broken link there answered in 170 ms. Twenty saves 100 ms
     apart on one page cancelled six runs in three pairs. Each pair was followed by a completed
     run. The browser got the last edit.
   - Startup draws zero frames instead of 405. After startup and after ten edits, respectively,
     `vmmap` footprint fell from 2.6/2.8 to 1.5/1.4 GiB. RSS went from 1,130/888 to 1,685/1,879 MiB
     with 1.6/2.1 GiB swapped before and 264/219 MiB after. The SVG memo held 10.8 MB after ten.
     Idle cost 0.01 CPU seconds in ten. Forced compaction took 194–239 ms, so idle runs two major
     cycles instead. Interleaved cold compiles against M4 cost 2.1% more instructions and 3.0%
     more cycles (`/usr/bin/time -l`, two each at load 17–20).
   - A chapter edit still paginates the whole book. The bundler reports the imports of a split JS
     bundle together, so attribution includes all its entries. Cancellation takes effect between
     native calls. These are the limits of the current paginator, bundle graph and engine interface.
   - **Many sites at once.** The preview now binds successive ports on collision. A private pipe
     reports startup errors. A shell naming a second site opens a window at both. A cross-site
     write reached its author and blocked that session once at the destination.
   - Three cold starts exceeded the old 36 s hook wait with unrestricted pools and
     with a fixed three-core cap. A fixed cap also leaves cores unused when one site works alone.
     Dev now borrows slots for a batch or drawing. On ten cores a grant and release cost
     2.1–2.4 µs alone (100,000 trials each). A queued foreground job went first in 15/15 trials.
     No helper process or periodic wakeup. Pressure can drop the native memos and compact an idle
     heap. The status total is RSS, which excludes swap.
   - Outside a site, 31 warm launches at load 14 gave median pre/post times of 5.3/4.5 ms,
     down from 10.9/10.8. The same binary now resolves paths before starting OCaml. Page faults
     fell from 582 to 23 per hook. The remaining cost is mostly process launch and loading.
   - With simultaneous Claude tools on three and five two-page sites, two sessions each,
     median pre/unchanged/error answers took 23/24/30 and 29/30/48 ms at load 10–12.
     All six and ten sessions heard only their own errors and each gate blocked once. The
     logged silent request took 1.2/1.5 ms median.
   - Three and five copies of the 135-page site, one session each, got distinct previews and
     isolated findings and gates at load 12–20. Cold runs took 43–59 and 97–110 s. The hook
     waits up to 55 s inside the harness's 60 s, then reports pending. Two of three and five of
     five needed the next hook. Median pre/unchanged/first error took 42/57/524 and 57/37/657 ms.
     Across 27 clean page edits on three sites, the median answer took 352 ms, 61 ms over the
     run by paired differences. Even the logged request exceeded the run by 33 ms median.
     Three sites reported 1,567 MiB
     resident after startup and 1,240 after ten edits with about 16 GiB of system swap in use.
   - **Deliverable scope (2026-12-15).** Discovery keeps each product ID. A scoped live compile
     reuses recorded stages and answers separately, even when the site cannot publish. Tests cover
     merged scopes, untouched sibling bytes, download path collisions, bundle dependencies and
     agreement with cold reports through the dev protocol.
   - **Agent state (2026-12-15).** The 135-page scratch copy with two verdict generations used
     8,179,044 bytes. The local stamp table and one verdict now take about 242 KB together.
     `bench/agent_state.exe` checks the same site with a fallback cursor and journals against
     400,000 bytes. Tests cover deletion during live and fallback sessions and failed writes.

## Engines: heavy tools and their replacements

### Patches to the vendored engine

lfm builds on vendored copies of Blitz (blitz-dom, blitz-html, blitz-paint), Stylo and Taffy in
`native/rust/vendor/`. Every change is marked `lfm:` where it is made; this is the list to carry
across an upgrade, and what to offer upstream. stylo_taffy, vello_cpu and Formualizer's workbook
crate are vendored too (`vendor/stylo_taffy`, `vendor/vello_cpu`, `vendor/formualizer-workbook`,
the last without its tests and examples, whose targets its manifest no longer names). Whole modules of lfm's own: `blitz-dom/src/lfm_fonts.rs`,
`blitz-dom/src/lfm_inline.rs` and `blitz-dom/src/lfm_spread.rs`.

- **Fonts** (blitz-dom `lfm_fonts`, `document.rs`, `resolve.rs`, `font_metrics.rs`,
  `stylo_to_parley.rs`, `net.rs`): `@font-face` `unicode-range`, and face sets matched by weight and
  style as CSS does, recorded per document; one shared collection. `util.rs`: the fonts SVG text is
  drawn with and the families its generic names resolve to. `stylo_to_parley::system_family`: a
  system font named but not shipped (Arial, Times, Courier, `-apple-system`) as its generic family,
  on every platform (upstream maps only the Apple names, and only on Apple hosts). `net.rs`:
  `local()` sources answered by the embedder (`set_local_fonts`; upstream skips them), and the
  metric descriptors carried to `lfm_fonts::adjusted`, which writes them into the face. Blitz
  registers its Bullet face (list markers) only in a font context it makes itself; lfm's own
  contexts register it beside Liberation, or bullets fell back to `monospace`.
- **Inline boxes** (blitz-dom `lfm_inline`, `layout/inline/build.rs`, `layout/inline/layout.rs`,
  `node/node.rs`; blitz-paint `render.rs`): horizontal margin, border and padding laid out as edge
  boxes glued to their text; each line's fragment painted with its background, border, radii and
  shadow.
- **Images** (blitz-dom `net.rs`, `node/element.rs`; blitz-paint `render.rs`, `render/background.rs`):
  pixels the compiler holds arrive raw, or as a smaller rendition with the natural size.
- **Scripting on** (blitz-html `html_sink.rs`): `<noscript>` holds text, as in browsers.
- **SVG** (blitz-dom `node/serialize.rs`, `node/svg.rs`): ids that tie usvg's nodes to the DOM's.
  `util.rs` lets the embedder memoise self-contained SVGs and measure the bytes each tree keeps.
- **Layout** (blitz-dom `stylo/dom.rs`, `resolve.rs`, `stylo_to_kurbo.rs`; taffy `flexbox.rs`):
  container queries from each container's last layout; an inline root that became a block; 3D
  transforms flattened; a single-line flex container sized to fit-content.
- **Painting** (blitz-paint `lib.rs`, `render.rs`, `text.rs`): sticky boxes stick, fixed boxes can
  scroll with the page, a region painted alone, text left out to measure the ground under it, and
  each glyph run's text and per-glyph ranges left for a scene that writes text (`set_run_text`: a
  PDF's ToUnicode map and tags).
- **Ink** (blitz-dom `lfm_fonts::ink`): the union of glyph outlines' bounds, what a printed page
  shows of text.
- **Box shadows' powers** (vello_cpu `fine/common/rounded_blurred_rect.rs`): the blurred rounded
  rectangle called `powf` three times per pixel, lane by lane (upstream's `TODO: SIMD`). Each call
  site now keeps each lane's last input and power: where the transform keeps axes a column's lanes
  share their `x` and every step of a strip meets the same rows' `y`, so most powers are taken from
  the lane or the step before, the same bits as computed (a 3000 × 2250 listing image paints in
  about a quarter fewer cycles). `lfm_plain_powers` computes every one, as upstream does, for the
  test that compares the pixels (`frames.rs`).
- **No pool for a replaced engine** (formualizer-workbook `workbook.rs`, `open_preserving`): the
  workbook it starts from built an engine with the default configuration, which starts a rayon pool
  of one thread per core, and the source's own engine replaced it at once. lfm opens four workbooks
  per spreadsheet compile, so it started 40 threads on a ten-core machine, whatever `LFM_DOMAINS`
  said, each spinning before it slept; that engine now evaluates on its caller's thread, as
  `recalc.rs` asks of the one that stays.
- **Inline layout on helper threads** (blitz-dom `lfm_spread`, `resolve.rs`): while a
  `lfm_spread::spread` guard lives, a resolve on that thread shapes its inline roots with up to
  that many helper threads of its own, taking them from one queue, each with a fresh layout context
  and a copy of the document's font context (a shared collection, so the same fonts), in the
  document's `@font-face` scope; the results are applied in order, the same as one thread lays
  them out (`book.rs` tests compare every box and glyph). The book printer asks for one per core
  beyond its own. Upstream's `parallel-construct` stays off: it runs on rayon's pool, where a
  thread waiting for its share runs any other job meanwhile under its own per-thread painter
  switches, and its font broadcast would register every face again into a shared collection.
- **Tables** (blitz-dom `layout/table.rs`, `layout/construct.rs`, `node/element.rs`, `node/node.rs`;
  stylo_taffy `wrapper.rs`; blitz-paint `render/border.rs`, `render/background.rs`, `render.rs`): the
  collapsing border model of CSS 2.2 §17.6.2 — every edge resolved (hidden, width, style, first),
  each cell laid out with half of each edge it holds (`lfm_border` in stylo_taffy), each edge
  painted in its own width, style and colour above the cells. A cell's `height` is a minimum and its
  `width` its column's hint, for every reader of its style (stylo_taffy `convert::lfm_heights` and
  the wrapper; before, the table's grid saw the minimum but the cell's own layout a fixed height,
  so a wrapped cell overprinted the next row). In the automatic layout every row's cell widths
  count, the widest per column, and a width never makes a column narrower than its longest word
  (`minmax(min-content, width)`); the first row alone decided before, so a header row without
  widths discarded them (found on the shop's handover kit, 2026-12-10).
- **List markers** (blitz-paint `render.rs`, `text.rs`): `stroke_text` takes the text its layout was
  built from, so an outside marker's glyphs carry "1. " and not its item's text. They carried the
  item's, cut "Für" inside its "ü", and Krilla's panic aborted lfm during unwinding.
- **Vertical writing** (blitz-dom `lfm_inline::text_axes`, the `writing-mode` feature on; blitz-paint
  `render.rs`): text laid out in its own axes is turned onto the page for `vertical-rl`,
  `vertical-lr` (line by line), `sideways-rl` and `sideways-lr`, in paint and in lfm's run boxes.
- **Table rows share extra height in proportion** (taffy `compute/grid/track_sizing.rs`
  `stretch_auto_tracks`, `compute/grid/mod.rs`, `style/grid.rs` `lfm_is_table`, `style/mod.rs`):
  a table taller than its rows gives the extra height to its rows without a `height`, else to all,
  in proportion to their heights, as Chrome does (CSS 2.1 §17.5.3); equally only when every such row
  is empty. Taffy's grid stretches `auto` tracks equally, which is right for grids and still applies
  to them and to a table's columns.
- **Vertical text in a table cell wraps at the cell's height** (blitz-dom `layout/writing_mode.rs`
  `lfm_cell_block_size`): while a row is measured, a cell with a definite length `height` lends it
  as the available inline size of an orthogonal flow, as Chrome does: a vertical cell fits its text
  into its own border box (its intrinsic contributions too, which the row is sized from), a
  vertical child of a horizontal cell into the cell's content box (`box-sizing` respected, a side
  without a border style counting nothing, half of each edge in the collapsing model). A
  percentage, a row's height, the table's or a cell further up give none; the final pass wraps at
  the row's height, as before.

Both were measured against Chrome on the shop's printables (2026-12-10) and closed 2026-12-12.
Hyphenation, closed 2026-12-11 (blitz-dom `layout/hyphenate.rs`, blitz-paint `text.rs`, hypher
approved): `hyphens` computes (its Servo preference on); text with `hyphens: auto` gets a soft hyphen
between the syllables of its words in its `lang` before layout; a line broken at a soft hyphen draws
the font's hyphen, which the PDF maps back to the soft hyphen; and a line whose hyphen would cross
its end is broken again narrower by the hyphen (text beside floats keeps Parley's break). Pages report the same as
`layout.broken-words`.
- **Restyle after a device change** (stylo `stylist.rs` `lfm_invalidate_for_device_change`;
  blitz-dom `document.rs` `restyle_for_device_change`): where only author `@media` results flip, the
  style rules inside each flipped `@media` (and the style rule a nested `@media` sits in) are passed
  to `rule_changed` as insertions, so Stylo's stylesheet invalidation restyles only the elements
  they may match; a selector it cannot narrow (`*`, `:root`, attributes alone) still restyles the
  whole tree. A whole sheet or an `@import` flipping, another origin changing, or a flipped `@media`
  holding anything but style rules and the conditional groups around them (fonts, keyframes,
  layers, scopes, properties) falls back to forcing the origin dirty, as before. The cascade data
  is rebuilt either way.
- **Preferences** (blitz-dom `stylo/prefs.rs`; stylo `rule_parser.rs`, `device/servo.rs`,
  `queries/values.rs`, `servo/media_features.rs`): container queries, `:has()`, `:nth-child(of)`,
  `@property`, `@scope`, `@starting-style`, subgrid parsing; media features Servo builds answer.
- **Filters** (stylo `values/*/effects.rs`): `filter: url()` kept in Servo builds, so the checks see
  it. resvg `filter/box_blur.rs` (resvg is vendored too, its filters public): the vertical pass of
  a blur runs row by row with a running sum per column, where upstream walks each column and jumps
  a row in memory at every pixel, and the horizontal pass blurs two rows at once, so their running
  sums overlap in the processor; the same integer sums rounded the same way, so the same pixels
  (a pinned digest in `effects/tests.rs`), and a large `filter: blur()` paints in about half the
  time. `filter/iir_blur.rs`, the blur under a 2 px deviation, likewise: the four channels side by
  side, four rows at once, the vertical pass row by row; every value takes the same floating-point
  steps in the same order, so the same pixels, about ten times faster.

Rule: the default path links everything statically. We decide case by case: link the proven native
library, write it in OCaml when it is small and central, or engineer the browser-grade part ourselves.
No feature is dropped (C1).

Selection: section 10 (best result first, licence second). Every archive builds once per version set
(section 10).

### The blueprint (fennec)

fennec links esbuild and Lightning CSS into an OCaml binary today:

- **Build**: `fennec/buildkit/dune` has a rule that runs `native/build.sh`.
  - Go: `go build -buildmode=c-archive -ldflags="-s -w"`.
  - Rust: `cargo build --release`, as a `staticlib` with `lto`, `codegen-units=1`, `panic=abort` and `strip`.
  - dune pulls both in with `foreign_archives`. The archives rebuild only when `native/` changes, and the
    dune cache keeps them in CI (it saves about 75 s).
- **Linker flags**: `native/emit_flags.sh` writes them per OS.
  - Darwin: CoreFoundation, CoreServices, Security, resolv, iconv.
  - Linux: pthread, dl, resolv, rt, util, gcc_s.
- **ABI**: C stubs copy the results into OCaml strings and free the native buffer, and release the
  runtime lock around blocking calls.
  - The esbuild options cross as JSON, with contexts kept by int handle.
  - Rust returns a `CString`, or null on error.
- **Gaps to fix in lfm** (both fixed; lfm calls the engines through its own bridges, not fennec's):
  - Lightning CSS errors are lost: null becomes a generic failure. lfm needs locations and messages,
    because findings must point at the source. Fixed: every problem carries its file, line and column
    (`native/rust/src/css.rs`).
  - esbuild errors are truncated at 4096 bytes. Fixed: `native/go/main.go` answers esbuild's messages
    whole, with file, line and column, in an answer of any length.
- **Sizes**: `libfennec_css.a` is 15 MB and `libfennec_esbuild.a` 9.9 MB. A fennec binary is 52 MB
  unstripped.
- **Platforms**: linux-x64 and macos-arm64. Linux cross-builds run in Docker buildx. Release builds need Go
  and Rust, so the release ships prebuilt binaries.

lfm adds no second foreign-language toolchain unless a library justifies it. The Go and Rust archives can
each host several libraries; C libraries build alongside them (section 10).

### Tool by tool

| Today | Used for | Replacement | Evidence |
| --- | --- | --- | --- |
| esbuild (Go, in process) | JS/CSS bundling and minification | Same esbuild, as a Go c-archive (fennec) | fennec: cold context 0.4 s, warm rebuild in single-digit ms |
| — | CSS parsing, minifying, lowering, bundling; the facts behind palette and contrast checks | Lightning CSS staticlib, with full error detail, plus its AST or a token stream for our checks | fennec |
| Chrome: critical CSS (`release/browser.go`, `critical.js`) | First-screen CSS split | **Decided (section 6.5)**: Blitz layout at three viewports, Stylo's matched rules, verified by Blitz renders; deterministic because nothing is asynchronous. Only when CSS ships as a file and is large | Kit page FCP 1.7 → 1.2 s in Chrome; seven determinism fixes, all from async loading |
| Chrome: runtime probe and frame-by-frame layout audit (`release/runtime.go`, `layout.go`) | Overflow, covered text, empty stretches, small text, contrast, split values, missing glyphs, first screen, reduced motion, no-JS, frames for agents | **Decided (section 6.5)**: static checks; Blitz for geometry, pixels and frames; quickjs-ng with a DOM bound to Blitz and a virtual clock for everything script-driven. All in every build | Gate: spike |
| Chrome: PDF printing (printables, books, kits, deck and document prints) | PDFs | **Decided (section 6.6)**: Blitz layout plus our own paginator (built: notes at chapter end, hypher hyphenation, contents page numbers by two passes, gutter); **Krilla** writes every PDF (tagged; PDF/UA-1 for printables and the screen book; PDF/A and CMYK planned); no PDF/X (IngramSpark, the one store that asks for it, refuses AI-drafted books; decided 2026-12-12); **hayro** renders the shipped bytes for comparison. go-weasyprint rejected: a second Go runtime next to esbuild, no tags or PDF/A | lfm-engines measured weasyprint at 1.4 s for 50 PDFs; fulgur (Blitz + Krilla) about 1 ms per page; gate: spike |
| Chrome: page images, listing pictures, social cards, book SVGs, bundle hero | Raster images | Social cards: **decided** as SVG templates through **resvg** (section 6.2). Page images, previews and listing art: **Decided (section 6.6)**, painted from the Blitz scene with **vello_cpu** (Rust staticlib, native, not WASM) | vello_cpu: 14 page images 3.5 s → 0.57 s; WASM is 3–4× slower for pixels |
| Lighthouse CLI + Node 22 + its own Chrome | Perf, a11y, best-practices and SEO scores | Scores reported in every build: **Decided**; the engine: **Decided (section 6.5)**: Lighthouse's Lantern (bundled, BSD-3-Clause) and Lighthouse's scoring, reported as the four category scores in every build on our exact dependency graph, with CPU cost from executing the scripts in QuickJS; accessibility as our own DOM, cascade and pixel rules; no browser, no Node | lfm-engines: Lantern in QuickJS matches Lighthouse, 1 s vs 10–13 s; now ported to Rust, held to the bundle bit for bit |
| LibreOffice (`office/`): docx/pptx → PDF, xlsx → CSV cross-check | Rendering check and formula second opinion | **Decided (section 6.6)**: prints come from Blitz and Krilla, never from converting our own files back. Formulas: **Formualizer** recalculates our `.xlsx` bytes and must agree cell by cell. Fit: **harfrust** + **ICU4X segmenter** with Word's and PowerPoint's box rules. Validity: our package and semantic checker plus **libxml2** XSD validation. LibreOffice moves to lfm's nightly canary | It is optional today (`LFM_SOFFICE=none`) |
| Microsoft Word, Excel and PowerPoint on macOS (`office/`) | Repair prompts, recalculation | **Decided (section 6.6)**: the semantic checker ports the Open XML SDK constraints and every known repair trigger; **rdocx** reads our docx as an outside parser, in tests. Real Office runs only in lfm's nightly macOS canary, whose findings become checker rules | Repair detection exists today only in tests and behind env flags |
| epubcheck (Java) | EPUB validity | **Decided (section 6.6)**: our own validator, keyed to EPUBCheck's message IDs, covering everything our writer can get wrong; epubveri as checklist and linking candidate (AGPL; quality first, section 10). EPUBCheck runs in lfm's nightly canary | Needed in CI today; stores refuse files with EPUBCheck errors |
| Chrome for `lfm check <url>` runtime parts | Same as audit | The same in-process tiers as the build (section 6.5): Blitz, quickjs-ng with a DOM bound to Blitz, Lantern | |
| Image decode, resize, encode | Responsive images, social images, favicons (Go lfm does none of the pixel work today) | **Decided (section 6.2)**: `image`, moxcms, fast_image_resize, libwebp (WebP only), mozjpeg (social), oxipng (icons), resvg (SVG) in the Rust staticlib; about 4 MB | Benchmarked on an M5, 2026-12-06: WebP q75 m4 (measured at q75; the default is q78) 163 ms per 3.84 MP; mozjpeg 119 ms; resize 7 ms vs 36 ms |
| Font inspection and subsetting (`fontcheck`, `typeface`) | Font checks, embedding in Office and PDF | Port the inspection to OCaml (bounded binary reads); subsetting with Rust `subsetter` in the same staticlib | |
| HTML5 parsing (Go `x/net/html`) | Every page check; "parses without browser repairs" | **Decided (section 6.5)**: our own tree for built pages; **html5ever** (through Blitz) for foreign pages and as test oracle; selectors from `selectors`, URLs from `url` | Spike: lexbor 0.03–0.16 ms, html5ever 0.09–0.44 ms a page, identical trees |
| JSON-LD expansion (`json-gold` + bundled Schema.org context) | JSON-LD checks | OCaml: expansion of the subset we check, against the bundled context | |
| PDF reading (`pdfx`: pages, outline, scale) | Print checks | Checks run on the paginator's layout before it becomes a PDF; **hayro** renders the shipped bytes to confirm the file shows the same | |
| ZIP writing (`zipx`) | EPUB, Office, downloads | **Built (2026-12-13)**: `Lfm_base.Zip` writes the archive (sorted or ordered names, one fixed time) and takes a compressor; `Lfm_native.Deflate` (`native/rust/src/deflate.rs`, flate2 over zlib-rs) deflates every entry of an archive in one call, on threads when there is more than 128 KB, with each CRC-32. Level 6 by measurement (spreadsheet.md 5.1). An entry is kept stored when deflate does not shrink it, and always for EPUB's `mimetype` (first, uncompressed) and formats compressed already (JPEG, PNG, WebP, GIF, WOFF, archives). Deterministic on every platform: zlib-rs's match finder is the same everywhere, only its speed differs | |

### New engines (section 6.5)

- **Blitz** (Rust staticlib): headless layout and CPU raster for critical CSS, layout checks and frames.
- **html5ever**, `selectors`, `url` (Rust, through Blitz): HTML5 parsing of foreign pages, selectors, URLs.
- **quickjs-ng** (C): page scripts against a DOM bound to Blitz, with a virtual clock. Lantern runs ported
  to Rust; QuickJS runs the bundled Lantern only in the tests, as the port's oracle.

### New engines (section 6.6, deliverables)

- **Krilla** (Rust, MIT/Apache): the only PDF writer.
- **hayro** (Rust): renders shipped PDFs to compare them with the layout they came from.
- **hypher** (Rust): hyphenation patterns for the paginator.
- **harfrust** and the **ICU4X segmenter** (Rust): shaping and line breaking for fit checks in Office files.
- **libxml2** (C, MIT): XSD validation of OOXML parts.
- **Formualizer** (Rust, MIT/Apache): the independent formula engine.
- **rdocx** (Rust): an independent docx reader, lfm's test oracle for every .docx the writer makes.
- Real Word, Excel, PowerPoint, the Open XML SDK, EPUBCheck, veraPDF and LibreOffice run only in lfm's
  nightly macOS canary, never in the product.

## Open questions for the owner

1. ~~The command name~~: `compile` stays (section 7, Decided 2026-12-06).
2. ~~The three-tier quality checks (6.5)~~: Decided after the spike (2026-12-06), html5ever instead of lexbor.
3. ~~Deliverables (6.6)~~: Decided after the spike (2026-12-06); libxml2 and the fit layer are measured
   when they are built.
4. ~~Test runner~~: fennec-hunt's inline tests, vendored (section 10, Decided 2026-12-06).
5. ~~Deliverables authored in Markdown or HTML?~~ Decided (2026-12-06): books, decks and documents stay
   in Markdown (6.6).
6. ~~Platforms~~: Linux and macOS, x64 and arm64, static (section 10, Decided 2026-12-06).
7. ~~Sizes and throughput~~: measured in the spike (6.5 and 6.6 results); new engines are measured as they
   are added.
8. ~~TLS without gmp~~: Decided (2026-12-19): HTTPS in the Rust engine with rustls and ring (section 7,
   `check`). ocaml-tls had brought zarith and gmp, which no table listed and which kept the macOS
   binary from linking only the system.
9. **Open items of the box audit** (2026-12-08, re-read against the code 2026-12-18), each a decision:
   - ~~The `--json` file manifest~~: built 2026-12-19, a carry-over from Go lfm (6.1): `files` with
     output, name, bytes and SHA-256, read under the lock and only for `--json`.
   - ~~*Sitemap dates*~~: Decided with the owner and built 2026-12-19 (section 4): `updated`, a page-only
     day, is the sitemap's `lastmod` and `page.updated`; `seo.updated` reminds from a local record.
     Nothing derives a date: a ledger resets on a fresh clone, and git history cannot tell a typo
     from a rewrite, while search engines trust `lastmod` only while it is right.
   - ~~*Locales*~~: Decided with the owner and built 2026-12-19 (section 4): `translationKey`, a
     page-only name each language version shares; lfm writes the `hreflang` links and `x-default`,
     and `page.translations` lists the versions. `seo.hreflang` checks the links of sites lfm did not
     build. Versions on separate hosts stay out of scope until a project needs them.
   - ~~*Build profiles*~~: Decided with the owner and built 2026-12-19: overlay files per profile,
     `lfm compile --profile NAME` into `_output-NAME/` (section 4).
   - ~~*Verbatim regions and link tagging*~~: Decided with the owner and built 2026-12-19: a
     `{% raw %}` region between elements ships byte for byte; `linkParams` tags links before the
     checks (section 4).
   - ~~*Folder checks*~~: Decided with the owner and built 2026-12-19: no page-count limit (the
     32 MiB total bounds a read), a sitemap URL is its pages, `--json` has a verdict per page
     (section 7).
   - ~~*Rule groups for `lfm check`*~~: Decided with the owner and built 2026-12-19: `--rules`
     selects rule families or IDs, `-family` leaves one out, on `lfm check` only (section 7).
   - ~~*Collections and feeds*~~: Decided with the owner and built 2026-12-19: listings are
     `page.children` with `sort`; `feed: true` writes an Atom feed of a page's children (section 4).
   - ~~*Mixed sites*~~: Decided with the owner and built 2026-12-19: `mounts` in `lfm-root.json`
     (section 6.2). `_shared/` components for HTML lfm did not build stay out: the other build
     would still need its own loader, so lfm would gain an output format without removing it.
   - ~~*`lfm migrate` variants*~~: Decided with the owner and built 2026-12-19: copies of one
     structure become one component with inputs (section 7).
