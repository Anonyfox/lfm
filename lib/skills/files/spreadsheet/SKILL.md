---
name: lfm-spreadsheet
description: Plans, builds and ships a spreadsheet template as the deliverable of an lfm project - budgets, bookkeeping, pricing calculators and trackers for one specific job, described in workbook.json and built as Excel files per language and currency, every formula computed by lfm and recomputed by a second engine on every compile, delivered with a Google Sheets copy link, a start guide PDF, listing images from the real cells and guides for Etsy, Gumroad, Payhip and Ko-fi. Use when the product sold is a spreadsheet, template, calculator or tracker for Excel or Google Sheets, or when asked to design, fix, price or list one. Not for the sales page itself, nor for ebooks, printables, documents or decks; those have their own skills.
license: MIT
compatibility: Needs lfm, nothing else; the second engine, schemas, guide and images are built in. Works unsupervised; the owner's Google account makes the Google Sheets masters.
---

# Build and ship a spreadsheet template with lfm

Buyers keep a template that works the first evening and stays simple: one place to type, everything
else computed, a filled example that shows what it does. Refunds name the same few things: errors
before anything is typed, formulas that break between Google Sheets and Excel, text typed into a
number cell, rows that cannot be added, locked sheets, categories that cannot be renamed, and
"too complicated". lfm computes every formula of every edition, blank and filled, writes the files,
has a second engine recompute them and checks them against Excel's schemas, on every compile. Your
work is the job the template does, its logic and its words.

## Rules that always hold

1. **One specific job.** A paycheck budget, an Etsy seller's profit per order, a café's menu
   prices: never "a budget spreadsheet". The job comes from research, and the concept names it.
2. **The concept is the brief.** [[.Spreadsheet.Concept]] plans every tab; lfm holds
   [[.Spreadsheet.Workbook]] to it. When the product changes, change the concept first.
3. **Type in few places, compute the rest.** A cell or column without a formula is an input, and
   lfm gives it the input style; nothing is locked or password-protected; categories are rows the
   buyer renames.
4. **Portable formulas only**, so every app computes them alike (Phase 3).
5. **Prove the numbers.** An `example` dataset fills every input tab, and `expect` pins its results.
   Anything financial (fees, tax, interest, a mortgage) is computed from an outside reference, not
   from the formulas you are testing, and the rates, their source and their year are written in the
   workbook where buyers read them.
6. **Truthful about AI.** The workbook is generated when you wrote it; the listing's AI section
   says so, and nothing else in the product mentions AI.
7. **The owner decides** the title, the price, the stores and makes the Google Sheets masters. You
   do everything else and leave each owner decision as an `Open:` line (Phase 6); the run never
   waits for an answer.

## Phase 1: the buyer and the job

Run `lfm skills research` for the buyers: what they search, what they bought, what they complain
about in templates they own; open the top listings for the job, their tabs and their reviews. The
specific job, the words buyers use and the tabs they expect come from there. Plan the template in
the page's concept.md (`lfm skills design`) as `### Spreadsheet` under Deliverables: its Spark
(cite the voice), Device, Art and Better, and the obvious versions struck. Then write
[[.Spreadsheet.Concept]] in exactly this format:

```markdown
# Spreadsheet: <product name>
## Buyer
<who opens it, when, and what they want to know at a glance>
- Not for: <who it does not serve>
## Promise
<one sentence: what they see or decide with it>
## Tabs
| Tab | Job |
| --- | --- |
| <sheet key in workbook.json> | <what the buyer does or sees there> |
## Look
Accent: #rrggbb
## Changelog
- <date>: <what changed and why>
```

Every sheet of the workbook is one Tabs row, by its key. The accent colours headers and titles;
inputs take a light tint of it, so pick one dark enough for white text.

## Phase 2: workbook.json

The format by example: an Etsy seller's profit per order, two editions.

