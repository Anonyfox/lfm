# The printable: spec

Status: decided for building (2026-12-10). The first deliverable of design.md step 7.

The aim is the ideal printable, not Go parity: everything a buyer gets from Go lfm 0.2.11's printables
they get here, better; anything Go needed only because of how it was built goes. The surface stays as
small as it can: one template, its CSS, optional data, a listing, a few config keys. Everything else is
derived from the pages and proven by the build. (Go inventory: `internal/printable/`,
`internal/compile/printable.go`, `internal/release/printer.go`, `internal/deliver/`.)

## 1. What a printable is

A product of fixed-size pages: planners, trackers, binders of forms and checklists, party games, puzzle
packs, worksheets. The buyer downloads PDFs and prints them, or writes on the tablet edition in a note
app. One HTML template renders every page of every edition; an edition is a paper size times the
printable's variants (A4 in colour, A4 ink-saving).

## 2. Files

`deliverables/printable/` in a page folder:

| File | Holds |
| --- | --- |
| `printable.html` | The pages: a Jinja template (C7) of body content; lfm writes the document around it. Every top-level `<section>` is one page. |
| `printable.css` | Its styles, fonts (`@font-face`) included. Optional. |
| `data/*.json` | Data too large for `lfm.json`, each file as `data.<name>`. Optional. |
| `listing.md` | The shop listing, when it sells in shops (section 7). |

Images and fonts sit anywhere inside the folder; a relative path resolves from the file it is written
in (5.4). Components come from the site's `_shared/`, as for every template (design: no second mechanism
for page-local components).

Gone, compared with Go: the printable's own `concept.md` (Buyer, Promise, Contents, Editions, Look). The
page's `concept.md` is the one brief. The parts and their page counts are read from the pages, so they
can never disagree with a plan; the look is the CSS; the editions are config.

## 3. Configuration

`deliverables.printable` in `lfm.json`:

| Key | Default | Meaning |
| --- | --- | --- |
| `papers` | `["letter"]` for `en-US` and `en-CA`, else `["a4"]` | Paper sizes, in order: `a4`, `letter`, `a5`, `half-letter`, `tablet`. |
| `variants` | none | Named axes, each a list: `{"ink": ["color", "ink-saver"]}`. |
| `version` | none | Shown on the cover if the template prints it, and on the download page. |
| `sell`, `path`, `offer` | as every deliverable (6.6 Selling) | `page` needs a `path` (16+ characters; a fresh one is printed in the fix). |

The printable's name is the page's `title` unless `name` is set. Its language is the page's.

## 4. The template

Jinja (C7). What it sees:

| Name | Value |
| --- | --- |
| `edition` | `key` (`a4-color`), `label` (`A4 · color`), `paper` (`key`, `label`, `width`, `height` in mm, `digital`), and each axis by name: `edition.ink` |
| `printable` | `name`, `version`, `seller` |
| `data` | `data/*.json` by file name |
| `page`, `site` | as for any template of the page |

- `<html>` carries the paper key and every variant value as classes (`a4 ink-saver`), so most variants
  are plain CSS: `.ink-saver { --band: transparent }`. The template tests an axis only when the content
  differs: `{% if edition.start == "sunday" %}`.
- **Functions, in printables only** (design 6.6): `range(n)` up to 10,000; integer arithmetic within
  ±100,000; `chunk(list, n)`; five seeded generators: `calendar(from, start, months)`, `bingo(items,
  count, size, free, seed)`, `wordsearch(words, size, difficulty, seed)`, `sudoku(difficulty, seed)`,
  `maze(width, height, seed)`. Each keeps Go's guarantees (one sudoku solution, unique balanced bingo
  cards, every word found exactly once, a perfect maze) and its fields. A maze's SVG is a value lfm made,
  so it prints without `safe`. Same arguments, same result on every machine.
- **Computed numbers, never typed**: an element with `class="page-number"` gets its page's number,
  `class="page-count"` the edition's page count, `class="page-ref" data-ref="id"` the page of the element
  with that id. Filled after rendering, per edition.
- **Parts**: `data-part="Temperature"` on a page starts a part; the pages after it belong to it until the
  next. Parts give the tablet's bookmarks, the listing images and the facts. A page before the first
  part is the front matter.
- **Two page attributes change how lfm treats a page**: `data-cut` (a page to cut out: dashed lines,
  counted in the facts) and `data-bleed` on any element (a background that runs to the paper's edge,
  exempt from the safe margin).
- **Limits** keep a template from hanging the build: range, arithmetic, 64 MB of output and 10 s per
  edition, each a positioned error.

## 5. The build

Every build, in process, no browser, no flags; only changed printables do work.

1. **Render** every edition in parallel. Text outside a top-level `<section>` is an error.
2. **Number** pages, counts and references.
3. **Lay out** each edition with Blitz at its paper size in print media. lfm's base CSS makes every
   section exactly one page with the 6.35 mm safe inset as padding (`--safe`).
