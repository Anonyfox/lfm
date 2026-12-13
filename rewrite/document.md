# The document: spec

Status: designed 2026-12-13, building. Step 7 of design.md's order of work, after the printable, the
book and the spreadsheet. Inputs: Go lfm's `internal/document`, `markup`, `theme`, `office`, `ooxml`,
`typeface`, `paper` and `zipx` (about 6,000 lines, surveyed whole on 2026-12-13), and buyer and shop
research (section 2). design.md 6.6 decided the shape: Markdown in, `.docx` per document, language and
paper, edition ZIPs and prints; real styles, theme, numbering, embedded fonts; Word never needs more
pages than the print.

## 1. What a document is

A set of editable templates a buyer fills in Word, Google Docs, Pages or LibreOffice: letters, invoices
and quotes, minutes, programs, recipe pages, binders, contracts, handbooks, application sets. It sells
through the page's own checkout, Etsy, Gumroad, Payhip and Ko-fi, as one ZIP per edition (language ×
paper) holding the `.docx` files, their prints as PDF, a start guide and the fonts.

What the buyer pays for, in order:

1. **It looks finished the moment it opens, in their app.** The look lives in Word's own styles and a
   theme; layout is flowing text and borderless tables, never text boxes, tabs or empty lines; fonts are
   embedded or known to the app by name. The file matches the preview.
2. **It stays easy to change.** Typing does not break the page; every field to replace is marked; the
   set prints on the pages it promises in every app.
3. **The content is worth it.** Real-sounding sample content that adds up, and for contracts, SOPs,
   handbooks and binders, pre-written text with choices.

The agent writes the concept and one Markdown file per document and language; lfm turns the concept's
Look into a theme, writes every `.docx`, proves it against the schemas and its own print, checks the
content, and packages page and shops.

## 2. What this rests on

- **Go lfm** (survey, scratchpad `document-survey.md`): the office Markdown dialect, the Look on a
  neutral base, the `.docx` writer with theme linking, `.odttf` embedding, print HTML that mirrors Word's
  layout line for line, page, paper and font checks on the printed PDF, edition ZIPs, start guide,
  listing images and shop packages, ten rules. Proven on gastrorocket-shop sets. Its known defects are
  fixed in the port (section 11).
- **Buyer and shop research** (2026-12-13; Etsy and Reddit refuse automated reading, so complaints come
  from seller pages, forums and help centres, a sample and not a tally):
  - Prices: Etsy resumes $5–10 (bundles about $25), Creative Market Word templates $9–14; sets and
    matching suites carry the price, a lone simple page caps at a few euros. Life events (weddings) and
    one trade's kit with pre-written content sell; generic invoices and certificates are Canva's.
  - Complaints: layout drifting between Word and Google Docs (spacing defaults, substituted fonts,
    spaces and empty lines for layout, nested tables, moving page breaks); hidden layout tables and text
    boxes that are hard to edit (and break résumé parsers); Pages "may not display the formatting
    correctly"; Canva-versus-Word confusion ("a PDF with a link").
  - Compatibility: Google Docs has no text boxes (they become drawings), offers only Google Fonts and
    Noto, and documents nothing about embedded fonts: a family must be a Google Fonts family to survive
    there. Word embeds fonts whose licence allows it; Mac Word 2019 ignored embedded fonts. Pages
    converts a copy, substitutes missing fonts and drops borders, contents and watermarks. LibreOffice
    misplaces Word text boxes and spaces paragraphs differently. Styles alone, no text boxes, no nested
    tables, no spacing by hand: safest in all four apps.
  - Delivery: Etsy takes five files of 20 MB and does not list `.docx` among its types, and guest
    buyers of multi-file listings reportedly get the first file only: one ZIP per edition. Downloads do
    not work in the Etsy app. Google Docs copy links end in `/copy` on a master shared as viewer.
  - Etsy's rules from 2026-10-22: AI-made items are "Designed by a seller"; listings posted by bots, and
    AI-generated "functional guides" (recipes, plans, manuals, guides to complete a task) are banned,
    disclosed or not; previews show the real item.
  - Accessibility: Microsoft's guidance (built-in Title and Heading styles, header rows that repeat,
    alt text) is what the writer does anyway; buyers do not ask for it.

## 3. Files

```
deliverables/document/
  concept.md        # Documents: <name>; Buyer, Promise, Documents, Look, Changelog
  fonts/            static TrueType faces of the Look's families, with OFL.txt
  images/           PNG and JPEG the documents place
  en/invoice.md     one file per document and language
  de/invoice.md
  listing.md        the shop listing (deliver/shop_listing); listing.<lang>.md per other language
```

