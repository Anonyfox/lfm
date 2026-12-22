# lfm migrate: spec

Status: designed and built 2026-12-14, step 9. The owner's brief: a one-time migration of Go lfm projects, single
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
lfm skills migrate           the agent's part (printed when a Go project is found, never installed:
                             in a project it would outlive the one job it is for)
```

- **`path`** is a Go page or a folder holding Go pages (default `.`). One host is one site; projects of
  several hosts under one path are an error that names each host's folders.
- **Without `--write` nothing is written.** The report is the plan: each page old folder → new folder,
  each component and the pages calling it, each config key moved, each file removed, each file kept
  because it is not lfm's, and the findings. An agent reads it before writing; a person can too.
- **`--write` refuses** while any `migrate.*` error stands, while the folder is not inside a git
  repository whose tree is clean (git is the undo; the fix says to commit first; untracked Go build
  output and caches, `output/`, `distribution/`, `.lfm/`, do not count), or when nothing is a Go
  project (an already migrated project says so and stops). A refusal is `migrate.write`.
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
- **Several projects** become a site: at their deepest common folder when it holds nothing else,
  else in a folder of its own beside what it holds (`site/`, `web/`, `www/`, the first that is free;
  a site's folders hold only pages). The base URL is their shared origin and longest common path; each page goes to the folder its URL path names (`/` → `index/`,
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
| `footer` (the built-in footer) | Go's markup and `footer.css` rendered from it, without the credit lines Go locked in (none at all when they were all it held): the `fox_footer` component in a site, written into a standalone page, where Go placed it |
| `build.validation.{rules,budgets,copyBans,copyRequires,copyAllow}` | top-level `rules`, `budgets`, `copyBans`, `copyRequires`, `copyAllow` |
| `data.<k>` and `data/<k>.json` | top-level `<k>`; a name that is an lfm key (or `externalLinks`) gets a free name with `Data` (`offersData`), and every template read follows it |
| `data.commerce.offers.<k>` (`checkoutUrlKey` into `urls`) | `offers.<k>` with `checkout` the URL itself |
| `urls.<k>` | a URL on the site written into each template that read it as its path; any other in `externalLinks.<k>`, printed from there (lfm prints external links only from config, `links.declared`) |
| `build.browserData` | a `<script type="application/json" id="product-data">{{ {"data": {…}} }}</script>` before `</body>` (values in a script are JSON already) |
| a map a template ranges over | its keys written in sorted order: Go walked maps by sorted key, lfm walks them as written |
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
| `{{if}}` inside an attribute's value | an inline value, `{{ "a" if c else "b" }}`; a loop there or among attributes: `migrate.template` |
| a loop whose body leaves `<option>`, `<li>`, `<tr>`, … open (HTML ends them) | the end tags written, as lfm's blocks hold whole elements |
| a field read from a literal `dict`, an `if` on a literal | folded: the value, or nothing for a missing key; the branch taken |
| `{{if .x}}` where some items a loop walks lack `x` | `{% if (x is defined) and x %}` |
| a value that is a boolean in every item | `{{ "true" if x else "false" }}`, as Go printed it |
| `.data.commerce.offers` | `page.offers` |
| `or a b` / `and a b` where a value is wanted | `a if a else b` / `b if a else a`, what Go returns; in conditions as they are |
| `$p := …` set to the item at the end of a round (`{{$p = $w}}`), read in the next | `init if pos == 0 else list[pos - 1]…`; after the loop, the last item's value |
| `printf "%02d"` | `("0" ~ x)[-2:] if (("" ~ x) \| length < 2) else x` |
| `{{if c}}<span>{{else}}<a>{{end}}…{{if c}}</span>{{else}}</a>{{end}}` (else or not) | one block, what lies between written into each branch |
| `{{range xs}}{{if and (eq .k X) …}}attr{{end}}{{end}}` inside a tag | `{% if xs \| selectattr("k", "eq", X) … \| length > 0 %}`, the first match for the item |
| `{{$x := .}}` (the item, the page, the edition) | the same expression, no copy |
| `{{with .data}}` | the body reads the page |
| a field some items, rows (by a computed key) or pages lack | conditions ask `is defined` at each level; reads are `x if x is defined else ""`; a value null everywhere prints nothing |
| a component input the calling page lacks | that page has the partial written in |
| an offer's own fields (`displayPrice`, `summary`) | `offerDetails.<offer>.<field>`, read there |
| a missing `urls` key | `none` (false in a condition), as Go read it |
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
- **One page**: inlined at its call, translated in place; no component.
- **Several pages**: a component in `_shared/<name>/` when their translations read the same. A URL
  a partial reads is an input (`<key>_url`), so pages whose URLs differ share it. Copies that differ:
  the version most pages share (two or more) is the component, and each page whose copy differs
  has it written in; `migrate.variant` (warning) names those pages when the partial is a site's
  (most pages call it). Settled in rounds, as inlining an inner partial changes the outer's text.
- **Every translation passes lfm's own template structure check** at plan time; what does not is
  `migrate.template` at the Go template, with the spot quoted.

### 4.5 Files

- **lfm's, moved with a page or left in place**: assets, `public/`, `research/`, `concept.md`,
  `deliverables/`, `images/`, `fonts/`, `media/`, and whatever the page's markup and styles name
  (their relative paths kept, so every `src` stays valid).
- **Removed after the proof**: `index.html.tmpl`, `partials/`, `data/`, `output/`, `distribution/`,
  `.lfm/`, per-page `AGENTS.md`/`CLAUDE.md`, Go lfm's skill copies (`.claude/skills/lfm-*`,
  `.agents/skills/lfm-*`), a moved page's old `lfm.json`, and every folder these removals and the
  moves leave empty.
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
| book `kind`, `formats`, `paper`, `isbn`; no `sell` | removed (`migrate.deliverable` names the kind and any ISBN); `sell: page` written (the new default is shops) |
| `data-design-reason` | `data-reason` |
| `.gitignore` | the folders lfm makes, added where missing |
| book cover from the Imagery row, `fonts/` | `images/cover.<ext>`; `fonts/` removed |
| book concept in Go's sections | `migrate.deliverable`: rewritten by the agent (Book, Change, Spark, Canon, Arc, Voice sample, the eight-column Chapters, ledger) |

Spreadsheets, `workbook.json`, document sources and bundles read as they are.

## 5. Proof

- The new project is compiled in memory by the new lfm, exactly as `lfm compile` would, from a
  temporary folder holding lfm's files only (hard links), always removed. While errors in where
  pages go stand (`nested`, `duplicate`, `collision`) there is no tree to build, and the report says
  so.
- **Rendering is compared with the old `output/`** where the old project has one: both pages'
  `<body>` read as a browser reads them, compared as a sequence of visible text, links (`href`, the
  origin stripped), media (by stem: lfm's width and hash suffixes and Go's widths dropped; a
  `data:` image lfm inlined stands for any), form controls and landmarks. Go's built-in footer is left
  out on both sides: it is lfm's, made from config, and older outputs lack it. Differences are
  `migrate.render` (error) at the first differing element, both values in the message. A page whose
  old output is missing or older than its sources is compared against nothing and says so.
- **The build's own errors that a migration can cause** (`template.*`, `component.*`, `config.*`,
  `site.*`, `page.*`) are `migrate.render` at the file they will be in; a page whose Go project
  already has an error reported is not reported twice.
- **What the new lfm finds beyond the migration** (rules Go lfm did not have, stricter levels) is
  left to `lfm compile`, not blocking: the migration is right when it renders what the old project rendered; meeting
  the new rules is the agent's part.

## 6. Safety

- Nothing is written without `--write`; `--write` needs a clean git tree and a run without errors.
- Writing is staged: every new file goes to a temporary folder beside the project first; only when
  all are written are they moved into place and the old files removed. A failure before the move
  leaves the project as it was; the temporary folder is always removed.
- Files the tool did not make and does not know are never deleted.

## 7. The skill

`lfm skills migrate` (`lib/skills/files/migrate/SKILL.md`): start from a commit; plan; fix what the
plan names in the Go sources (a table per rule, the rewrites for each `migrate.template` case, and
what to do with a stale old output); `--write`; `lfm compile`; then settle the kept files (scripts
that named Go paths), variants and deliverable decisions, and install this lfm's skills.

## 8. Rules

`migrate.nested`, `migrate.duplicate`, `migrate.collision`, `migrate.config`, `migrate.template`,
`migrate.render`, `migrate.write` (errors); `migrate.variant`, `migrate.deliverable` (warnings). Old config keys in an `lfm.json`:
`config.retired` (error) with where each went.

## 9. Order of work

1. The Go template parser and translator, tested construct by construct and on every template of
   horizon and the shop.
2. Planning (projects, site, config, components, files) and the report.
3. Proof and the staged write.
4. `lfm compile` and the schema pointing at `lfm migrate`; the skill.
5. Migrate horizon and the shop (copies) to 0 `migrate.*` errors; an unsupervised Codex trial
   migrating a Go project.

## 10. Record (2026-12-14)

Built as planned: `lib/migrate/{gotmpl,translate,config,footer,deliverables,plan,run}.ml`,
`lfm migrate [path] [--write]`, `lfm skills migrate`. Run on copies of the two real Go repositories:

| | horizon | shop |
| --- | --- | --- |
| pages | 22, a site moved to `web/` (the repository holds other things), 1,183 files moved | 24, a site in place at `pages/` |
| shared components | 6 (`site_header` shared by 21; `site_footer` hard-codes `aria-current` per page, so each keeps its copy: a variant warning) | 4 |
| compared with old output | 20 of 22, all the same (2 have no current output) | 23 of 24, all the same |
| errors left for the agent | 2 Go spots: a range inside `for=`, a `</tbody><tbody>` inside an `if` (rewritten in a minute, one data value and two `slice` ranges) | 4 stale `qa/` copies (deleted); the index page's 5 spots: `$pick`/`$ab` changed in loops, ranges inside `srcset=` and `data-formats=` |
| after `--write` | `lfm compile web` builds all 22 pages, Lighthouse 100 / 96 / 100 / 100; what it reports is the new rules on the author's content (178 `links.fragments` for the deliberate `/#anfrage?…` deeplinks, copy, JSON-LD identity, budgets) | not written: the index page waits on its 5 spots |
| time | plan and proof about 7 s, write 8 s | plan and proof about 16 s with every deliverable |