```json
{"editions": [{"key": "en", "language": "en", "currency": "USD"}, {"key": "de", "language": "de", "currency": "EUR"}],
 "today": "2026-12-01",
 "words": {"shop": {"en": "Etsy shop", "de": "Etsy-Shop"}, "market": {"en": "Market", "de": "Markt"}},
 "sheets": [
  {"key": "start", "name": {"en": "Start Here", "de": "Start"}, "kind": "guide", "lines": [
    {"en": "# Etsy Order Profit", "de": "# Etsy-Gewinn pro Bestellung"},
    {"en": "1. Fees: compare the four rates with your Etsy bill.", "de": "1. Gebühren: Vergleiche die vier Sätze mit deiner Etsy-Abrechnung."},
    {"en": "2. Orders: one row per order. Tinted cells are yours; nothing is locked.", "de": "2. Bestellungen: eine Zeile pro Bestellung. Getönte Zellen sind deine, nichts ist gesperrt."}]},
  {"key": "fees", "name": {"en": "Fees", "de": "Gebühren"}, "kind": "form", "cells": [
    {"name": "transaction", "label": {"en": "Transaction fee", "de": "Transaktionsgebühr"}, "type": "percent", "value": 0.065,
     "note": {"en": "Etsy, 2026: 6.5% of item price and shipping.", "de": "Etsy, 2026: 6,5 % von Artikelpreis und Versand."}},
    {"name": "processing", "label": {"en": "Payment processing", "de": "Zahlungsabwicklung"}, "type": "percent", "value": 0.03,
     "note": {"en": "Etsy Payments in the US, 2026: 3% plus 0.25 per order.", "de": "Etsy Payments in den USA, 2026: 3 % plus 0,25 pro Bestellung."}},
    {"name": "processing_fixed", "label": {"en": "Per order", "de": "Pro Bestellung"}, "type": "money", "value": 0.25},
    {"name": "listing", "label": {"en": "Listing fee", "de": "Einstellgebühr"}, "type": "money", "value": 0.2}]},
  {"key": "orders", "name": {"en": "Orders", "de": "Bestellungen"}, "kind": "table", "rows": 500, "columns": [
    {"key": "order", "title": {"en": "Order", "de": "Bestellung"}, "type": "text"},
    {"key": "channel", "title": {"en": "Sold on", "de": "Verkauft über"}, "type": "enum", "values": ["@shop", "@market"]},
    {"key": "item", "title": {"en": "Item price", "de": "Artikelpreis"}, "type": "money"},
    {"key": "shipping", "title": {"en": "Shipping charged", "de": "Versand berechnet"}, "type": "money"},
    {"key": "postage", "title": {"en": "Postage paid", "de": "Porto bezahlt"}, "type": "money"},
    {"key": "materials", "title": {"en": "Materials", "de": "Material"}, "type": "money"},
    {"key": "fees", "title": {"en": "Etsy fees", "de": "Etsy-Gebühren"}, "type": "money",
     "formula": "=IF([.item]=\"\",\"\",IF([.channel]=[@market],0,ROUND(([.item]+[.shipping])*[transaction],2)+ROUND(([.item]+[.shipping])*[processing],2)+[processing_fixed]+[listing]))"},
    {"key": "profit", "title": {"en": "Profit", "de": "Gewinn"}, "type": "money",
     "formula": "=IF([.item]=\"\",\"\",[.item]+[.shipping]-[.fees]-[.postage]-[.materials])", "highlight": [{"if": "<0", "style": "bad"}]}]},
  {"key": "summary", "name": {"en": "Summary", "de": "Übersicht"}, "kind": "report", "widths": [2, 26, 14], "cells": [
    {"at": "B2", "text": {"en": "Orders", "de": "Bestellungen"}, "style": "label"},
    {"at": "C2", "name": "count", "type": "number", "formula": "=COUNT([orders.item])"},
    {"at": "B3", "text": {"en": "Profit", "de": "Gewinn"}, "style": "label"},
    {"at": "C3", "name": "profit", "type": "money", "style": "total", "formula": "=SUM([orders.profit])"},
    {"at": "B4", "text": {"en": "Etsy fees", "de": "Etsy-Gebühren"}, "style": "label"},
    {"at": "C4", "name": "fees", "type": "money", "formula": "=SUM([orders.fees])"},
    {"at": "B5", "text": {"en": "Profit per order", "de": "Gewinn pro Bestellung"}, "style": "label"},
    {"at": "C5", "name": "per_order", "type": "money", "formula": "=IF([count]=0,0,ROUND([profit]/[count],2))"}],
   "charts": [{"type": "column", "title": {"en": "Profit per order", "de": "Gewinn pro Bestellung"}, "labels": "[orders.order]", "values": "[orders.profit]", "at": "B7"}]}],
 "datasets": {"example": {"tables": {"orders": [
   {"order": "1041", "channel": "@shop", "item": 26, "shipping": 4, "postage": 4.1, "materials": 6.3},
   {"order": "1042", "channel": "@shop", "item": 18, "postage": 3.4, "materials": 4},
   {"order": "M-7", "channel": "@market", "item": 15, "materials": 3.5}]}}},
 "expect": {"empty": {"count": 0, "profit": 0, "per_order": 0},
  "example": {"orders.fees[1]": 3.3, "orders.profit[1]": 16.3, "fees": 5.46, "profit": 36.24, "per_order": 12.08}}}
```