`lfm.json`'s `deliverables.document`: `sell` (page, shops, bundle), `path`, `offer`, `language`,
`version`, `papers` (by language, `{"en": ["letter"], "de": ["a4"]}`; a language it leaves out prints
on Letter and A4 for `en`, `en-US`, `en-CA` and `es-US`, A4 elsewhere), `docs` (`"<lang>/<key>"` → Google Docs master, for copy links). Top-level `seller.name`.
Language folders are the folders named as a language tag that hold Markdown; `fonts` and `images` are
reserved, any other folder is a finding (Go took any two- or three-letter folder).

### 3.1 concept.md

Go's format and checks, kept: `Buyer` with a `Not for:` line, `Promise`, a `Documents` table
(`Document | Job`, every document by file name, a job of three words or more, and an optional
`Languages` column naming the languages a document is in when not all), `Look`, optional
`Changelog`. Look lines, on a neutral base: `Text font:` (required), `Heading font:`, `Accent:`,
`Paragraphs:` spaced | indented, `Tables:` booktabs | hairline | grid, `Headings:` bold | regular,
`Heading color:` ink | accent, `Text size:` 8–14 pt, `Line height:` 1.15–1.9, `Heading scale:` 1.05–1.6,
`Ornament:` one glyph. The obsolete `Theme:` line keeps Go's message.

### 3.2 A document's Markdown: the office profile

Front matter: `title` (required; names the file), `pages` (1–500, the pages it prints on; out of range
is a finding and counts as unplanned), `kind` (flow | ceremonial; `slides` points at the deck),
`cover`, `header`, `footer` (`{page}`, `{pages}`; `none`; default `{page} / {pages}` beyond one page).

The dialect is Go's, exactly (survey §2): `#` to `###`, paragraphs with a source line break as a line
break, `**bold**`, `*italic*`, links and autolinks, code spans as text, lists to three levels, `- [ ]`
and `- [x]`, `>` boxes, GFM tables with alignment (auto aligns number columns right; a body row starting
in bold is a total), images on their own line with an `"80mm"` or `"60%"` title, `---` alone a page
break, `* * *`, `***` and `___` ornaments, `==field==`. Directives `::: title`, `::: columns [shares]`
with `+++`, `::: form`, `::: signature` (up to three signers), `::: center` (ceremonial only). Quotes,
dashes and ellipses become the language's own (en, de, fr, pl families as Go), and Go's four ties join
numbers to units, abbreviations, `§ 14`, `1. Dezember` with no-break spaces. Every refusal keeps Go's
message and hint (code blocks, raw HTML, headings past `###`, lists past three levels, inline images,
unknown directives, unclosed `:::`, malformed columns, form and signature lines).

The parser is lfm's own (design.md "Markdown"): one block parser with positions on every node and two
profiles, `book` and `office`. It lives in `lib/lang` beside the prose readers as `Lfm_lang.Markdown`;
the book's renderer runs on it as the book profile (section 10, step 5), so one parser remains.

## 4. Themes

Go's tokens, base and metrics whole (survey §3): base 10.5 pt, leading 1.42, ratio 1.25, booktabs,
ink #1E1F22, muted #5B5F66, stroke #C9CCD1, tint 0.92 (0.9 of the accent when one is given); sizes in
half points (small, h3, h2, h1, title), the line in half points, a spacing unit of a quarter line,
side margins for about 72 characters clamped to 19–40 mm, top 22 mm, bottom 24 mm, header and footer
11 mm from the edge. The print's line is the taller of the design line and the regular face's
`(winAscent + winDescent) / unitsPerEm` at the text size, as Word for Windows sets it, so a document that
fits the print fits Word, Pages and LibreOffice. Contrast errors: ink 7:1 on white, muted and accent
4.5:1, ink 7:1 on the tint. Measure: 45 to 90 characters a line on every paper. The DrawingML theme part
and the theme linking of colours, fills and fonts as Go.

## 5. Fonts

A sfnt reader of our own in OCaml (`Lfm_office.Sfnt`): family (name 16, else 1), weight and slot,
italic, `fsType` embedding bits, variable (`fvar`), win and typographic metrics, units per em, serif
class (OS/2 family class and PANOSE), mean advance over Go's sample sentence, and the cmap (formats 4
and 12) for coverage. Bounded: every offset and length checked against the file, nothing allocated
from a size the file declares. A native fuzz target.

