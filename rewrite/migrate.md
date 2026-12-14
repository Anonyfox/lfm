# lfm migrate: spec

Status: designed 2026-12-14, step 9. The owner's brief: a one-time migration of Go lfm projects, single
pages and whole sites, optimized, idiot proof and safe, that leaves no heap of junk behind once it
succeeds; first decide how much a tool can do and how much an agent must, with the leanest surface.

## 1. What there is to migrate

Surveyed on the owner's production projects (2026-12-14):

| | horizon | shop |
| --- | --- | --- |
| Go projects (`lfm.json` + `index.html.tmpl`) | 22, one host | 28, one host, plus 4 stale copies in `qa/` claiming their parent's URL |
| Templates (`*.tmpl`) | 211 | 158 (27 of them printables) |
| Partials | per page, synced from `shared/partials` by a script; the copies have drifted (the footer differs) | per page, synced the same way |
| `data/*.json` | 22 | 71 |
| Deliverables | none | 82 printable, 33 document, 18 deck, 11 spreadsheet, 17 bundle folders |
| Config | `url`, `urls` (cross-page links, legal pages, ids for JSON-LD), `data`, `jsonld`, `build.validation.rules` (the same ~80 raised levels on every page), `footer: false` | the same, plus `seller`, `data.commerce.offers`, `build.browserData`, `deliverables` |

Go template constructs across both (statements): 1,009 `template` calls, 823 `range`, 441 `if`,
257 `else`/`else if`, 129 `style`, 53 `script`, 64 `define`, 56 `with`, about 80 variable
assignments. Functions: `index`, `slice`, `eq`/`ne`/`lt`/`le`/`gt`/`ge`, `and`/`or`/`not`, `dict`,
`len`, `printf`, `html`, `js`; in printables also `seq`, `chunk`, `add`, `mul`, `sub`, `mod` and the
generators (`calendar`, `bingo`, `wordsearch`, `sudoku`, `maze`).

Everything there is mechanical: a closed template language with known semantics, a documented
config table, a fixed file layout. What is not mechanical is judgment: which of two drifted footer
copies is right, what a concept's images are, how a page meets rules Go lfm did not have.

## 2. Tool or agent

**The tool does everything that has one right answer, and proves it did it right. The agent does what
needs judgment, guided by the report and one skill.**

| Work | Who | Why |
| --- | --- | --- |
| Find the projects, place each page by its `url`, make a site of several | tool | the URL is the page's identity in both worlds |
| Config: every Go key to its new key or into the templates | tool | a fixed table (4.2) |
| Templates: Go `html/template` to lfm's Jinja | tool | a closed language; every construct in use has a translation (4.3) |
| Partials to components; identical copies across pages to one `_shared/` component | tool | identity is byte equality after translation |
| `{{style}}`/`{{script}}` to `page.css`/`page.js` imports | tool | fixed names (design 5.6) |
| `data/*.json` into `lfm.json`; `urls` into hrefs | tool | design 5.2 and 4 |
| Printable templates, deliverable config | tool | the same translator; a field table |
| Proof: the new build renders what the old output shows | tool | compare against the old `output/` (5) |
| Remove what the old layout needed and the new one does not | tool | after the proof, with git as the undo (6) |
| Drifted partial copies: choose or merge | agent | two different footers have no right answer |
| A construct the translator refuses (a variable reassigned inside a loop and read after it) | agent | rare; the finding names the line |
| Concept and research in the new formats (the Imagery `Kind` column), `intensity`, the new rules' findings (`design.machine`, `html.reason`, the packs) | agent | the new lfm judges more; meeting it is design work |
| Scripts around Go lfm that lfm now does itself (partial sync, sitemaps, footer, link graph) | agent | the report lists files that are not lfm's; the skill says which jobs lfm took over |

## 3. The surface: one command, one flag, one skill

