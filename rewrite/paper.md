# The paper: spec

Status: designed and built 2026-12-13. A deliverable the owner added to step 7 before the bundle: a
scientific paper or research whitepaper, steerable toward a thesis but written, cited and typeset by the
conventions of a journal article or a preprint. Not a product designed around a buyer: the concept
plans the argument and the evidence, not an audience. Inputs: research on paper conventions and on
tooling (2026-12-13, section 2); the book's paginator, the office Markdown, the document's fonts and
Look, the deliverables' delivery.

Decided by the owner (2026-12-13): new dependencies RaTeX (math layout), pulldown-latex (MathML),
hayagriva with biblatex and citationberg, and CSL style files; references verified online by a command,
compile offline; a gated download like the other deliverables; outputs a PDF and an HTML version.

## 1. What a paper is

One article: title, authors and affiliations, abstract and keywords, numbered sections, figures, tables
and equations numbered and cross-referenced, citations formatted in one style with every reference
real, back matter (acknowledgments, contributions, funding, conflicts, data availability), appendices.
Five kinds, each with its standard outline: `empirical` (IMRaD), `review` (scope, selection, themes,
open problems), `systematic-review` (PRISMA 2020), `position` (thesis, background, argument,
counterarguments, recommendations), `whitepaper` (executive summary, problem, approach, evidence,
recommendations, methodology appendix).

What makes it worth reading, in order:

1. **Every reference is real and says what it is cited for.** The worst failure of AI-written papers is
   invented references (55 % of GPT-3.5's and 18 % of GPT-4's in Walters & Wilder 2023; 100 in accepted
   NeurIPS 2025 papers). lfm verifies each one against its registry record.
2. **The evidence carries the claims**: methods with n, versions, parameters and dates; results with
   effect sizes and intervals; charts drawn from the data files; claims cited or shown.
3. **It reads and looks like a paper**: the conventions of the field, set as a journal sets them.

## 2. What this rests on