Old page folders keep only the author's files (notes, QA, brand sources); `.git` is never listed.

**More production projects** (2026-12-14, on the owner's request): anonyfox.com (on disk), and from
the FoxGrokBots backups the mice site (`mice/site-lfm`) and cosmolytic-studio (`lfm/`), fetched as
sparse clones of those folders only.

| | anonyfox.com | mice | cosmolytic-studio |
| --- | --- | --- | --- |
| shape | 135 pages with hub pages (`/blog/` and `/blog/x/`), `_`-prefixed Go folders, test fixtures and `.build` copies of pages | 107 pages; a page-less `lfm.json` of defaults; partials and `foot` made by its own `tools/lfm-site.py sync`, not in the backup | 25 pages on three hosts (stars, sterne, sterren), one folder |
| what the tool learned | hubs to `<group>/index/`; the site's URL style and links in it; skip hidden, build and fixture folders; templates from `partials/` only; `and`/`or` as values; previous-item variables; `%02d`; conditional elements; `with .data`; computed-key lookups and their guards (an lfm checker gap, fixed) | page-less config removed; inputs a page lacks; fields some items lack; missing urls | hosts listed per folder; `offerDetails`; find-in-list in a tag; aliases; acronym fields (`ID`, `IsoDate`); null-only fields; `webcal:` and `sms:` links (an lfm gap, fixed) |
| agent's part | the `/_kit/` URL, a style loop, a close outside its `with` (three commits) | 4 spots: two hand-built JSON scripts, a loop in an attribute, a list split by an image | `git mv` by host; its checkout links are `{{…PLINK}}` placeholders a script filled: the real links go in `offers.<name>.checkout` |
| result | written; all 135 pages compile, 133 compared and identical; 82 errors left, all the new rules on the content (design, copy, intensity, two CSS urls, one literal external link) | every page builds in the proof once its sync output is on disk, as in its working tree (the backup lacks it; the old output too) | each host's site builds once the checkout links are in the config |


**Codex trial** (gpt-6.3-astra, unsupervised, a copy of the shop, a three-line brief): it ran the
plan, deleted the stale `qa/` copies, rewrote the index page's Go spots, wrote the migration and
ended with `lfm compile` building all 24 pages and 85 deliverables; what compile reports is the new
rules on the shop's content. It found three lfm defects, fixed the same day: `design.sections`
crashed on a heading the badge pattern reads ("Neu im Team?"); Go lfm's skill copies at the
repository root stayed; the advice for a product sold both ways offered a one-product bundle,
which lfm refuses. A page whose Go template the agent fixed has an old output older than it, so
it is not compared: inherent, and the report says which pages were not.

**Workarounds are retired, not ported** (owner, 2026-12-14). What made these projects hard was
scripts the bot wrote around Go lfm: syncing partials into every page, merging a defaults
`lfm.json`, generating header and footer from link registries, filling checkout placeholders,
resizing images, compiling page by page. The new lfm does each natively (`_shared/`,
`lfm-root.json`, `site.pages` and `page.path`, `offers.checkout`, image encoding, one `_output/`),
so lfm migrate reads the project as it is on disk and translates what is there, and the skill tells
the agent to retire those scripts. Nothing in the migrator imitates a script: a partial is read from
the page's `partials/` as Go read it; a page-less defaults `lfm.json` is removed because
`lfm-root.json` takes its place.