4. **Check** the pages (section 6).
5. **Write** a PDF per edition with Krilla, painted from the same layout: tagged, fonts subset and
   embedded, title, language, author (the seller) and version; every `#id` link a PDF link; the tablet
   edition also gets bookmarks from its parts.
6. **Prove the file**: hayro renders the written PDF and it is compared with the layout's paint, page by
   page, so the file shows what was checked.
7. **Images**: every page as a preview in `lfm dev`; listing images (section 7).
8. **Publish** with the rest of the build, atomically: PDFs and the download page at `path` in the
   output, store packages in the distribution.

Papers in mm: a4 210 × 297, letter 215.9 × 279.4, a5 148 × 210, half-letter 139.7 × 215.9, tablet
157.5 × 210 (digital). Files: `<slug>-<edition>.pdf`, the slug folded from the name (ß → ss, ä → ae),
at most 60 characters.

Budget: a 72-page binder in two editions, cold, under 1 s; unchanged, under 50 ms.

## 6. Checks

All under `printable.*`, all on every build. An error stops the publish; a warning is shown.

Errors: what would print wrong.
- The template or a generator fails; a limit is hit; a data file is not JSON.
- Content outside a page; an edition with no pages.
- Content overflows its page; text, an image, an SVG or a visible border reaches into the 6.35 mm safe
  margin (`data-bleed` exempt).
- An image or font that does not load; a glyph no font of the printable draws.
- A `page-ref` or `#id` link to an id that does not exist; an id used twice.
- A raster image below 150 dpi at its printed size.
- Text below 10 pt on paper or 12 pt on the tablet; a line thinner than 0.5 pt or lighter than 35 % grey.
- The written PDF disagrees with the layout: page count, page size, or its rendering.
- The download `path` appears on the sales page, or collides with a page.

Warnings: what would print poorly.
- A raster image between 150 and 300 dpi.
- An ink-saving edition (a variant value containing `ink`) that keeps most of the colour edition's ink.
- More than four cut pages in an edition; editions of one paper with different page counts.
- Contrast on the painted ground below the WCAG minimum (as `layout.contrast`, on paper).
- Listing and channel limits (section 7).

## 7. Selling

- **Download page**: lfm's built-in template (6.6), `noindex` and `no-referrer`, the files with sizes and
  a line each (paper: print at 100 %; tablet: open read-only to use the links), in en, de, fr, es.
- **Listing images** (when it sells in shops or a bundle): 3000 × 2250 JPEG under 1 MiB, painted from
  the layout: the cover, everything included (up to 12 parts), one per part (up to 19 images), and each
  paper's cover at true scale.
- **`listing.md`**: title (≤ 140 characters), description (≥ 200, no links or emails), up to 13 tags of ≤ 20
  characters, price (matches the offer), and how AI was used.
- **Distribution** (sell `shops`): the PDFs, the images, a guide per store (Etsy, Gumroad, Payhip,
  Ko-fi) with the facts, a README, and a ZIP per paper when there are more than five PDFs (Etsy's
  limit). Channel limits: 20 MiB a file, no external links for Etsy.
- **Facts the build proves**, for the guides and the sales page: pages per file, papers, variants, parts
  with their pages, internal links checked, pages to cut.
- **Bundle**: the printable hands its files, facts, images and cover to its bundle.

## 8. Tests

- Generators: Go's outputs for fixed seeds as golden files (the puzzles carry over unchanged), and the
  guarantees as properties over many seeds.
- The corpus: the 23 gastrorocket printables, ported to this format in a scratch copy, compile with only
  real findings; their page counts equal Go's PDFs, and their pages are compared with Go's PDFs.
- Every check: the smallest failing case and the nearest case that must stay quiet.
- Fuzz the template with the printable functions. Budgets in the test names.

## 9. Building order

1. Config, template context, functions and generators.
2. Render, number, and the checks that need no layout.
3. Layout in print media and the layout checks.
4. PDFs with Krilla, and hayro's proof.
5. Previews and listing images.
6. Download page, delivery, distribution, bundle hand-off.
7. The `lfm-printable` skill, rewritten against what the build proves.
8. The corpus, budgets.

## 10. What changed from Go, and why

| Go | Here | Why |
| --- | --- | --- |
| `printable.html.tmpl`, Go templates, `{{define}}` | `printable.html`, Jinja, components | one template language; one reuse mechanism |
| A printable `concept.md` with Contents, Editions, Look | none; the page's concept is the brief | parts and pages are read from the pages, so plan and product cannot drift |
| `.Edition.Is "x"` (any axis) | `edition.ink == "x"`, classes on `<html>` | names the axis; most variants become CSS |
| `<section class="page" data-role=…>` with eight roles | a top-level `<section>`, `data-part`, `data-cut`, `data-bleed` | only what changes behaviour |
| PDFs with `--release`, layout checks with `--validate`, Chrome | every build, in process | nothing ships unchecked |
| Advice: 300 dpi, 10 pt, 0.5 pt lines | checked | the skill's rules are the build's |
| Dead `data-ref` left empty | error | a reference to nothing is a bug |
| Bookmarks only on tablet from headings | tablet bookmarks from parts | parts are what a buyer navigates |