Rules as Go (`document.fonts`): every family of the Look has a regular face in `fonts/`, static, embedding
allowed, with a licence file; warnings for a missing bold or italic, a duplicate face, and a character
the text or heading family does not draw (Go checked the text family only). Faces are embedded whole
as `.odttf` (ECMA-376 §17.8.1 obfuscation with a key derived from the family name), deflated once per
compile and shared by every `.docx`.

## 6. The writer

Our own, in OCaml, emitting every part in schema order by construction (no reordering pass). Parts,
styles, numbering, settings, font table, theme, headers and footers, images and package exactly as the
survey's §4 specifies, the details that are production lessons kept: `atLeast` line rules, kerning and
ligatures switched on, tabular figures in tables, list markers in the theme's font, Arial for the
checkbox fallback, the 6 pt spacer after every table, fields as yellow highlight (one click clears it
in every app), `compatibilityMode` 15, the language's decimal and list separators, ZIP entries with
version 2.0 and a date (Word refuses otherwise). Deterministic: same input, same bytes, and an unchanged
`.docx` is reused from the previous compile by its key.

## 7. Verification, in every compile

1. **Schemas.** Every XML part against ECMA-376 and the Microsoft extensions through libxml2 (`wml.xsd`,
   `dml-*`, the package schemas), as the spreadsheet: what Word refuses as unreadable content is an
   error before anything ships.
2. **The package.** Content types for every part, every relationship target present, ids unique, every
   `r:id` resolving, font keys matching their parts, ZIP entry versions and dates.
3. **The print.** The document laid out by Blitz at its paper with the theme's real fonts (the print
   HTML mirrors the `.docx` line for line, survey §5) and cut into pages by the book's paginator, with
   the running header, the footer's `{page}` and `{pages}`, the cover page bare. Every compile. Findings
   (`document.layout`): more or fewer pages than `pages` plans, another paper size, text set in a font
   other than the theme's (a missing glyph). Half a millimetre less measure than Word, as Go.
4. Word, LibreOffice and Pages are not run: no external program in lfm's path (design.md). The rule that
   keeps the print the tallest of the apps stands in for them, and the owner can open a file.

## 8. Outputs

- **Per edition** (language × paper): `<Title>.docx` per document; `PDF/<Title>.pdf` (the print, with
  no field highlight: it shows the finished look); the start guide `Start here.pdf` in the edition's
  language; `Fonts/` with every face and its licence. One ZIP `<slug>-<edition>.zip`. Two documents
  with one title are a finding, not an overwrite.
- **Start guide**: Go's content (the documents; open in Word, Google Docs with the copy link when
  linked, Pages, LibreOffice; fill in and clear highlights; restyle through styles; print at 100 % on
  the edition's paper; licence; seller and version), printed by lfm's engine, in en, de, fr and es
  (others fall back to English), as the spreadsheet's.
- **Download page** at the path when sold on the page: copy links first, then one ZIP per edition.
- **Listing images** (3000 × 2250 JPEG) from the real first pages: the first document alone under its
  title, all documents together, each further document, and a works-with image (Word, Google Docs,
  Pages, LibreOffice; editions; fonts included). Every compile, memoized by content, as the
  spreadsheet's.
- **Shop packages** through `Lfm_deliver.Shops`: every edition ZIP, the images, a guide per shop and a
  README with the Google Docs step to decide once. A listing per language (`listing.<lang>.md`).
- **Preview** at `/_dev/` while developing: every edition's documents page by page, from the print.

## 9. Checks (rule ids)

