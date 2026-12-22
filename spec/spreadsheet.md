# The spreadsheet: spec

Status: designed and built 2026-12-13. Step 7 of design.md's order of work, after the printable and the book.
Inputs: Go lfm's `internal/spreadsheet` and `internal/formula` (about 5,000 lines, surveyed whole), the
spike's Formualizer run settled cell by cell, and buyer research (section 2). design.md 6.6 decided the
shape: `workbook.json` stays the input, Office files get our own writer and four verification layers.

## 1. What a spreadsheet is

A template a buyer fills in: a budget, bookkeeping, a pricing calculator, a tracker. It sells as `.xlsx`
files (Excel, and Google Sheets and Numbers by import) and a Google Sheets copy link, through the page's
own checkout, Etsy, Gumroad, Payhip and Ko-fi.

What the buyer pays for, in order:

1. **It computes right, everywhere.** No `#NAME?`, `#REF!` or `#DIV/0!` in any app the listing names,
   blank or filled, and no repair prompt when Excel opens it.
2. **It survives use.** Rows can be added, categories renamed, inputs typed wrong, without the totals
   breaking.
3. **It does one job well.** A paycheck budget, an Etsy seller's profit, a menu's prices; not "a budget
   spreadsheet". It opens on a short start tab and a filled example shows what it does.

The agent writes `workbook.json`; lfm computes every formula on every build, writes the files, proves them
with a second engine, renders the listing images from the real cells, and packages the stores.

## 2. What this rests on

- **Go lfm** (surveyed 2026-12-13): `workbook.json` with editions (language × currency), four sheet kinds
  (guide, form, table, report), named cells and `[placeholders]`, 67 functions every app computes alike,
  datasets for the filled example and `expect` values, nine rules. Proven in production on 11 workbooks
  for gastrorocket-shop (84 to 3,126 formulas each).
- **The second engine agrees.** Formualizer recalculated all 22 of those files (mean 20 ms, worst 32 ms).
  The 27 "differing" cached values are all `PMT` and the cells reading it, apart in the 13th to 14th
  significant digit: floating point, not semantics. Compared at a relative 1e-12, every file agrees. One
  real defect: every sheet declares `<dimension ref="A1">`, which Formualizer refuses.
- **Buyer research** (2026-12-13; Etsy and Reddit refuse automated reading, so complaints come from indexed
  review snippets and seller guides, a sample and not a tally; compatibility facts come from Google,
  Microsoft, Apple and LibreOffice documentation):
  - Budgets lead (paycheck budgets, debt payoff, sinking funds, net worth), then small-business
    bookkeeping, calculators (mortgage, pricing, profit), planners and trackers. Specific jobs beat generic
    ones. Prices: $3–8 entry items, $12–29 focused tools, $29–75 professional niches; bundles at 60–70 %.
  - Complaints and refunds: formulas "broke" moving between Sheets and Excel; errors before anything is
    typed; text in number cells zeroing totals; typing over formulas; rows that cannot be added or whose
    deletion loses totals; password-locked sheets; "too complicated"; dates that only work in English
    format; old Excel showing `#NAME?`; links that do not work; macro warnings.
  - Compatibility: Excel 2016/2019 lack XLOOKUP, FILTER, UNIQUE, SORT, SEQUENCE, LET; Numbers drops data
    validation and sparklines; Sheets has no icon sets or data bars; validation lists over 255 characters,
    escaped quotes and shared validation sources trigger Excel's repair prompt; Excel tables and structured
    references do not travel; Sheets opens encrypted files read-only.
  - Delivery: buyers cannot download in the Etsy app (about 46 % of Etsy's sales); Sheets copy links
    (`/copy`) from a Viewer-shared master; Etsy takes 5 files of 20 MB.
  - Etsy's rules from 2026-10-22: AI-made items disclosed and "Designed by a seller"; bot-made listings
    and AI-generated "functional guides" banned; previews must show the real item, one photo unedited.

## 3. Files

```
deliverables/spreadsheet/
  concept.md      buyer, promise, the tabs and their jobs, look (accent)
  workbook.json   editions, words, sheets, datasets, expect
  listing.md      the shared shop listing (deliver/shop_listing)
  listing.de.md   the listing of each other edition language (section 12)
```

`lfm.json`'s `deliverables.spreadsheet`: `sell`, `path`, `offer`, `language`, `version`, `sheets` (edition
key or `<key>-example` → Google Sheets URL), as in Go.

### 3.1 workbook.json

Go's schema, kept whole (Go survey §1), with these changes:

- **Locales.** Editions stay language × currency. Currencies grow from six to the ones buyers in lfm's
  eight languages pay in where they have their own currency: USD, EUR, GBP, CHF, CAD, AUD, plus PLN
  (Polish), BRL (Portuguese in Brazil) and MXN (Spanish in Mexico). Each has one
  money format with its symbol pinned by locale tag, zero shown as a dash. Dates: one table for the file,
  the preview and the images (Go had two that disagreed).