The expected values were worked by hand from the rates in the notes: order 1041 pays 1.95 + 0.90 +
0.25 + 0.20 in fees on 30.00 and keeps 16.30. Work yours the same way, outside the workbook.

- **Editions** are language times currency: [[.Spreadsheet.Currencies]]. Each gets its own files,
  its money and date formats, Letter or A4. Any text is one string or one per edition language.
  lfm's own wording (guide, download page) exists in [[.Spreadsheet.Wording]]; others get English.
- **Sheets**: `guide` (lines; `# ` a title, `## ` a heading, `1. ` a step), `form` (labelled cells
  stacked down column C), `table` (typed columns, `rows` prepared, `seed` rows the blank file ships
  with), `report` (cells `at` a position, `charts`). `hidden: true` keeps an optional module out of
  the way. Names hold at most [[.Spreadsheet.MaxName]] characters; a table at most
  [[.Spreadsheet.MaxRows]] rows.
- **Cells** of a form or report take `name`, `label` (form), `at` (report), `text`, `value`,
  `formula`, `type`, `style`, `note`, `highlight`, `values`, `from` and `merge`.
- **Columns** of a table take `key`, `title`, `type`, `formula`, `note`, `highlight`, `values`,
  `from` and `width`, and no style: a column without a formula is an input, one with a formula an
  output.
- `type` is one of [[.Spreadsheet.Types]]; a cell's `style` one of [[.Spreadsheet.Styles]], left
  out for the usual look; `note` becomes the input prompt; `highlight` takes `<0`, `>=100` or a
  formula, the first that holds colours the cell ([[.Spreadsheet.Marks]]); `merge` spans columns.
  Enums take `values`, or `from` a table column, and accept the buyer's own entries.
- **Charts**: [[.Spreadsheet.Charts]], `labels` and `values` naming table columns.
- **Placeholders**, never cell addresses: `[sheet.col]` a whole table column, `[.col]` this row's
  cell, `[name]` a named cell, `[@word]` a word in the edition's language. Renamed tabs and new
  editions keep working.
- **Datasets** fill tables by sheet key and named cells; `[[.Spreadsheet.Empty]]` is the blank
  file and needs no dataset. `[[.Spreadsheet.Example]]` becomes the filled example file buyers open
  first: fill every input tab with a believable week or month of the buyer's real job.
- **Expect** names a cell (`profit`), a table cell (`orders.profit[2]`, rows from 1) or
  `summary!C3`; numbers match within [[.Spreadsheet.Tolerance]]. Pin every total the promise rests
  on, blank and with the example.

## Phase 3: formulas every app computes alike

- Only these functions: [[.Spreadsheet.Functions]]. lfm refuses any other with what to use
  instead: INDEX with MATCH, never XLOOKUP; SUMIFS or SUMPRODUCT, never FILTER or QUERY; a cell's
  number format, never TEXT. No dynamic arrays, LET, LAMBDA, structured references or macros;
  a formula that returns a list is an error. At most [[.Spreadsheet.MaxFormula]] characters.
- English function names, commas between arguments, a dot as the decimal mark: lfm writes them as
  each app reads them.
- Totals cover the whole table column (`SUM([orders.profit])`), so rows the buyer adds count;
  a total over part of a column is a `spreadsheet.use` error.
- Guard every row formula with `IF([.key]="","",…)` and every division and lookup with IF or
  IFERROR: the blank file shows no error anywhere. Compare with `=""`, not ISBLANK, so a cleared
  cell counts as empty.
- `today` fixes TODAY() for the checks; the files keep it live.
- Simple beats clever: a buyer must be able to read a formula and trust it.

## Phase 4: what buyers keep

- **A short, specific start tab**: the title, three or four numbered steps naming the tabs, what
  the tinted cells mean. lfm prints it into the start guide; copy rules read it.
- **Inputs look like inputs** (lfm styles every cell without a formula so) and sit apart from
  results.
- **The example is filled** and the blank file has its rows prepared: formulas on every row, so
  nobody copies one down.
- **Nothing locked.** Categories, accounts and labels are rows or enum values the buyer renames;
  totals follow the names.
- **About five to seven visible tabs.** Optional modules are hidden sheets, not more tabs up front.
- German, French and Spanish editions of a proven template are their own listings at their own
  prices.

## Phase 5: the loop

1. Add `"deliverables": {"spreadsheet": {"path": "<at least [[.Deliver.MinPath]] random lowercase
   letters and digits>", "version": "1"}}` to `lfm.json` (`sell`: `page` by default, `shops`, or
   `bundle`); `lfm config . deliverables.spreadsheet` shows every key.