Errors: `document.config`, `document.fonts`, `document.source`, `document.theme` (contrast and
measure), `document.package` (sections 7.1 and 7.2). Warnings: `document.concept`, `document.faces`
(missing bold or italic, duplicate faces, characters a family does not draw), `document.design`
(tables, alignment, dpi), `document.content`, `document.layout`. Shared:
`deliver.path`, `deliver.leak`, `deliver.meta`, `deliver.listing`, `deliver.shops`, `deliver.seller`
(`document.listing` and `document.channels` until 2026-12-13). Go's fonts and design
rules mixed both severities; each is two rules here, so no rule picks a severity per finding.
Messages as Go's (survey §6) except where section 11 changes them. `document.content` keeps Go's filler,
shouting, emoji and no-fields warnings; `deliver.meta` errors on AI, how it was made, hedges ("not legal
advice", "consult a lawyer"), invented-people notices and drafting leftovers in every document of every
language. Go's skill told agents to put a no-legal-advice line in contracts; that line is now refused,
and the skill says so.

## 10. Order of work

1. `Lfm_lang.Markdown`, office profile, with Go's markup tests and fuzz targets.
2. `Lfm_office`: `Sfnt` (with obfuscation), `Theme` (Look, metrics, contrast, DrawingML), `Paper`.
3. `lib/document`: `Plan`, `Source`, `Docx` (parts and package), `Print` (HTML, paginator, page
   checks), `Verify` (schemas, package), `Document_rules`, `Deliverable` (editions, ZIPs, guide,
   download page, images, shops); compile integration; `lfm config` schema; `lfm-document` skill.
4. Budget and bench: a set of three documents in two editions under 150 ms per compile, prints
   included; each test 50 ms unless it names its budget.
5. ~~The book's renderer on `Lfm_lang.Markdown`'s book profile; `lib/book/markdown.ml` goes.~~ Done
   (2026-12-13): `Lfm_lang.Markdown.Book.render`; one parser remains (design.md "Markdown").
6. Unsupervised Codex trials from `lfm init`, fixed until clean.

## 11. Changed from Go

- Prints by Blitz and the paginator in every compile, not Chrome on `--release`; no LibreOffice or
  Word runs (7.4).
- Ties no longer hide number columns: the number pattern takes no-break spaces, so `12 %` and `75 €`
  align right and the left-alignment warning fires (Go defect).
- French guillemets hold narrow no-break spaces, never ordinary ones.
- An ornament glyph is drawn when the text face covers it (Go only knew its own symbol list); only one
  glyph is accepted.
- A heading in a box is a `Quote` paragraph in both the `.docx` and the print; images inside columns
  and boxes are sized to their container in both; the dpi check uses the real printed width; the last
  column gets no gutter subtracted.
- `pages` out of range, an unclosed `:::` (the rest still parsed after the finding), duplicate titles
  and folders that are no language are findings, not silent.
- The heading family's coverage is checked too; PDFs print without the field highlight.
- Rule help speaks of documents only (Go's still described decks and named themes).
- No in-document disclaimers (`deliver.meta`); the listing's AI section answers shops' forms only.

## 12. The first trial (2026-12-13, Codex, unsupervised, from `lfm init`)

Brief: a wedding photographer's starter kit, English on US Letter and German on A4, for Etsy and
Gumroad, drafted with AI and declared honestly. Result: eight documents per edition, 0 errors, the
ZIPs, prints, guides, ten listing images per edition and the shop guides. What it found, all fixed:

| Found | Cause | Fixed |
| --- | --- | --- |
| A packaging script put "drafted with AI using OpenAI Codex" into the Gumroad and Etsy descriptions | The guides said nothing about where AI use goes, so the agent declared it where buyers read | Every shop guide (documents, printables, spreadsheets) states the declared use for the shop's own questions and that nothing about it goes into what buyers read; the skill says never to repack lfm's output |
| Filler documents ("small", "small-final") so both languages had the same files | Every language had to hold every document | An optional `Languages` column in the concept |
| An English A4 edition nobody asked for | `papers` served every language | `papers` by language |
| Bold text in tables set with wide gaps | Tabular figures on every cell; Lora's bold tabular set widens the space | Tabular figures in number columns only, in the .docx and the print |
| The listing format and `lfm config .` were missing from the skill; fonts renamed with `strings` | Skill gaps | The skill shows the listing, the command, and that lfm reads a face's family from the file |

## 13. The second trial (2026-12-13, same brief, fresh `lfm init`)

"The Wedding Correspondence Kit": six documents in English on US Letter, eight in German on A4 (an
advance invoice and a small-business invoice in German only, through the Languages column), every
document on one page, 0 errors. Nothing about AI in any description, title, document or image; every
shop guide carries the declared use for the shops' own questions. The agent wrote a separate note
proposing description wording, citing Etsy's Creativity Standards: the owner's decision of
2026-12-13 keeps AI use out of every description, Etsy's included, and the guides say so.

What it showed: a set sold in shops repainted its twenty listing images in every new process (1.6 s
of a 1.65 s compile). Listing images of every deliverable are now kept by content in `.lfm/listing`
(`Lfm_deliver.Painted`, swept after a full build), as design 6.6 decided: an unchanged set compiles
in about 0.3 s.
