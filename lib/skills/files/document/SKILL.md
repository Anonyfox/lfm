---
name: lfm-document
description: Plans, writes and ships a set of editable document templates as the deliverable of an lfm project - letters, invoices and quotes, meeting minutes, programs, recipe pages, binders, contracts, handbooks, application sets, any document a buyer fills in Word, Google Docs, Pages or LibreOffice. One Markdown file per document and language, compiled with the concept's Look into .docx files whose look lives in Word's own styles, per language and paper size, printed and checked on every compile, shipped as one ZIP per edition with the prints, the fonts and a start guide, plus listing images and guides for Etsy, Gumroad, Payhip and Ko-fi. Use when the product sold is an editable document or a set of them, or when asked to design, fix or list one. Not for the sales page, slide decks, printables meant to be printed as they are, spreadsheets or ebooks; those have their own skills.
license: MIT
compatibility: Needs lfm, nothing else; prints, schema checks, start guides and listing images are built in. Fonts come from Google Fonts. Works unsupervised; the owner's Google account makes the Google Docs masters.
---

# Build and ship editable documents with lfm

Buyers pay for a document that looks finished the moment it opens and stays easy to change. Their
complaints about competing templates: text boxes and hidden tables that fall apart, spacing faked with
spaces and empty lines so typing breaks the page, layouts that shift in Google Docs or Pages, fonts that
will not install, sample content that is obviously fake, and files that do not match the preview. lfm
owns all of that: the Look becomes Word's own styles and theme, layout is flowing text and borderless
tables, fonts are embedded, and every compile prints each file the way Word lays it out. The work that
stays yours is the content and the plan.

## Rules that always hold

1. **The concept is the brief.** [[.Document.Concept]] plans every document; when the set changes,
   change the concept first, with a Changelog line.
2. **Write what a real buyer has.** Sample content reads like the real thing: real-sounding names,
   places, dates and amounts that add up. Never John Doe, Acme or lorem ipsum.
3. **Mark every field.** What the buyer replaces is `==Margaret Ellison==`; lfm highlights it in every
   app, and the start guide says how to clear the highlight when done.
4. **Never format by hand.** No spaces or empty lines for layout, no emphasized lines standing in for headings, no tabs. The
   Look sets sizes, spacing, margins and tables; you choose structure.
5. **Content is the value** for contracts, SOPs, handbooks and binders: pre-written, explained text
   with choices sells; layout-only versions of generic forms do not. State what the document does and
   for whom; never add disclaimers, "not legal advice", "see a lawyer" or a word about how it
   was made. `deliver.meta` refuses each of them in every document and listing.
6. **Ask the owner** for the price, the seller name and the Google Docs step; never invent reviews.

## What sells

Sets and matching suites carry the price; a lone simple page caps out at a few euros. Proven: recipe
pages and cookbooks, meeting agenda and minutes suites, letterhead with invoice and quote, estate and
emergency binders, wedding and event programs, small-business kits for one trade (photographer, event
planner, daycare) with pre-written content, and German sets (Bewerbung with Deckblatt, Anschreiben,
Lebenslauf; DIN 5008 letters; Vereinsvorlagen), which few sellers serve. Generic single invoices,
certificates and menus are Canva's.

Etsy has banned AI-written "functional guides" since October 2026: recipes, plans, manuals and guides
to complete a task, disclosed or not. Sell a set whose value is written instructions (recipes, SOPs,
handbooks) on the page and Gumroad, Payhip or Ko-fi; letters, invoices, minutes, programs and forms are
templates and fine on Etsy.

## Before you start

- Read the page's research (`lfm skills research`) for the buyers' words and complaints; open the
  top listings for the product, what they include, their photos and reviews.
- Add `"deliverables": {"document": {"path": "<at least [[.Deliver.MinPath]] random lowercase letters
  and digits>", "version": "2027.1"}}` and `"seller": {"name": "…"}` to `lfm.json`. `lfm config .
  deliverables.document` describes every key. Papers default to US Letter and A4 for `en`, A4
  elsewhere; `"papers": {"en": ["letter"], "de": ["a4"]}` sets them per language
  ([[.Document.Papers]]).

## Phase 1: the concept

```markdown
# Documents: <product name>
## Buyer
<who fills these in, when, and in which app>
- Not for: <who it does not serve>
## Promise
<one sentence: what they have done once the set is filled>
## Documents
| Document | Job | Languages |
| --- | --- | --- |
| <file name> | <what the buyer does with it> | <empty for every language, else e.g. de> |
## Look
Text font: <family>
Heading font: <family, when headings take a second one>
Accent: <#rrggbb>
## Changelog
```

The table's order is the set's order everywhere (start guide, ZIP, images); name files for what
they are (`invoice`, not `03-invoice`) and leave numbers out of titles. A document every edition
needs leaves Languages empty; one that only some markets need (a German invoice under the small
business rule, a US sales tax note) names its languages, and those editions alone carry it.

Take the faces and the accent from the product's own decisions: the page's concept.md Type and Palette
when the documents belong to the page's product, so the set reads as part of it. Families are Google
Fonts under the OFL with static regular, bold, italic and bold italic files; the accent keeps 4.5:1 on
white, which lfm checks. Office's own defaults (its palette colours, Calibri with Cambria, Aptos, or
only the system's standard sans and serif) are a warning, `office.theme`: the set would look like every
template Word starts with. One Look serves the whole set, so the documents match. Typesetting, where the
set needs it: `Paragraphs:` spaced or indented (indent for running text read in order, space for forms
and short blocks that are scanned), `Tables:` booktabs, hairline or grid (grid when cells are filled in
by hand), `Headings:` bold or regular, `Heading color:` ink or accent, `Text size:` <pt>, `Line height:`
<times the text size>, `Heading scale:` <times the level below>, `Ornament:` <one glyph for a section
break>. What Look leaves out stays at lfm's base.