2. `lfm compile` (or keep `lfm dev` running). Fix every `spreadsheet.workbook`,
   `spreadsheet.formulas`, `spreadsheet.compat`, `spreadsheet.use` and `spreadsheet.package` error:
   each names the JSON path, the edition, the dataset and the formula. `lfm rules spreadsheet`
   explains them. A `spreadsheet.package` error is lfm's own; report it with the workbook.
3. **Look at it.** `lfm dev` lists every edition, blank and filled, on `/_dev/`: read every tab
   with the example, the totals, highlights, charts, empty rows, the German money and dates. Ask
   of each tab whether the buyer knows in five seconds where to type and what the answer is.
4. Look at the start guide PDF beside the files: `lfm tools shot <the pdf> -o sheets/`.
5. Sold in shops, lfm paints up to [[.Spreadsheet.MaxImages]] listing images from the filled
   example into the package's `images/`: the strongest view first (a report with a chart, else the
   tab the example fills most), every tab, each tab, what it works with. The first is the shop's
   thumbnail: when another tab sells the job better, name its key as `"cover"` at the top of
   workbook.json. They show the real file, as Etsy requires. Look at each one.

Repeat until no error remains and the review finds nothing you would rework.

## Phase 6: listing and the owner

Write [[.Spreadsheet.Listing]] in exactly this format:

```markdown
# Listing: <product name>
## Title
<the job, the buyer, Google Sheets and Excel; up to [[.Listing.MaxTitle]] characters>
## Description
<the buyer's situation in their words, then what is included as a list: the blank and filled .xlsx, the start guide, the Google Sheets copy link once its master is linked; what it works with; that nothing is shipped; at least [[.Listing.MinDescription]] characters, no links>
## Tags
- <up to [[.Listing.MaxTags]] phrases buyers type, each at most [[.Listing.MaxTag]] characters>
## Price
<9.00 USD, the page's offer>
## AI
- Text: <none | assisted | generated>
- Images: <none | assisted | generated>
- Tools: <every AI tool used, each with its model>
```

- Title and description sell the job; no word about AI or how it was made outside the AI section,
  nor in the workbook's own text: `deliver.meta` errs on either. lfm writes the one line Etsy asks. A workbook you
  drafted is `generated` (structure, formulas and words alike), however much lfm checked it; the
  listing images come from the real cells, so Images is `none` unless you drew pictures with AI.
  A false answer costs the owner their shop.
- Etsy's rules from October 2026: AI-made items carry the disclosure and "Designed by a seller"
  (the Etsy guide says where); listings written and posted by bots and AI-written how-to guides
  are banned, so the start tab stays about this file only; previews show the real item. lfm's
  package states the disclosure when the AI section declares use.
- Price from what the research shows buyers pay: $3 to $8 for a small single-purpose sheet, $12 to
  $29 for a focused tool with a dashboard, $29 to $75 for a niche trade's workbook; bundles at 60 to
  70 % of their parts. listing.md's price is the page's offer.
- **Editions in several languages** list once per language: listing.md in the product's language
  (`deliverables.spreadsheet.language`, else the page's), `listing.<lang>.md` (`listing.de.md`)
  for each other, written for that market, priced in its currency. Each language gets its own
  package folder (`de/`): files, start guides, images from its own example, shop guides.
- Sold on the page, the checkout's success URL points at the download path, which no page links.
  Sold in shops, the distribution folder holds the files (a ZIP per edition once Etsy's
  [[.Shops.EtsyFiles]] files do not hold them), the images, a guide per shop and a README, and
  the sales page is optional: concept.md may plan only the `### Spreadsheet` block, and once the
  packages are built lfm's next step names what is left for the owner, not the page.

Only the owner's Google account can make the masters buyers copy. Add one `Open:` line per step to
the `### Spreadsheet` block of the page's concept.md, where `concept.open` keeps them in every
report until the owner answers, and leave them for the owner:

- `Open: the title, the price and the shops`, with your proposal from the research.
- `Open: Google Sheets masters`: for each edition, upload `<name>-<edition>.xlsx` and
  `<name>-<edition>-example.xlsx` (`<name>` is the edition's own title as a file name) from the
  download folder to Google Drive; open each with Google Sheets (File > Save as Google Sheets)
  and set File > Settings to the edition's locale; share it as anyone with the link, Viewer;
  paste its address into `deliverables.spreadsheet.sheets` as `"<edition>"` and
  `"<edition>-example"`. Never edit a master afterwards: every buyer's copy comes from it.

`spreadsheet.sheets` warns for each master still missing. Until then the start guides, the download
page and the shop guides offer no copy link; the next compile after the owner links one puts it
on the start guide and the download page, first.