- **`check` type** in Go's comments never existed: not ported.
- **Tables state their headroom.** `rows` stays; a table's formulas are written on every row up front, so
  a buyer types into prepared rows and never has to copy a formula. Aggregates over a table column must
  cover all its rows (checked, 6.3).
- Everything else as Go: guide, form, table and report sheets; named cells; `[sheet.col]`, `[.col]`,
  `[name]`, `[@word]` placeholders; highlights; charts (pie, doughnut, column, bar, line); datasets;
  `expect` within 0.005.

## 4. The formula language

The 67 functions Go allows, unchanged: every one computes the same in Excel 2016+, Microsoft 365, Excel for
the web, Google Sheets, LibreOffice and Numbers. Anything else is refused with Go's hint (INDEX/MATCH for
XLOOKUP, SUMPRODUCT or SUMIFS for FILTER, cell formats for TEXT). No dynamic arrays, no LET/LAMBDA, no
TEXT, no structured references, no macros. A formula whose result is a list is an error.

The evaluator is ported, and fixed where Go differs from Excel. Each fix is pinned by a fixture whose
expected value is recorded from Excel, the reference every buyer's app follows:

- MIN, MAX, AVERAGE (and the other aggregates) skip blanks and text in references, including a single
  cell passed alone: `MAX(A1,B1)` with A1 empty and B1 −5 is −5 (Go: 0).
- A formula landing on an empty cell (`=A1`, INDEX on an empty cell) is 0, cached as a number (Go: empty
  text).
- `IF(TRUE,)` is 0; `INDEX(a,0)` takes the whole row or column; ROUND, ROUNDUP and ROUNDDOWN without
  Go's epsilon fudges, matching Excel's results on the fixtures.
- Kept from Go: TODAY evaluated at `today` and volatile (excluded from the second opinion), cycles named
  once, the 2^20-cell and 32,767-character limits from fuzzing, the folded-text index for the *IFS
  functions, `_xlfn.` on MAXIFS, MINIFS, IFS, IFNA, ISOWEEKNUM and DAYS, `;` refused with a hint.
- Found while porting (2026-12-13), also fixed toward Excel: AND and OR skip text and blanks in
  references and are `#VALUE!` with no logical value left; COUNT counts numeric text and logicals given
  directly; TRIM removes spaces only; MATCH's exact mode takes wildcards, not criteria operators
  (`"=x"` is the text `=x`); UPPER keeps ß; a date after 9999 or a serial below 0 is `#NUM!`; a
  formula holds at most 8,192 characters; a range stays on one sheet (`A1:Other!B2` is refused).
- ROUND works on the shortest decimal that reads back as the double (2.675, not
  2.67499999999999982…), then rounds that decimal half away from zero. A residue of arithmetic
  whose shortest form needs more than 15 significant digits (227.5 computed as
  227.49999999999997) is rounded at the 15 digits it shows, as Excel, LibreOffice and Formualizer
  do: the second opinion found it on a shop workbook (2026-12-13), whose expected values were right.

Built 2026-12-13 as `lib/spreadsheet` (`Value`, `Decimal`, `Serial`, `Wildcard`, `Fn`, `Ast`,
`Parse`, `Print`, `Criteria`, `Eval`, `Book`); `bench/sheet_loop.exe` measures 3,000 formulas.

## 5. The writer

Our own, in OCaml (design.md 6.6): no excelize, so nothing is out of schema order to repair afterwards.

- Parts: content types, workbook, sheets, shared strings, styles, theme, comments with their VML,
  drawings and charts, defined names, core and app properties. Written in schema order by construction.
- Every sheet's `<dimension>` is its true used range.
- Every formula carries its cached value with its type: a number with no `t`, `b`, `e`, or `str` for
  text; an empty result is the number 0. `fullCalcOnLoad` stays, so apps recompute on open.
- Styles from Go's set (title, heading, label, input, output, note, total, ruled), Arial 10, the concept's
  accent; money and date formats per edition (3.1); percent built in.
- Validation: dropdowns from a list or a range, warning style (buyers may type their own category), the
  note as input prompt. A list longer than 255 characters is written as a range on a hidden list sheet,
  never inline. Every number, money, percent and date input refuses anything else (decimal or date
  validation, error style stop, "Enter a number." / "Enter a date." in the edition's language, one
  table in `Locale.refusal` for en, de, fr, es, it, nl, pt and pl): text typed there is the
  complaint "text in number cells zeroing totals" (section 2), prevented where it happens. Inputs
  that take the same share one validation (a table column is one range over its data rows; form
  cells join one space-separated `sqref`), so a sheet holds a handful, far below Excel's limits.