- **Conventions** (research 2026-12-13, sources in the scratchpad notes): IMRaD and its variants;
  abstract 150–250 words (Nature's summary at most 200); keywords; CRediT's 14 roles; ICMJE's
  conflict and data-sharing statements; APA 7 numbers and statistics (exact p to two or three
  decimals, *p* < .001, no leading zero for values that cannot exceed 1, 95% CI [LL, UL]);
  abbreviations defined at first use; figures and tables numbered in order of first callout, called
  out before they appear, captions per style (APA above both; IEEE and LaTeX figure below, table
  above); equations numbered at the right; DOIs as `https://doi.org/…`; booktabs tables, numbers
  aligned; 45–75 characters a line; justified and hyphenated; floats at the top of a page after
  their callout; running heads; footnotes at the page foot.
- **Figures**: Nature's figure guide (text 5–7 pt sans in figures, 0.5–1 pt lines, vector), Wong's
  colour-blind safe palette, Weissgerber 2015 (show the points of small samples, not bars), axis
  labels with units, error bars defined in the caption with n.
- **AI tells**: fabricated references; excess vocabulary (Kobak et al. 2025: "delves" 28×,
  "underscores" 13.8×, "showcasing" 10.7×); chatbot leftovers; vague methods; uniform hedging; a
  discussion that restates the results.
- **Tooling** (research 2026-12-13): Blitz has no MathML layout (upstream offer #1463 not merged) and
  no multi-column; inline SVG text is outlined by the painter. RaTeX (KaTeX in Rust, MIT) lays math
  out into a display list of glyphs, lines and rects; hayagriva formats any CSL style from BibTeX;
  plotting crates fit neither the theme nor determinism.

## 3. Files

```
deliverables/paper/
  concept.md          # Paper: <working title>; Thesis, Kind, Outline, Evidence, Look, Changelog
  paper.md            the article, front matter and body in one file
  references.bib      BibTeX, written by `lfm paper cite`
  references.lock     the verified records `lfm paper cite` fetched, one per key (JSON)
  data/               CSV the charts are drawn from
  images/             PNG, JPEG or SVG figures
  fonts/              static faces of the Look's text family, with OFL.txt
```

`lfm.json`'s `deliverables.paper`: `sell` (page), `path`, `offer`, `language`, `version`, `style`
(apa | ieee | vancouver | chicago | nature), `paper` (a4 | letter; default by language), `columns`
(1 | 2), `review` (true: line numbers for a review copy).

The concept: `Thesis` (the claim the paper argues, one paragraph), `Kind`, `Outline` (`Section |
Argument | Words`, in order), `Evidence` (the data and the sources it rests on), `Look` (text font,
heading font, accent; the document's Look lines), `Changelog`.

## 4. The paper's Markdown

The office profile of `Lfm_lang.Markdown` with a paper profile, in the syntax agents already know from
Pandoc:

- Front matter: `title`, `short-title`, `subtitle`, `authors` (a list: name, affiliation, ORCID,
  email, `corresponding: true`), `date`, `version`, `keywords`, `abstract` (or a leading `## Abstract`
  section; `## Executive summary` for a whitepaper).
- `#` sections numbered 1, 1.1, 1.1.1 (unnumbered with `{-}`), `{#sec:id}` labels.
- Citations `[@key]`, `[@key, p. 12]`, `[@a; @b]`, `@key` in running text; cross-references `@fig:id`,
  `@tbl:id`, `@eq:id`, `@sec:id`, written as "Fig. 2", "Table 1", "Eq. (3)", "Section 4" in the
  paper's language.
- Math `$…$` inline and `$$…$$ {#eq:id}` display, LaTeX (KaTeX's coverage: amsmath environments,
  matrices, `\tag`).
- Figures `![Caption.](images/x.png){#fig:id}`; charts as a fenced block ```` ```chart ```` with a
  small spec (type, data file, x, y, error, group, axis labels with units) and its caption and label;
  tables with a caption line `: Caption. {#tbl:id}` and numbers aligned on the decimal point.
- Footnotes `[^n]` at the page foot; appendices after `# Appendix {#appendix}`.
- Typography as every deliverable: the language's quotes, dashes, ties; plus the minus sign in
  numbers, thin spaces in units.

## 5. Typesetting

The book's paginator, extended (one change makes the rest possible: a page is assembled from several
slices of the laid-out column, not one):

- Single column (preprint) by default, `columns: 2` for the conference look: the body laid out at
  column width and cut into two slices a page; title, authors and abstract full width.
- Footnotes at the foot of the page that references them.
- Figures and tables float to the top of the page after their first callout, in order.
- Running heads (short title, authors), page numbers, line numbers for a review copy.
- Math: RaTeX lays each formula out; Blitz holds its box; the PDF writer draws its glyphs as real,
  subset, selectable text in the KaTeX fonts (MIT), its rules as fills. The HTML version carries MathML
  from pulldown-latex, which browsers lay out.
- Charts: lfm's own generator in OCaml (bar with error bars, dot and box for small samples, line,
  scatter with fit, histogram, heatmap): marks as SVG, labels as HTML text in the paper's sans or
  text face, Wong's palette, deterministic.
- References formatted by hayagriva in the configured CSL style; DOIs as links.
- Hyphenation by hypher, justified text, widows and orphans of 2 as the book.

## 6. Verification, in every compile

1. **References** (`paper.references`, errors): every citation has an entry; every entry is cited;
   every cited entry has a verified record in `references.lock` whose title, first author and year
   match it; no retracted work (the record's Crossref `update-to`); complete fields per type.
2. **Structure** (`paper.structure`): the kind's sections in order; abstract 150–250 words (summary
   ≤ 200 for a whitepaper's executive summary at most 300); 3–8 keywords; empirical papers state data
   availability, funding and conflicts; authors with affiliations. Length (`paper.length`,
   warnings): the body and its references against the kind, each section against its Outline row.
3. **Figures, tables, equations** (`paper.figures`): numbered in order of first callout, each called
   out before it appears and at least once, each with a caption; charts' data files exist and hold the
   columns named; axes with units; error bars defined in the caption; no 3D.
4. **Writing** (`paper.writing`, warnings): abbreviations defined at first use; statistics written as
   APA 7 (exact p, no leading zero, CI brackets); the tells of generated text every deliverable's
   prose is read for (`Lfm_lang.Tells`: stock phrases, the excess vocabulary marked in it,
   constructions repeated); sentences in the
   introduction and discussion that make a claim with no citation; `deliver.meta` (no AI mention, no
   disclaimers; epistemic hedging stays allowed); copy.machine as the nonfiction book.
5. **Print** (`paper.layout`): every page within its margins, floats placed, no overfull lines,
   fonts embedded; the PDF proven page by page as every print.

## 7. Outputs

A gated download (as every deliverable's `sell: page`): the PDF, the HTML version (with MathML and the
figures), and the BibTeX of its references, behind the unlisted path; the download page names the
paper, its authors, date and version. Preview at `/_dev/`. Since 2026-12-14 a paper may also be free
(`sell: free`, rewrite/bundle.md 2): the same files on a public page with Google Scholar's
`citation_*` tags and `ScholarlyArticle` JSON-LD; or a unit of a bundle.

## 8. The command

`lfm paper cite <doi | arXiv id | URL>` fetches the work's record (Crossref for DOIs, arXiv's API for
arXiv ids, OpenAlex as a fallback and for retractions), writes its BibTeX entry to `references.bib`
under a key it prints, and its record to `references.lock`. It is the only network access; compile
reads the lock and never fetches. A reference whose record cannot be fetched cannot be cited.

## 9. Rules

Errors: `paper.config`, `paper.source`, `paper.references`, `paper.fonts`, `paper.structure` (missing
required sections), `paper.figures` (unresolved labels, missing data). Warnings: `paper.concept`,
`paper.faces`, `paper.length`, `paper.figure-resolution` (a raster figure under 300 dpi in the
column), `paper.writing`, `paper.layout`, `paper.design` (charts and tables: too many series,
bars for small samples, pie charts). Shared: `deliver.path`, `deliver.leak`, `deliver.meta`.

## 10. Order of work

1. Native: RaTeX layout and glyph drawing in the PDF writer; pulldown-latex MathML; hayagriva
   formatting from BibTeX; OCaml bindings.
2. Native: the paginator's multi-slice pages: footnotes, floats, two columns, running heads with the
   section, line numbers.
3. `Lfm_lang.Markdown` paper profile; `lib/paper`: `Plan`, `Front`, `Bib` and the lock, `Cite` (the
   command), `Chart`, `Html` (print and web), `Checks`, `Paper_rules`, `Deliverable`; compile; the
   `lfm-paper` skill.
4. Bench: a 6,000-word empirical paper with 30 references, 4 charts, 3 tables and 10 equations under
   1000 ms, printed and proven.
5. Unsupervised Codex trials from `lfm init`.

## 11. The trials (2026-12-13, Codex, unsupervised, from `lfm init`)

Brief: a research paper arguing that a four-day week at unchanged pay keeps or raises output in
knowledge work, on the national pilots and the peer-reviewed analyses, counter-evidence treated
fairly; English, A4.

- **First**: a five-page review with four journal references and no error. The pilot reports carry no
  DOI, so the agent transcribed their numbers and could not cite them; it invented an affiliation and
  a `.invalid` address; the stop hook asked for sales-page research. Fixed: `lfm paper cite` takes
  any report or web page and ISBNs, verified from the document itself; one person or organisation
  is an author, placeholders are errors; a paper needs no page; length, references and outline by
  kind warn.
- **Second**: ten pages, ten verified references including the UK, Iceland and Portugal reports. Found:
  the executive summary printed twice and numbered 0.1; a year axis as "2,016.0"; parallel cites
  lost a reference; the project folder's name as the organisation author; two report pages' dates
  missed. All fixed: the organisation author must be the seller the owner named.
- **Third**: ten pages under the organisation the brief named, ten verified references, two charts
  and a table, 0 errors, no AI tells. Left: the untouched starter page's first-screen warning, which
  is right while the page is unfinished.