```
lfm migrate [path]           read, translate, build and prove in memory; print the plan; write nothing
lfm migrate [path] --write   the same, then write it, when nothing stands in the way
lfm skills migrate           the agent's part
```

- **`path`** is a Go page or a folder holding Go pages (default `.`). One host is one site; projects of
  several hosts under one path are an error that names each host's folders.
- **Without `--write` nothing is written.** The report is the plan: each page old folder → new folder,
  each component and the pages calling it, each config key moved, each file removed, each file kept
  because it is not lfm's, and the findings. An agent reads it before writing; a person can too.
- **`--write` refuses** while any `migrate.*` error stands, while the folder is not inside a git
  repository whose tree is clean (git is the undo; the fix says to commit first), or when nothing
  is a Go project (an already migrated project says so and stops).
- **Afterwards there is nothing to run again and nothing to clean up**: no backup, no state file, no
  markers. The next step the report names is `lfm compile`, then `lfm skills migrate`.
- **`lfm compile` on a Go project** is an error naming `lfm migrate`, and **old config keys** are
  answered with where they went (`build.validation.rules` → `rules`), so an agent that skips the
  command is sent to it.

## 4. The mapping

### 4.1 Structure

- A **Go project** is a folder with `lfm.json` (`schemaVersion` or Go-only keys) and `index.html.tmpl`.
- A project inside another project's folder is not a page: `migrate.nested` (error) names it as a
  stale copy to delete (the shop's `qa/review-project/`).
- **One project** migrates in place: `index.html.tmpl` → `page.html`.
- **Several projects** become a site at `path`: the base URL is their shared origin and longest
  common path; each page goes to the folder its URL path names (`/` → `index/`,
  `/betreiben/barkarte-kalkulieren/` → `betreiben/barkarte-kalkulieren/`); two projects with one URL
  are `migrate.duplicate` (error). A new folder that exists and is not the page's own old folder is
  `migrate.collision` (error).
- **`lfm-root.json`** takes every config value all pages share exactly (by key path, objects key by
  key), so each page's `lfm.json` keeps only what is its own; `url` becomes the base URL there.
- **`AGENTS.md` and `CLAUDE.md`**: lfm init's, once, at the root; the per-page copies go.

### 4.2 Config

| Go | New |
| --- | --- |
| `schemaVersion`, `links`, `build.assets`, `footer: false` | dropped |
| `footer` (the built-in footer) | a `site_footer` component rendered from it, called where Go placed it |
| `build.validation.{rules,budgets,copyBans,copyRequires,copyAllow}` | top-level `rules`, `budgets`, `copyBans`, `copyRequires`, `copyAllow` |
| `data.<k>` and `data/<k>.json` | top-level `<k>`; a name that is an lfm key is `migrate.config` (error) with the rename as the fix |
| `data.commerce.offers.<k>` (`checkoutUrlKey` into `urls`) | `offers.<k>` with `checkout` the URL itself |
| `urls.<k>` | its value written into each template that read it: a page of the site as its path, any other URL as it is |
| `build.browserData` | a `<script type="application/json" id="product-data">` with `{{ page.x \| tojson }}`, where Go put it |
| `jsonld` | kept; its `{{.x}}` strings translated like templates |
| `deliverables.*` | kept, field by field as each deliverable's schema has it |

### 4.3 Templates

A Go template parser and a translator to lfm's Jinja subset (design 5.4), in OCaml, with the dot
resolved statically: every `.` becomes the expression it stands for.

| Go | Jinja |
| --- | --- |
| `{{.a.b}}` at the top | `{{ page.a.b }}` (with `data` and `urls` folded as 4.2 moves them) |
| `{{range .xs}}…{{.y}}…{{end}}` | `{% for x in page.xs %}…{{ x.y }}…{% endfor %}` |
| `{{range $i, $v := .xs}}` | `{% for v in page.xs %}`, `$i` → `loop.index0`; over a map, `\| items` |
| `{{range …}}…{{else}}…{{end}}` | `{% for %}…{% else %}…{% endfor %}` |
| `{{with .x}}…{{.y}}…{{end}}` | `{% if page.x %}…{{ page.x.y }}…{% endif %}` |
| `{{if}}`/`{{else if}}`/`{{else}}` | `{% if %}`/`{% elif %}`/`{% else %}` |
| `{{$x := e}}` | `{% set x = e %}`; reassigned inside a loop and read after it: `migrate.template` |
| `eq a b c`, `ne`, `lt`, `le`, `gt`, `ge` | `a == b or a == c`, `!=`, `<`, `<=`, `>`, `>=` |
| `and`/`or`/`not` | in conditions as they are; printed, `a if a else b` |
| `index x 1 "k"` | `x[1]["k"]`; `slice x 1 3` → `x[1:3]`; `len x` → `x \| length` |
| `printf "%s"`/`"%d"`/`"%v"` | `~` concatenation; any other verb: `migrate.template` |
| `html`, `js`, `urlquery` | dropped: the escaping is contextual (5.5) |
| `add`/`sub`/`mul`/`mod`, `seq n`, `chunk xs n` | `+ - * %`, `range(1, n + 1)`, `xs \| batch(n)` |
| `{{template "p" .}}`, `{{template "p" (dict "a" x)}}` | a component call (4.4) |
| `{{define "p"}}` | a component |
| `{{/* c */}}` | `{# c #}`; text that Jinja would read (`{%`, `{#`) is wrapped in `{% raw %}` |
| `{{style "a.css"}}`, `{{script "a.js"}}` | `@import "./a.css";` in `page.css`, `import "./a.js";` in `page.js` (a component's in its own files), in order |

### 4.4 Partials and components

- Every partial and every `define` is a component, named in snake_case from its file or define name
  (`partials/site/footer.html.tmpl` → `site_footer`).
- **Inputs from the dot.** A partial called with `.` reads fields of the page: each first path
  segment becomes an input, and the call passes `title=page.title`, … A partial called with
  `dict "a" x "b" y` gets `a` and `b`. A partial called with any other value gets one input,
  `item`.
- **One use, one page**: inlined at its call, translated in place; no component.
- **Several uses or several pages**: a component in `_shared/<name>/`. Copies across pages that
  translate to the same text are one component. Copies that differ are kept as `<name>`,
  `<name>_2`, … with `migrate.variant` (warning) naming which pages use which, for the agent to
  unify. A standalone page with a component becomes a site of one (design 1).

### 4.5 Files

- **Kept where they are**: assets, `public/`, `research/`, `concept.md`, `deliverables/` (their
  folders keep their relative paths, so every `src` stays valid).
- **Removed after the proof**: `index.html.tmpl`, `partials/`, `data/`, `output/`, `distribution/`,
  per-page `AGENTS.md`/`CLAUDE.md`, a page's emptied folders; for a site, the old project folders
  once their files have moved.
- **Kept and listed, never touched**: everything else (scripts, QA folders, deploy files, docs). The
  report names them; the skill says what lfm now does of what such scripts did.

### 4.6 Deliverables

`Deliverables.page` (built 2026-12-14): each deliverable still in Go's format, as writes, removals and
config fields, from the page folder alone.

| Go | New |
| --- | --- |
| printable `printable.html.tmpl` (no partials: Go parsed the one file) | `printable.html` by the translator, every define in place; `.Shop` → `printable.seller`; `{{len .Parts}}` → `<span class="part-count">`; a known text's byte `slice` → character offsets; a generator's Go fields snake_cased, the data's JSON keys as written |
| `data-role` (cover, guide, contents, puzzle, key, cut, certificate, extra) | `cut` → `data-cut`, the rest dropped (they named pages for Go's checks only); a role an action writes: `migrate.template` |
| printable `concept.md`: Editions | `papers` (Sizes) and `variants` (each axis, its key snake_cased) in config; its title → `name` when it is not the page's |
| its Look (Body, Headings, Accent) | prepended to `printable.css` as Go's base set them: the faces on `body` and headings, and the variables the printable reads (`--accent`, `--page-width` as `--paper-width`, …) |
| its Buyer, Promise, Contents, Look notes | removed with the file; `migrate.deliverable`: plan the product in the page concept's Deliverables |
| `.Parts` otherwise, `.Promise` | `migrate.template` |
| document, deck `papers: ["a4"]` | `papers: {"<lang>": ["a4"]}` for every language folder |
| deck rules of dashes Go read as slide breaks (`- - -`, `----` after a blank line) | `---`; a Look's `Paragraphs:`, `Line height:`, `Ornament:` dropped (a deck never used them) |
| a folder Go passed over in a document or deck | `migrate.deliverable`: the new lfm reads it as a language |
| every `listing.md`'s `Statement:` | dropped: shops ask in their own forms |
| a listing beside `sell: page` (Go sold on the page and in shops) | `migrate.deliverable`: one way each now; a bundle can be doubled as `bundle-shops` |
| book `listing.md` (Prices, Keywords, Categories, …) | the shop format: Title from the heading, the ebook's first price |
| book `kind`, `formats`, `paper`, `isbn`; no `sell` | removed; `sell: page` written (the new default is shops) |
| book cover from the Imagery row, `fonts/` | `images/cover.<ext>`; `fonts/` removed |
| book concept in Go's sections | `migrate.deliverable`: rewritten by the agent (Book, Change, Spark, Canon, Arc, Voice sample, the eight-column Chapters, ledger) |

Spreadsheets, `workbook.json`, document sources and bundles read as they are.

## 5. Proof

- The new project is compiled in memory by the new lfm, exactly as `lfm compile` would.
- **Rendering is compared with the old `output/`** where the old project has one: both pages'
  `<body>` read as a browser reads them, compared as a sequence of visible text, links (`href`),
  media (`src`, file names without the hash), form controls and landmarks. Differences are
  `migrate.render` (error) at the first differing element, both values in the message. A page whose
  old output is missing or older than its sources is compared against nothing and says so.
- **What the new lfm finds beyond the migration** (rules Go lfm did not have, stricter levels) is
  listed, not blocking: the migration is right when it renders what the old project rendered; meeting
  the new rules is the agent's part.

## 6. Safety

- Nothing is written without `--write`; `--write` needs a clean git tree and a run without errors.
- Writing is staged: every new file goes to a temporary folder beside the project first; only when
  all are written are they moved into place and the old files removed. A failure before the move
  leaves the project as it was; the temporary folder is always removed.
- Files the tool did not make and does not know are never deleted.

## 7. The skill

`lfm skills migrate`: run `lfm migrate`, read the plan, `--write` when it is clean; then `lfm compile`
and work the findings in order: variants, refused constructs, concept and research formats,
intensity, the new rules; compare with `lfm tools shot` before and after where the page matters;
retire the scripts the report lists whose jobs lfm took over (partial sync, sitemap, footer, link
graph, image resizing, gates); commit.

## 8. Rules

`migrate.nested`, `migrate.duplicate`, `migrate.collision`, `migrate.config`, `migrate.template`,
`migrate.render` (errors); `migrate.variant`, `migrate.deliverable` (warnings). Old config keys in an `lfm.json`:
`config.retired` (error) with where each went.

## 9. Order of work

1. The Go template parser and translator, tested construct by construct and on every template of
   horizon and the shop.
2. Planning (projects, site, config, components, files) and the report.
3. Proof and the staged write.
4. `lfm compile` and the schema pointing at `lfm migrate`; the skill.
5. Migrate horizon and the shop (copies) to 0 `migrate.*` errors; an unsupervised Codex trial
   migrating a Go project.