- Conditional formats: value and formula rules, never an empty formula, printed relative to the range's
  first cell without `=` (Go's repair-prompt lesson); colour fills only (no icon sets or data bars).
- Charts: pie, single-ring doughnut, column, bar, line, series in schema order.
- Page setup per edition (Letter for USD and CAD, A4 otherwise), fit to width, landscape over 110
  characters of width, print titles and a print area that grows with the data.
- No password and no locking: buyers resent locks, Sheets and Numbers ignore or break them, and the
  formulas they could type over are protected by design instead (section 6.3: inputs and outputs are
  visibly different, outputs sit apart from where buyers type).
- Deterministic: fixed zip time, created date from `today`, sorted content types, names and styles,
  stable style ids. Same input, same bytes.
- Files: `<slug>-<edition>.xlsx` (blank) and `<slug>-<edition>-example.xlsx` (filled from the `example`
  dataset), the slug from the edition's own name (section 12).

### 5.1 Built (2026-12-13)

`lib/spreadsheet`: `Workbook` (workbook.json read with positions, Go's validation and messages),
`Locale` (money and date formats, paper), `Layout` (Go's placement, names and placeholders),
`Fill` (datasets, the book, `expect`), `Xml` (escaping, and a strict reader for the checks), `Xlsx`
(the writer), `Package` (6.2), `Use` (6.3), `Verify` (6.4 and 6.5 over the native engines), `Plan`
(concept.md), `Spreadsheet_rules`, and `Deliverable`, which compile calls for every page with a
`deliverables/spreadsheet` folder.

- **Changed from Go.** Nine currencies (3.1); one date table by language and currency
  (`Locale.date_format`, with `show_date` for the preview); a column wider than Excel's 255
  characters and an input note over the 255 characters of Excel's input prompt are workbook
  findings at their JSON path, not a build error; sheet names may not start or end with an
  apostrophe; series names are written as values (`<c:tx><c:v>`), not as a formula of the title;
  charts carry their category and value caches; charts are anchored at their cell with their size
  (`oneCellAnchor`); dropdown lists with a comma or a quote in a choice, or over 255 characters, go
  to a hidden `Lists` sheet; a text cell keeps its outer spaces only when it has them; highlight
  formats are four fixed differential formats, one per style.
- **The written files**: true dimension, typed cached values (blank as 0), `fullCalcOnLoad`,
  print titles and the growing print area per table, Letter or A4, footers, frozen header rows,
  input prompts, warning-style dropdowns, comments with their VML, no protection. Same input,
  same bytes (tested); the budget's 92 parts are pinned in `testdata/golden/spreadsheet-budget.txt`
  (`LFM_UPDATE_GOLDEN=1` rewrites it). Every part is deflated (`Lfm_native.Deflate`, design.md
  10's ZIP row), so files are Go's size: the budget 155 KB for four files (stored 1.3 MB, Go
  150 KB), the 3,126-formula workbook 156 KB for two (stored 1.5 MB).
- **Deflate level** (`bench/zip_levels.exe`, 2026-12-13, M-series, median, the whole archive
  written): level 1, 6 and 9 on a budget file 59 / 38 / 39 KB in 0.5 / 1.3 / 5.8 ms; on the
  3,126-formula workbook 125 / 76 / 73 KB in 0.5 / 1.1 / 2.7 ms; on the bench's 60,000-word EPUB
  22 / 17 / 16 KB (stored 354 KB) in 0.2 / 0.2 / 0.3 ms; on a printable's two PDFs 880 / 784 /
  769 KB (stored 1,577 KB) in 3.3 / 6.7 / 12.3 ms. Level 6: a third smaller than 1 for a
  millisecond, where 9 costs two to five times as much for at most 4 % (and is larger on the
  budget). Deflating with CRCs on Rust threads is faster than the stored zip was (its OCaml CRC-32
  took about 3 ms a sheet file). `unzip -t`, xmllint over every part, Formualizer and libxml2 accept
  every archive of the corpus.
- **Compile**: `deliverables.spreadsheet` (`sell`, `path`, `offer`, `language`, `version`,
  `sheets`) in the config schema; sold on its page, the files and the shared download page go to
  its path; in shops, the files go to `<page>/spreadsheet` in the distribution. An unchanged
  workbook answers from memory. Slice 6 (7.1) added the start guide, preview, listing images, the
  download page with copy links first, and the store packages.
- **Native verifiers**: Formualizer and libxml2 run on every build through `Verify`, wired as
  `Deliverable.make`'s `verify` seam (default `Deliverable.native`). On the corpus below both
  agree with every file after the ROUND fix; libxml2 refused `xml:space` on comment text, so the
  writer writes it only where a text has outer spaces.

**Corpus** (testdata/budget and the 11 gastrorocket-shop workbooks, copied): every file passes the
package checks, the schemas and the second opinion. The use checks found one input styled `note`
(an error, kept: formulas read it, buyers cannot see they may type there), no aggregate over part
of a table column, and 120 inputs in all 12 workbooks where text typed into a numeric input made
an error reach a report or another row. That flagged every legitimate workbook, so the check was
replaced by prevention (2026-12-13): the writer gives every numeric and date input a stop
validation (section 5), and the perturbation was removed with its warning.

**Measured** (M-series Mac, 10 cores, median, in process: `bench/sheet_build.exe`,
`bench/sheet_stages.exe`): the largest workbook (3,126 formulas, one edition, blank and example)
is read, computed, written, zipped, re-read and use-checked in **19.4 ms**, 42–43 ms with
Formualizer and libxml2 (budgets 30 and 60); testdata/budget (two editions, four files) 12–14 ms
and 27–30 ms. Before the 2026-12-13 pass it was 33–35 ms and 55–57 ms (budget 17.6 and 33 ms).
Editions, datasets and files run on `Lfm_par` domains: every file is written on its own, then
zipped and re-read for the package checks side by side, so the longest path is one file's
writing and its package check, after the edition's layout and computation.

Per stage, the two files of the largest workbook together, one domain (before → after; the
machine shared with other builds, load 1.6 before and 2.5 after):

| Stage | Before | After | What changed |
| --- | --- | --- | --- |
| read, validate, layout | 1.5 ms | 1.7 ms | |
| fill and compute (two datasets) | 3.8 ms | 3.6 ms | |
| write | 15.5 ms | 14.0 ms | style looked up once per column, not per cell; the sheet buffer sized from its cells; formulas escaped into it; a sheet's quoted name kept |
| zip | 5.8 ms (stored) | 3.3 ms (deflated) | CRC-32 and DEFLATE on Rust threads |
| package checks | 17.8 ms | 12.6 ms | the re-read (8.1 ms of it) allocates no closing names and shares the names every cell repeats; children and attributes found without copies; the `_xlfn.` check one pass per formula |
| use | 25.2 ms | 0.3 ms | the perturbation replaced by validation (6.3) |

The re-read stays on the bytes: well-formedness, order, references and types are what Excel
reads, so the checks read what was written rather than the writer's own structures.

## 6. Verification, in every build

### 6.1 Our evaluator

Computes every formula of every edition, blank and with every dataset, and checks `expect`.

### 6.2 The package and repair triggers (OCaml)

Content types and relationships complete, no orphan part; sheet names (31 characters, no `: \ / ? * [ ]`,
not "History", unique per edition); defined names valid and resolving; `<dimension>` true; validation
formulas under 255 characters with balanced quotes; conditional-format formulas non-empty; every style
index in range; schema order of the parts Excel is strict about (styles, charts). Each known repair
trigger is a check with the failure it caused named in its test.

### 6.3 What buyers break

New in the rewrite, from the complaints in section 2:

- **Clean when blank and when filled.** No formula shows an error in the blank file or with any dataset
  (Go had this for datasets).
- **Wrong input is refused.** Every number, money, percent and date input carries a stop validation
  (section 5), so text never reaches a formula in Excel, Google Sheets or LibreOffice. This replaced a
  check that set each numeric input to text and to empty in turn and reported an error reaching a
  total: on the corpus it flagged 120 inputs in all 12 workbooks, every legitimate one, so it was
  noise; the template now prevents the slip instead (2026-12-13). Numbers ignores validation, which
  the start guide says.
- **Rows grow without breaking.** An aggregate over part of a table column is an error; totals cover the
  table's full prepared rows.
- **Inputs look like inputs.** Every input cell carries the input style, no formula cell does.

### 6.4 Second opinion: Formualizer

Formualizer recalculates the written bytes in memory and must agree with our cached values: numbers within
a relative 1e-12, or 1e-10 absolute near zero (amounts that cancel keep their operands' rounding noise:
the second trial's balance came back as 5.7e-14 against 0), text, logicals and errors exactly; volatile cells skipped. A disagreement is an error
naming the cell, both values and the formula. It replaces Go's LibreOffice CSV pass.

Built 2026-12-13 as `Lfm_native.Recalc` (`native/rust/src/recalc.rs`): Formualizer 0.17.1 with default
features off (`xlsx-recalc` only) opens the package from memory (`Workbook::open_preserving`, the
admission `recalculate_xlsx_bytes` uses), evaluates every formula and answers each formula cell's sheet,
A1 reference and value (number, text, logical, error code or blank); nothing is written. Formulas are
read as Excel reads a file without dynamic-array metadata (legacy implicit intersection, since lfm
writes no calcChain). Without the `system-clock` feature Formualizer refuses any workbook using TODAY or
NOW ("TODAY/NOW need a wall clock; this build has none; pass a fixed timestamp"); the engine therefore
always runs deterministic at the instant the caller passes (`?now`, Unix seconds, default the epoch), so
TODAY is that date and no clock is read. A refused package (`<dimension ref="A1">` with cells beyond it,
an unparseable formula) is answered with Formualizer's message. Measured on the 22 shop workbooks
(dimension fixed, 84 to 3,126 formulas, release build, one thread each): **mean 11.9 ms, worst 24.0 ms**
in memory, against 19 and 62 ms from disk in the spike.

### 6.5 Schema validation: libxml2

Every part against ECMA-376 transitional and Microsoft's extension schemas.

Built 2026-12-13 as `Lfm_native.Xsd` (`native/rust/src/xsd.rs` and `xsd.c`): libxml2 2.15.4 compiled into
the archive, the schemas in `native/rust/assets/ooxml` (sources and licences in its `SOURCES.md`). One
set per format (xlsx, docx, pptx), compiled once per process: a deliverable starts it on the engines'
threads when it begins (`Xsd.prepare`), so it runs beside the writing, and the first validation waits
only for what is left of it (2026-12-18: the xlsx set takes 44 ms on one core; 2026-12-21: 14 ms, as each
content model is built when a part first needs it, vendor/libxml2/SOURCES.md). Markup compatibility is
applied first (ignorable namespaces removed, `mc:AlternateContent` replaced by its fallback). A problem
names the part, line, column and libxml2's message, which names the element and what was expected.
`CT_Font` is checked as Excel reads it, a sequence in Excel's order: the transitional schema allows any
order, which is how excelize's fonts got past every schema and still made Excel repair the file. Measured
on the same 22 workbooks (all 16 to 32 XML parts each, 8 MB in all): **mean 5.1 ms, worst 9.7 ms** a
workbook, every part valid; compiling the xlsx set once costs **68 ms** (docx 55 ms, pptx 49 ms).

### 6.6 Google Sheets and Numbers

The function list is the Sheets rule. Numbers: dropdowns become plain cells there and number and date
inputs take any text, so nothing depends on validation, and the start guide says so (in Numbers, text
in a number cell breaks the totals that read it).

## 7. Outputs

- The `.xlsx` files per edition, blank and example.
- **Start guide** `<slug>-<edition>-start.pdf`, printed by lfm's own pages (no Chrome), from the guide
  sheet: the Sheets copy button and link, the example link, then the setup. It names what the buyer needs
  ("a free Google account" or "Excel 2016 or newer, Microsoft 365, Excel for the web"), says to download
  in a browser rather than the Etsy app, to set up on a computer, and what Numbers and LibreOffice do. It
  is short and specific to the product. A risk we name: Etsy's 2026 ban on AI-generated "functional
  guides" reads as aimed at instructions for a task (patterns, recipes), not at a file's own setup
  sheet, but Etsy has not said so; the guide stays factual and about this file only. Wording in en, de,
  fr, es.
- **Listing images** rendered from the real computed cells (the preview HTML laid out by Blitz, painted to
  JPEG): the strongest view under the product's name, a grid of every tab, each tab, and a
  works-with image. They show the real file,
  as Etsy now requires.
- **Download page** with the copy links first, then the files; **store packages** for Etsy, Gumroad,
  Payhip and Ko-fi with ZIPs per edition when there are more than five files, and
  Etsy's "Designed by a seller" setting in the guide.
- A preview at `/_dev/` while developing.

### 7.1 Built (2026-12-13)

`lib/spreadsheet`: `Wording` (en, de, fr, es; other languages English), `Google` (copy links),
`Preview`, `Start`, `Pictures`, `Sell`; `Locale` gained `show_money`, `show_percent` and
`show_general`, so the file, the preview and the images share one table (Go's `localeOf` had its own
dates and separators). `Deliverable` returns `previews`, `guides` and `images` beside the files.

- **Preview**: Go's grid as CSS grid with fixed row height and column widths, so its size is known
  before layout (the images scale it without Chrome's fit script). Values in the edition's money,
  percent (rounded at 15 digits, half away: 0.105 is 11 %), date and General formats; styles,
  the first highlight that holds; tables show filled rows and three more, capped by the prepared
  rows; charts (pie, doughnut, column, bar, line) as SVG at their anchor cell, the grid grown under
  them. `Preview.page` is the whole edition with tabs; compile writes `<edition>[-example].html` to
  `.lfm/preview/<page>/spreadsheet/` (`Build.result.previews`, published like the distribution,
  never deployed); lfm dev lists them on /_dev/ and serves them at /_dev/preview/.
- **Start guide** `<slug>-<edition>-start.pdf`: printed with `Lfm_native.Print.book` (screen
  profile, no page numbers) on Letter for USD and CAD, A4 otherwise. Copy button and its address,
  the example link, the guide sheet's lines (numbered lines an ordered list), what the buyer needs,
  browser not shop app, computer first, Excel, LibreOffice and Numbers, licence, seller and version.
  The PDF writer now turns links to `http(s):` and `mailto:` into URI annotations (printables and
  screen books too; the paperback stays plain), so the button opens the copy. Copy rules
  (`Text_check.check_blocks`) run on every edition's guide sheet lines in its language, reported
  at `sheets[i].lines[j]`; a test holds lfm's wording clean in all four languages (copy.machine
  first read the English as generated, 57; it was rewritten). lfm's wording is not judged with
  the agent's lines (2026-12-13): the agent cannot change it, and together it decided the verdict.
  It did both ways: once it raised the score, and beside it nine generated lines that score 99
  alone scored 5 and passed. Tested both ways. A print failure is `spreadsheet.guide` (new rule).
- **Listing images**, only when it sells in shops: 01 the strongest view (`cover`, else a report
  with a chart, else the fullest sheet; section 12) in a window frame under the product's name
  (section 12), 02 every tab as tiles, NN each other visible non-guide tab (20 in all at most), and
  works-with (Google Sheets, Excel 2016+, LibreOffice, Numbers basic, the formula count, the
  editions), from the first edition's example. Painted by `Lfm_native.Paint` at 2x into
  3000 x 2250 JPEGs; `Paint.options.limit` re-encodes from 90 down to 50 by 8 until an image fits
  1 MiB (Go's limit); one still over is a `deliver.shops` warning. Kept in memory by a digest
  of the page and the encoder's identity, so an unchanged workbook never paints again in lfm dev or
  the hook (the deliverable memo answers first anyway).
- **Download page**: the shared template gained `links`, shown before the files: one copy link per
  edition with a master, labelled by edition when there are several; then blank, example and start
  guide per edition with their notes.
- **Store packages** through `Lfm_deliver.Shops`, which gained per-product `notes` and `decide`
  lines: a ZIP per edition once the files pass Etsy's five, Etsy's "Designed by a seller" when the
  listing declares AI use (no description mentions it: the owner's decision of 2026-12-13), the Etsy-app download note and the
  "keep the master shared as Viewer and unedited" note in every guide and the README; Gumroad 8,
  Payhip 4, Etsy and Ko-fi 20 images. Shop refusals are `deliver.shops` warnings; sold in shops
  without listing.md is a `deliver.listing` warning.

- **Faces** (2026-12-13): the guide and the images printed every heading, label and total in
  regular weight, since the engine's fallback (Go Regular) has no bold face. `Face` bundles Go
  Regular and Go Bold (golang.org/x/image v0.47.0, which go.mod already requires; the Go licence,
  as the fallback; `data/fonts/LICENSE.txt`) as the family `"lfm sans"`, first in the guide's,
  the preview's and the images' font stacks: inline in the guide (Print.book reads no files),
  as files beside the painted images. A sans, because buyers see the spreadsheet apps' sans;
  Lora, the book's face, would make the grid look like a book page. Looked at before and after:
  the guide's title, button and headings and the images' active tab, labels, totals and captions
  are bold now; the guide grew from 21 to 31 KB (the bold subset). The works-with image showed
  that `✓` is not in Go's faces, so the page was drawn from the machine's fonts (different bytes
  per machine, and no bold); the tick is drawn as SVG now, and a test holds the images to
  characters lfm's faces have. Browsers showing the preview fall through to Arial.

**Measured** (M-series Mac, 10 cores, testdata/budget): the seven images paint in 67 to 104 ms cold,
0.1 ms from memory; a start guide prints in about 2.5 ms; the whole
compile test (two compiles of the budget, eight workbooks, four guides, seven images) 400 ms. Painting
is cheap enough that no disk cache was added: a fresh process repaints in under 0.1 s.

### 7.2 The skill (built 2026-12-13)

`lfm-spreadsheet` (`lib/skills/files/spreadsheet/SKILL.md`), for one agent working unsupervised;
the owner decides title, price and shops and makes the Google Sheets masters. Rules that always
hold (one specific job, the concept as brief, few inputs and nothing locked, portable formulas,
proven numbers with financial expectations worked from an outside reference and their rates,
source and year written in the workbook, truthful AI, owner decisions as `Open:` lines), then
six phases: the buyer and the job (research, the page concept's `### Spreadsheet` block, concept.md
in `Plan`'s format); workbook.json by one complete example (an Etsy seller's profit per order, en
USD and de EUR, all four sheet kinds, words, an enum, a chart, the example dataset and expectations
worked by hand); the formula rules; what buyers keep (from section 2's complaints); the loop
(compile, the rule ids to fix, /_dev/ previews, the guide PDF, the listing images); listing.md,
price ranges from the research, the AI section and Etsy's October 2026 rules, and the owner's
masters step by step as `Open:` lines that `concept.open` keeps in the report.

Everything that lives in code is a template key filled from it: the functions (`Fn.all`), the
currencies, types, styles, highlight marks and chart types, the sheet name limit, the table row
limit and the formula length (now `Workbook.max_sheet_name`, `Workbook.max_rows`,
`Parse.max_length`, used by the checks too), the expectation tolerance (`Fill.tolerance`), the
languages lfm's wording has, the image count, the files' paths. Tests: the skill follows the Agent
Skills spec and lfm's own (as every skill); its concept template reads with `Plan.read` without a
problem; its workbook reads, validates, lays out and computes blank and with the example in both
editions with every expected value met; every rule id it names exists. The same workbook compiled
in a real project gave only the four `spreadsheet.sheets` warnings (Formualizer and the schemas
agree). The root SKILL.md and the AGENTS.md `lfm init` writes name it.

## 8. Checks (rule ids)

Go's nine kept (and `spreadsheet.guide`, 7.1): `spreadsheet.config`, `spreadsheet.concept`, `spreadsheet.workbook`,
`spreadsheet.formulas`, `spreadsheet.sheets`; `spreadsheet.compat` becomes the Formualizer agreement. New: `spreadsheet.package`
(6.2) and `spreadsheet.use` (6.3). A page naming the download folder is `deliver.leak`, as for every
deliverable (`spreadsheet.delivery` until 2026-12-13). Copy rules run on the guide sheet, the start guide and the listing, as
on pages.

## 9. Budgets

A workbook of 3,000 formulas: evaluated, written and checked in under 30 ms; with the second opinion under
60 ms. Only changed workbooks rebuild. Listing images cached by their content.

`dune build @bench` holds it end to end (2026-12-13): "compile a spreadsheet: 3,000 formulas, two
editions" generates a market stall's sales log (1,000 prepared rows with three computed columns, a
settings form, a summary; en USD and de EUR; 3,004 formulas an edition) sold on its page, and
compiles it cold in a fresh process: the page, every formula blank and with the example, four
.xlsx files written and re-read, Formualizer and libxml2 over all four, both start guides. Budget
180 ms (270 since 2026-12-22, with every guard, for GitHub's slower machines): the spec's 60 ms, the xlsx schema set libxml2 compiles once per process (about 70 ms then,
6.5) and one page's 50 ms. Measured on an M-series Mac: **median 125 ms** (the spreadsheets stage
110 ms of it). 2026-12-18: **103–109 ms**, as libxml2 no longer queues every built-in type lookup on
one lock (vendor/libxml2/SOURCES.md) and the schema compile (44 ms) runs beside the writing. 2026-12-21:
about 70 ms on a loaded Mac, 3.4 billion instructions on one core where it took 4.2: the schema set
builds content models on first use (14 ms to compile), the start guides link their fonts instead of
inlining a megabyte of base64 into their CSS, and the package check copies only relationship references
out of the parts. In process and warm (`bench/sheet_build.exe`) the same two editions take 23 ms,
49 ms with the native engines: within 30 and 60. The project is generated by `bench/budgets.ml`,
as the other bench projects; generating it found that two editions' start guides forcing the
bundled faces from two domains at once raised `Lazy.Undefined` (`Face` now forces them under a
lock, tested from two domains), and that the compile report counted a spreadsheet's formulas
as "pages" (now "3004 formulas" and the files; `--json` says `formulas`).

## 10. Order of work

1. The formula parser, printer and evaluator, with Excel-recorded fixtures and fuzzing.
2. workbook.json reading and validation, layout and placement, datasets and `expect`.
3. The writer, the package checks, and determinism.
4. The second opinion and schema validation on the shop corpus.
5. The use checks (6.3), measured on the corpus first.
6. Start guide, preview, listing images, download page, store packages.
7. The `lfm-spreadsheet` skill rewritten for the unsupervised agent (done, 7.2).
8. An end-to-end Codex trial from `lfm init`, then fixes (done, section 12).

## 11. Decided by the owner (2026-12-13)

- **Formualizer** is added as the second opinion (6.4): MIT/Apache, about 20 ms a workbook, about 53
  new crates with Apache Arrow (its evaluator is built on Arrow), linked with default features off.
- **libxml2** is added for schema validation (6.5), with the ECMA-376 transitional and Microsoft
  extension schema files downloaded into the repository; it serves documents and decks too.

## 12. The first trial (2026-12-13, Codex, unsupervised, from lfm init)

The brief: a budget for couples paid every two weeks or twice a month who run short before the
next payday, English with dollars and German with euros, 12 USD and 12 EUR, sold on Etsy and
Gumroad, the sales page left for later, AI use declared, the owner making the Google Sheets
masters. Codex came back with "Until Payday" / "Bis zum Gehalt": four tabs (start, paydays,
bills, a check report), 1,083 formulas an edition, 0 errors, expectations worked by hand, a
German edition adapted to monthly salaries on different days, 63 voices on six platforms and 12
peers. Sellable in substance. What it found, all fixed at the root:

| Found | Root cause | Fix |
| --- | --- | --- |
| The skill's `input` style refused on table columns | The skill said inputs carry the input style and listed `style` for "cells and columns"; columns never had one (it follows from the formula) | The skill lists the keys cells and columns each take; a column given `style` is told why; a test holds every key the skill documents to the reader's field lists |
| Numbered start-tab lines printed as loose paragraphs | Go's rule: an ordered list only under a heading | Consecutive numbered lines are an ordered list anywhere (starting at their number); a plain line after a step belongs to it |
| Store guides spoke of copy links that did not exist | The masters note and the download page's wording assumed linked masters | Guides, README, download page and the guide's licence say what is true: carried when linked, still to make (by edition) when not; tested both ways |
| The listing images: a three-row sheet a fifth of the frame, and that one first | Windows scaled to a box at most 1.15 times; the first image was any report | A window (tabs and grid as one) scales up to 3.2 times to fill most of the frame, down for wide ones, cut to rows legible in a thumbnail (text at least 1.5 to 1.6 times its size); tiles larger and centred. The first image: workbook.json's `cover`, else a report with a chart, else the sheet the example fills most |
| One package, one price, English images for both editions: the agent wrote listing-de.md and build_stores.py | Stores were built from one listing.md and the first edition | A listing per language (`listing.md` in the product's language, `listing.<lang>.md` for others, `Shop_listing.file_for` for any deliverable); a package folder per language (`en/`, `de/`) with its files, start guides, facts and name in its words, images from its own example, guides with its own title, price and AI section; a missing language listing falls back with a warning; a listing in no edition's language is a finding |
| The next step and the Stop hook pushed the deferred sales page; concept.md drew 17 page-section warnings | Only a finished book made the page optional | Any page whose products all sell in shops or stores (a book; `sell: shops`) is optional once they are built: the next step names what is left for the owner (masters, open questions), nothing is pending, a concept that plans only those products is not missing the page's sections or held to a page's citation share; research findings stay |
| `lfm skills install` failed: "./.agents: Operation not permitted" | Codex's workspace-write sandbox keeps the project's `.agents/` and `.codex/` read-only (existing or not) and the home outside, verified with Codex 0.177.1's `codex sandbox -P :workspace` | `lfm init`, which runs before the agent and outside its sandbox, installs the skills into the new page; inside Codex's sandbox (`CODEX_SANDBOX`) a refused install is a warning naming it and pointing at `lfm skills <topic>` |

**Images, before and after** (the trial's workbook): 01 was the check report, a 590 x 260 px
window in the middle of 3000 x 2250; it is now the paydays table (the sheet the example fills
most, its short period in red) across the frame's width, and the check report fills two thirds
of its own image. The German package's images show German tabs, headings and euro and date
formats. On testdata/budget the dashboard with its two charts stays first and now fills the
frame.

Re-run on a copy of the trial project, the compile went from 28 warnings to 8 (the four missing
masters, two open questions for the owner, the starter page's first screen and lfm.json's
format), and its next step reads "the spreadsheet is built for the shops: … left for the owner:
the Google Sheets masters, 4 of 4 still to link; 2 open questions in concept.md".

**A headline on the thumbnail** (after the trial): 01, the image Etsy shows as the thumbnail, was
the window alone across the width, the top third of the frame empty, nothing saying what the
product is. It now carries the product's name above the window in the edition's language (the
start guide's: `Start.product`, the guide sheet's title line, else the concept's name), in the
bundled Go Bold and the palette's heading colour, the two centred together in the frame. The size
comes from the name's length before layout (Go Bold sets about 0.58 em a character): 96 CSS px
(192 in the JPEG) while it fits the 1,380 px line, smaller down to 64 px, then more lines; the
window takes the height left. A wide sheet's window is short, so the name then grows into the
height it leaves, up to 128 px. Looked at before and after, downscaled to Etsy's 340 px: on the
trial copy "Until Payday" and "Bis zum Gehalt" are set at 128 px, about 29 px tall in the
thumbnail and plainly legible, with the paydays window under them (the JPEGs 269 and 280 KB,
from 273 and 284 KB); testdata/budget's "Paycheck & Monthly Budget" at 95 px spans the width above its
dashboard. The other images keep their sheet-name captions. Tested: the headline only on 01, its
size rules, every image still 3000 x 2250, under 1 MiB and the same bytes twice.

**File names in the edition's language** (after the trial): the files kept the concept's slug in
every language, so a German buyer got `until-payday-de.xlsx`. Each edition's files are now named
from its own product name, the one its start guide prints (`Start.product`: the guide sheet's
title line, else the concept's name) through `Slug`, with the edition key kept as the suffix so no
two editions meet: `bis-zum-gehalt-de.xlsx`, `bis-zum-gehalt-de-start.pdf`, the ZIP
`bis-zum-gehalt-de.zip`. The download page, the store guides, the ZIPs and the masters' fix text
follow, since they all name the files the build made; lfm.json's `sheets` stay keyed by edition
(`"de"`, `"de-example"`), not by file. A single-language product whose guide title is its concept
name keeps its names exactly; testdata/budget's English title is "Paycheck & Monthly Budget", so
its files moved from `paycheck-budget-en` to `paycheck-monthly-budget-en` and its German ones to
`haushaltsbuch-de` (the golden manifest changed in its names only, every part's size and digest
the same).

## 13. The second trial (2026-12-13, same brief, fresh `lfm init`)

"Between Paydays" / "Bis zum nächsten Gehalt": 60 paydays, 360 bills, 1,500 purchases; bills assigned
to paydays, spending tracked per partner, the German edition for monthly salaries on different dates.
Compiled with no errors and 9 warnings, all owner decisions or honest research shortfalls (four
Google Sheets masters, two titles to confirm, two research minimums sized for a sales page, the
deferred page). A package per language with six images each, the thumbnail headed by the product
name; the page treated as optional; no workaround scripts. The agent added its own example tests for
missing and out-of-order dates.

What it found, fixed:
- The second opinion refused a balance of 5.7e-14 against 0: amounts that cancel keep their
  operands' rounding noise. Numbers now agree within a relative 1e-12 or 1e-10 absolute (6.4).
- `lfm config . deliverables.spreadsheet`, which the skill names, answered `config.unknown-key` until
  the key was set. A key the schema knows now prints its documentation and each field's shape.

Left as they are, deliberately: the research minimums stay those of a page (they warn, they do not
block, and the research grounds the product and its listing too); titles stay the owner's decision,
so an agent proposes them as `Open:` lines even when the price and stores are given.
