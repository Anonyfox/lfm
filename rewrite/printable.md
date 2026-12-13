# The printable: spec

Status: built (decided 2026-12-10, done 2026-12-11; `lib/printable`). The first deliverable of design.md
step 7.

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
- **Functions and `batch`, in printables only** (design 6.6). A file named `printable.html` has the
  printable dialect; pages have none of it. Functions are called as in Jinja, positional arguments
  first, then named ones; every argument after the first has a default.
  - `range(stop)`, `range(start, stop, step)`: Jinja's, at most 10,000 numbers. `items | batch(3)`:
    Jinja's filter, rows of three.
  - `calendar("2027-08", months=12, start="monday")` →
    `weekdays`, `months` (`id`, `name`, `short`, `number`, `year`, `rows` of weeks, `days`), `weeks`
    (`id`, `number`, `year`, `days`), `days` (`id`, `date`, `day`, `month`, `year`, `weekday`, `week`,
    `in_range`). Ids to link to: `m2027-08`, `w2027-31` (the ISO week), `d2027-08-01`. Names in en, de,
    fr, es, it, pt, nl, pl.
  - `bingo(items, count, size=5, free=true, seed=1)` → `cards` (`number`, `rows`, the free centre
    `""`), `calls`, `first_win` (the median call that completes a first line in 101 simulated games).
    Unique cards, each item on about as many as any other.
  - `wordsearch(words, size=15, difficulty="medium", seed=1)` → `rows` of cells (`letter`, `hit` for
    the answer key), `words`, `found` (`word`, `row`, `column`, `cells`, `backwards`). Every word reads
    exactly once in all eight directions; German umlauts and ß are spelled out.
  - `sudoku(difficulty="medium", seed=1)` → `puzzle` and `solution` (rows, `0` empty), `clues`. Exactly
    one solution, proven.
  - `maze(width, height, seed=1)` → `width`, `height`, `svg`, `solved`: markup lfm made, printed
    without `safe`. A perfect maze from the top left to the bottom right.
  - Same arguments, same result on every machine, from lfm's own seeded generator (SplitMix64). A call
    repeated in one build (the puzzle page and its answer page) is made once.
  - The checker knows each result's fields, so `sudoku().puzle` is a finding before rendering.
- **Computed numbers, never typed**: an element with `class="page-number"` gets its page's number,
  `class="page-count"` the edition's page count, `class="part-count"` its number of parts,
  `class="page-ref" data-ref="id"` (or `<a class="page-ref" href="#id">`) the page of the element with
  that id. Filled after rendering, per edition.
- **Parts**: `data-part="Temperature"` on a page starts a part; the pages after it belong to it until the
  next. The same name on the next page continues the part, so a loop may mark every page. Parts give the tablet's bookmarks, the listing images and the facts. A page before the first
  part is the front matter.
- **Two page attributes change how lfm treats a page**: `data-cut` (a page to cut out: dashed lines,
  counted in the facts) and `data-bleed` on any element (a background that runs to the paper's edge,
  exempt from the safe margin).
- **Limits** keep a template from hanging the build: `range`, 64 MB of output and 10 s per edition,
  each a positioned error. Arithmetic needs no limit of its own: overflow is already an error.

- **Jinja as written elsewhere**: `~` joins text and numbers (`"Page " ~ n`), and an attribute block
  may follow the tag name directly (`<tr{% if row.band %} class="band"{% endif %}>`). Both hold for
  pages too.

## 5. The build

Every build, in process, no browser, no flags; only changed printables do work.

1. **Render** every edition in parallel. Text outside a top-level `<section>` is an error.
2. **Number** pages, counts and references.
3. **Lay out** each edition with Blitz at its paper size in print media, from the tree an HTML parser
   builds of its bytes (implied elements such as a table's `tbody` included; markup the parser repairs
   is `printable.markup`). Text is measured by its glyphs' ink, not the font's line box. lfm's base CSS makes every
   section exactly one page with the 6.35 mm safe inset as padding (`--safe`).