## Phase 2: fonts

Put the static TrueType files of every family Look names in [[.Document.Fonts]]/, with the family's
`OFL.txt`. The Google Fonts API lists them: `curl -s "https://fonts.googleapis.com/css2?family=<Family>:ital,wght@0,400;0,700;1,400;1,700"`
(spaces in the family as `+`) prints one `.ttf` link per face; download each as `<Family>-Regular.ttf`,
`<Family>-Bold.ttf`, `<Family>-Italic.ttf`, `<Family>-BoldItalic.ttf`; lfm reads each file's
family, weight and style from the file itself, so the names only help you. lfm embeds them in every .docx
(Word, LibreOffice), Google Docs knows the family by name, and the ZIP ships the files for Pages users.

## Phase 3: the documents

One file per document and language: `[[.Document.Dir]]/en/invoice.md`, `[[.Document.Dir]]/de/invoice.md`.
The file name is the document's key in every language; its `title` is in the language and names
the file buyers get.

```markdown
---
title: Plot Fee Invoice
pages: 1
header: Riverside Allotment Society
---
::: columns 3 2
::: title
Invoice
Riverside Allotment Society
:::
+++
**Invoice no.** ==2025-117==
**Due** ==1 December 2025==
:::

| Description | Qty | Price | Amount |
| --- | --- | --- | --- |
| Plot 31, half plot, 2026 season | 1 | 48.00 | 48.00 |
| **Total due** | | | **48.00** |
```

- Front matter: `title` (names the file), `pages` (the pages it must print on; leave out when it may
  grow), `kind: ceremonial` (programs, invitations, certificates may center text), `cover: true` (no
  header or footer on page one), `header`, `footer` (`{page} / {pages}` is the default beyond one page,
  `none` for none).
- `#`, `##`, `###` are Heading 1 to 3; a new line is a new line, a blank line a new paragraph.
- `**bold**`, `*italic*`, `[link](https://…)`, lists to three levels, `- [ ]` checkboxes, `> text` a
  box for notes. A list item holds text and lists only.
- Tables: leave a column's alignment out and lfm aligns numbers right; a row starting in bold is a
  total with a rule above it. At most seven columns.
- `![alt](images/logo.png "40mm")` places a PNG or JPEG from [[.Document.Dir]]/images; give a width in
  mm or %, at least 150 dpi at that size.
- `---` alone on a line starts a new page; `* * *` is a section ornament.
- Directives: `::: title` (title line, optional subtitle line), `::: columns 1 2` (columns separated by
  a line `+++`), `::: form` (`Label: value` rows on fill-in lines), `::: signature` (one signer per
  line, up to three), `::: center` (ceremonial only). Close each with `:::`.
- Quotes, dashes and ellipses become the language's typographic ones by themselves, and numbers stay
  with their units.

Run `lfm compile` after every change and fix every finding: `document.source`, `document.fonts`,
`document.theme` and `document.package` are errors and ship nothing; `document.faces`,
`document.design`, `document.content` and `document.layout` are warnings to clear. Every compile
prints each document as Word lays it out; `document.layout` names one that runs over or under its
planned pages. `lfm dev` shows every edition page by page at `/_dev/`: read every document there.

## Phase 4: Google Docs, optional, the owner's step

Only the owner's Google account can make the masters: upload a .docx to Google Drive, open it with
Google Docs, share it as anyone with the link, viewer, and add its address to
`deliverables.document.docs` as `"en/invoice"`. The start guide and the download page then carry a
copy link. Never edit a master after selling.

## Phase 5: listing, delivery, shops

Write [[.Document.Listing]] in the product's own language, and `listing.<lang>.md` for each other
language the set is in:

```markdown
# Listing: <product name>
## Title
<the job, the buyer, Word and Google Docs; up to [[.Listing.MaxTitle]] characters>
## Description
<the buyer's situation in their words, the documents as a list, the apps, the editions (paper sizes, languages) and that nothing is shipped; at least [[.Listing.MinDescription]] characters, no links>
## Tags
- <up to [[.Listing.MaxTags]] phrases buyers type, each at most [[.Listing.MaxTag]] characters>
## Price
<19.00 USD, the page's offer>
## AI
- Text: <none | assisted | generated>
- Images: <none | assisted | generated>
- Tools: <every AI tool used, each with its model>
```

The AI section answers the shops' own questions; it is never shown to buyers. A set you drafted is
`generated`, however much it was edited; a false answer costs the owner their shop. Each shop's
guide says where the answer goes in that shop's form. Never put AI use, a disclosure or how the set
was made into a description, a title, a document or an image: `deliver.meta` refuses it in what lfm
builds, and nothing you add outside lfm is checked. Run `lfm compile` until `deliver.listing` and
`deliver.shops` report nothing.

[[.Deliver.Selling]]

- Sold through the page (`sell: page`), the report prints the download address: one ZIP per edition
  with every .docx, its print as PDF, the start guide and the fonts.
- Sold in shops (`sell: shops`), `distribution/document/` holds every ZIP, the listing images and a
  guide per shop with every field; link the live listing back to the page's offer.
- Hand the owner the README: accounts, prices, tax and uploads are theirs.
- What lfm builds is what ships. Never repack, rename or edit its ZIPs, guides or images with a
  script of your own: such a copy is unchecked and goes stale on the next compile. When lfm cannot
  express what the set needs, say so in your summary.