4. **Check** the pages (section 6).
5. **Write** a PDF per edition with Krilla, painted from the same layout: each page recorded as the
   screen painter paints it and replayed into Krilla. Tagged (text in reading order, headings as
   headings, the rest artifacts), fonts subset and embedded (variable fonts as their instance), title,
   language, author (the seller) and version; every `#id` link a PDF link to its page; bookmarks from
   the parts. Only when no finding is an error.
6. **Prove the file**: hayro renders the written PDF and each page is compared with Blitz's own
   painting of it, in 2 mm blocks, a pixel's shift forgiven (the screen painter hints text):
   `printable.proof` when more than 0.2 % of a page differs. What PDF cannot show (a mask) is found
   here.
7. **Listing images** when it sells in shops (section 7), painted from the pages they show, which
   hayro renders from the written PDF (what the buyer gets) on every core, at the size the images
   draw them and no larger. Page previews are not made on every build: the compile line names the folder the PDFs
   are in, `lfm dev` links them, and `lfm tools shot <pdf> -o pages/` paints every page as a viewer
   shows it, for an agent to look at.
8. **Publish** with the rest of the build, atomically: PDFs and the download page at `path` in the
   output, store packages in the distribution (`distribution/` beside a standalone page,
   `_distribution/` at a site's root; never deployed). `/_dev/` links each download page with its
   PDFs, and each store package's files with its listing images, served at `/_dev/distribution/`.

Papers in mm: a4 210 × 297, letter 215.9 × 279.4, a5 148 × 210, half-letter 139.7 × 215.9, tablet
157.5 × 210 (digital). Files: `<slug>-<edition>.pdf`, the slug folded from the name (ß → ss, ä → ae),
at most 60 characters.

Budget: a 72-page binder in two editions, cold, under 1 s; unchanged, under 50 ms, from memory in
the process that made it (lfm dev, the agent's hook), keyed by the content of every file it is made
from. `dune build @bench` holds it: a generated 73-page binder of tables in two editions, laid out,
checked, printed and proven, 0.55 s cold (2026-12-11). The shop's binders: 72 pages × 2 in 0.8 s,
136 × 2 in 1.6 s, linear in the pages. Sold in shops, its 18 listing images add 0.45 s: 1.0 s for
the bar binder (from 1.55 s, 2026-12-11: previews from the PDF instead of painted again at 2×,
JPEGs through libjpeg-turbo, the editions checked in parallel).

## 6. Checks

All on every build, on every edition, as engine checks on a printed page (design 12, addition 4).
An error stops the publish; a warning is shown. The `printable.*` rules below share their detectors
with the page's rules; the page's own rules that hold on paper (copy, design, content model,
references, `layout.glyphs`) run beside them under their own IDs. A finding comes once per rule,
template line and fix, naming its pages.

Errors: what would print wrong.
- The template or a generator fails; a limit is hit; a data file is not JSON.
- Content outside a page; an edition with no pages.
- Content overflows its page; text, an image, an SVG or a visible border reaches into the 6.35 mm safe
  margin (`data-bleed` exempt).
- An image or font that does not load; a glyph no font of the printable draws.
- A `page-ref` or `#id` link to an id that does not exist (as written or percent-decoded); an id used
  twice, empty or with spaces.
- A link the PDF cannot place. Links to an empty marker open where it stands; every `page-ref` links
  to its page.
- A raster image below 150 dpi at its printed size.
- The concept's Art line plans pictures and no page holds one at least 20 mm on each side
  (`printable.art`).
- Text below 10 pt on paper or 12 pt on the tablet; a line thinner than 0.5 pt or lighter than 35 % grey.
  The floor holds for all text, labels, table headers and footers included (owner, 2026-12-10).
- The written PDF disagrees with the layout: page count, page size, or its rendering.
- The download `path` appears on the sales page, or collides with a page.

Warnings: what would print poorly.
- A raster image between 150 and 300 dpi.
- An ink-saving edition (a variant value containing `ink`) that keeps most of the colour edition's ink.
- More than four cut pages in an edition; editions of one paper with different page counts.
- A word a line breaks inside without a hyphen (`printable.broken-words`): a narrow column with
  `overflow-wrap: anywhere` prints "Thermomet | er". `hyphens: auto` hyphenates in the text's
  language (hypher's patterns) and prints the hyphen, room for it kept on the line.
- Contrast on the painted ground below the WCAG minimum: the backgrounds painted under the text,
  data-bleed panels included, over white paper; on an image or gradient, its worst part, as on pages. Lines are judged on that ground too: a white rule on
  a black cover is a line; a border in its box's own fill is not.
- Listing and channel limits (section 7).
- A typeface or colour the page concept's Type and Palette do not hold (`printable.look`; greys pass).
- A page after the cover leaving over a third of its height empty (`printable.space`).

Planned like the page (design 12, addition 3): the page concept's `Deliverables` section holds the
printable's Spark, Better and struck versions (`concept.deliverables`, an error once there is a
concept).

## 7. Selling

`sell` in the printable's config: `page` (the default) puts the PDFs and the download page in the
output at `path`; `shops` writes the store package to the distribution; `bundle` hands the files and
facts to the bundle. The download page and the packages are OCaml in `lib/deliver` (download page,
path, ZIP, store guides, listing check), shared with every later deliverable; no template language.
Rules: `deliver.path`, `deliver.leak` and `deliver.meta` (errors), `deliver.listing` and
`deliver.shops` (warnings). `deliver.meta` is `Lfm_lang.Leak`, the scan behind `book.meta`, on
what a buyer reads of every product: the listing outside its AI section, a printable's pages, a
workbook's texts. AI named (unless the title makes AI the subject), how it was made, hedges,
invented-people notices and drafting leftovers are errors. The listing has no AI statement, and
no shop's description mentions AI, Etsy's included (the owner's decision); shops ask in their
own forms.

- **Download page**: lfm's built-in template (6.6), `noindex` and `no-referrer`, the files with sizes and
  a line each (paper: print at 100 %; tablet: open read-only to use the links), in en, de, fr, es.
- **Listing images** (when it sells in shops or a bundle): 3000 × 2250 JPEG under 1 MiB, composed from
  the pages as hayro renders them from the written PDF (section 5, step 7): the cover, everything included (up to 12 parts), one per part (up to 19 images), and each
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

- Generators: each guarantee as a property over many seeds (one sudoku solution, unique balanced
  bingo cards, each word once, a perfect maze, ISO weeks and leap years), and each stated result shape
  equal to the shape of a real result. No Go seed parity: no printable in the corpus uses a generator.
- The corpus: the 23 gastrorocket printables, ported to this format in a scratch copy, compile with only
  real findings; their page counts equal Go's PDFs, and their pages are compared with Go's PDFs.
  Done 2026-12-11: each printable rendered by Go lfm itself (a scratch program run with `go build
  -overlay`, nothing written to the Go tree), every edition's body as one branch of the template,
  compiled by the rewrite. Every page count equals Go's in every edition. Each kind of finding was
  checked against Go's PDFs: the engine gaps it showed are closed (table rows and columns, list
  markers' text, default-ignorable characters; hyphenation since 2026-12-11) or named (multi-column
  layout); what
  remains is real (text under 10 pt, a stylesheet that picks the wrong font for Arabic, ink 4.4 mm
  from the edge as in Go's own PDF, words broken without a hyphen).
- Every check: the smallest failing case and the nearest case that must stay quiet.
- Fuzz the template with the printable functions (built: generated templates calling calendar,
  bingo, sudoku, maze, wordsearch and range render the same twice). Budgets in the test names.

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
| `seq`, `chunk`, `dict`, `add`/`sub`/`mul`/`mod` | `range`, `batch`, maps, `+ - * %` | Jinja's own; nothing to learn |
| `$ws.Hit r c`, `$m.SVG 10 true` (methods) | `cell.hit`, `m.solved` (fields) | data, which the checker can verify |
| Go's PCG seeding | lfm's SplitMix64 | no corpus depends on the old puzzles |
| Dead `data-ref` left empty | error | a reference to nothing is a bug |
| Bookmarks only on tablet from headings | tablet bookmarks from parts | parts are what a buyer navigates |
