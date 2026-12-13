---
name: lfm-paper
description: Plans, writes and ships a scientific paper or research whitepaper as the deliverable of an lfm project - deliverables/paper/concept.md with the thesis, kind, outline and evidence, every reference fetched from its registry with lfm paper cite and verified on each compile, charts drawn from the data files, numbered sections, figures, tables and equations, citations in APA, IEEE, Vancouver, Chicago or Nature style, and the PDF and HTML version lfm compile builds behind a download page buyers reach after paying. Use when the product sold is a paper, a study, a report with its evidence or a whitepaper, or when asked to outline, write, cite, chart or finish one. Not for the sales page, books and guides, slide decks or documents a buyer fills in; those have their own skills.
license: MIT
compatibility: Needs lfm; lfm paper cite needs the network once per reference, compile never does. Fonts come from Google Fonts. Works unsupervised.
---

# Write and ship a paper with lfm

A paper is worth its price when every claim rests on evidence a reader can check: real references
that say what they are cited for, methods precise enough to repeat, results with their numbers and
intervals, charts drawn from the data. The worst failure of a written paper is an invented
reference; lfm makes that impossible by fetching every reference's record from its registry and
checking the entry against it on every compile. The argument, the evidence and the writing are yours.

## Rules that always hold

1. **The concept is the brief.** [[.Paper.Concept]] plans the thesis, the outline and the evidence;
   when the argument changes, change the concept first, with a Changelog line.
2. **Every reference through `lfm paper cite`.** Never type a BibTeX entry by hand, never cite from
   memory: run `lfm paper cite <DOI, arXiv id, ISBN or address>` for each work and cite the key it
   prints. A work lfm cannot fetch cannot be cited; find another source for the claim.
3. **Read what you cite.** Open the work (its abstract at least, the section you rely on when you
   cite a detail) and cite it only for what it says. A real reference cited for a claim it does not
   make is as bad as an invented one.
4. **Data you have, not data you wish for.** Numbers come from data files in `data/` that you
   collected, computed or took from a cited source, never invented; the methods say how.
5. **No disclaimers, no word about how the paper was made.** `deliver.meta` refuses them. State
   uncertainty where the evidence is thin ("may", "suggests", a limit named): that is science, and
   lfm keeps it.
6. **Ask the owner** who the authors are (with affiliations, ORCIDs and emails where they have
   them), the funding and the conflicts of interest; never invent a person, a grant, an affiliation
   or an address. Without an answer, the seller's organisation is the author: its name exactly as
   `seller.name` in `lfm.json`, with `organization: true` and nothing else. No other organisation
   may stand as the author, never the project's folder name; without a `seller.name`, ask the owner
   for it. lfm refuses placeholder names and reserved addresses.

## Before you start

- Add `"deliverables": {"paper": {"path": "<at least [[.Deliver.MinPath]] random lowercase letters
  and digits, or a readable name when it is free>", "style": "<[[.Paper.Styles]]>"}}` to
  `lfm.json` (`sell`: Phase 6). `lfm config . deliverables.paper`
  describes every key: `paper` ([[.Document.Papers]]; by the language without it), `columns` (1 or
  2), `review` (true numbers the lines for a review copy), `version`, `language`, `offer`.
- Pick the style of the venue or field the paper follows; it sets the citations, the reference list
  and where captions go.

## Phase 1: the concept

```markdown
# Paper: <working title>
## Thesis
<the claim the paper argues, in one paragraph: what is true, for whom, why it matters>
## Kind
<[[.Paper.Kinds]]>
## Outline
| Section | Argument | Words |
| --- | --- | --- |
| <heading> | <what the section shows or claims> | <planned words> |
## Evidence
- <each data file, how it was made, and the key sources the claims rest on>
## Look
Text font: <family>
Heading font: <family, when headings take a second one>
Accent: <#rrggbb, for links only>
## Changelog
```

The kind sets the sections lfm requires, in order, as `#` headings:

- `empirical`: Introduction, Methods, Results, Discussion (Conclusion may follow), and the
  statements Data availability, Funding and Conflicts of interest as unnumbered sections.
- `review`: Introduction (the scope), Selection (how works were found and chosen), the themes under
  headings of their own, Open problems.
- `systematic-review`: PRISMA 2020: Introduction, Methods (with Eligibility criteria, Information
  sources, Search strategy, Selection process, Data collection process, Risk of bias assessment,
  Synthesis methods), Results (with Study selection, Study characteristics, Risk of bias in studies,
  Results of syntheses), Discussion, and Registration and protocol, Data availability, Funding,
  Conflicts of interest.
- `position`: Introduction (the thesis), Background, the argument under headings of its own,
  Counterarguments, Recommendations.
- `whitepaper`: an executive summary of at most 300 words in place of the abstract (a leading
  `## Executive summary` section, or `abstract:` in the front matter, never both), Problem, Approach,
  Evidence, Recommendations, and a Methodology section in the appendix.

Look: a text family made for long reading, in regular, bold, italic and bold italic; a heading
family only when the paper needs a second voice. Families are Google Fonts under the OFL; put their
static TrueType files and `OFL.txt` in [[.Paper.Fonts]]/. The accent colours links and keeps 4.5:1
against white.

## Phase 2: sources

For each source the outline needs: find it (the publisher's page, Crossref, arXiv, a review's
reference list), read the part you rely on, then run `lfm paper cite <id>` in the project with its
DOI, arXiv id or ISBN (a book, from Open Library), or the address of the report, standard or web
page itself (grey literature: national pilot reports, agency statistics, standards). It writes the
entry to `references.bib` and the record to `references.lock`, and prints the key. A document that
does not state its title or year is refused with what to pass: read it, then add `--title`,
`--year`, `--author "Family, Given"` (an organisation without a comma) or `--publisher` as the
document gives them; what the document itself does not state is recorded as supplied, not
verified. Cite it as `[@key]`, `[@key, p. 12]`, `[@a; @b]`, or `@key` in running text. Never edit
either file by hand: compile checks every cited entry against its record and refuses retracted
works. Numbers you transcribe from a report into `data/` come with the report cited where they are
used.

How much a paper needs, by kind, at least: words in the body, [[.Paper.MinWords]]; cited
references, [[.Paper.MinRefs]]. Plan the Outline's words to add up to it; each section may stray
[[.Paper.Tolerance]]% from its row before lfm warns.

## Phase 3: data and charts

Put each data set in `data/` as CSV: a header row, one value per column, numbers with a point.
Draw charts from it in the paper:

````markdown
```chart
type: dot
data: data/<file>.csv
x: <column>
y: <column>
error-kind: ci95
x-label: <quantity (unit)>
y-label: <quantity (unit)>
```
: <What the chart shows; what the dots and bars are, with n.> {#fig:<name>}
````

Types: bar, dot, box, line, scatter, histogram, heatmap. Show the points of small samples (dot or
box), not bars; give every numeric axis its unit; define error bars in the caption. Pictures you
made go in `images/` (PNG or JPEG at 300 dpi at the width they print, or SVG) as
`![Caption.](images/<file>.png){#fig:<name>}`.

## Phase 4: writing

`[[.Paper.Dir]]/paper.md` holds the front matter and the article:

```markdown
---
title: <title>
short-title: <for the running head>
authors:
  - name: <a person's name, or an organisation's with organization: true>
    affiliation: <institution, city, country; optional>
    orcid: <0000-0000-0000-0000; optional>
    email: <address; then corresponding: true, as for one of several authors>
    corresponding: true
date: <date>
keywords: [<3 to 8 terms>]
abstract: >
  <150 to 250 words: background, methods, results with their numbers, conclusion>
---

# Introduction {#sec:intro}
```

- `#` sections are numbered 1, 1.1, 1.1.1; `{-}` leaves one unnumbered; `{#sec:<name>}` labels it.
- Math as LaTeX: `$…$` inline, `$$…$$ {#eq:<name>}` displayed and numbered.
- Tables with a caption line `: <Caption.> {#tbl:<name>}` above them; numbers align by themselves.
- Cross-references `@fig:<name>`, `@tbl:<name>`, `@eq:<name>`, `@sec:<name>` become numbered
  callouts. Call out every figure and table before it appears; lfm numbers them in that order and
  floats each to the top of a page after its callout.
- Footnotes `[^1]` with `[^1]: …` on one line; appendices after `# Appendix {#appendix}`.
- Write as the field writes: define each abbreviation at its first use, the full term followed by
  the abbreviation in parentheses; report exact statistics with effect sizes and 95% confidence
  intervals in brackets (in APA, p = .03 and p < .001, no leading zero on p and r); cite every claim
  of what research shows; let the discussion interpret, not repeat the results; name the limits.
- lfm warns on the words chatbots made frequent in papers and on stock phrases of generated text;
  say plainly what the work does.

## Phase 5: compile until it reports nothing

Run `lfm compile` after every change. `paper.source`, `paper.references`, `paper.fonts`,
`paper.structure` and `paper.figures` are errors and ship nothing; clear every `paper.length`,
`paper.figure-resolution`, `paper.writing`, `paper.design`, `paper.layout` and `paper.faces` warning, and every `deliver.meta` error. `lfm dev`
shows the web version and the print at `/_dev/`; look at the PDF's pages as a reader would.

## Phase 6: delivery

[[.Deliver.Selling]]

A paper is the freebie that brings readers to what is sold: `"sell": "free"` with a readable `path`
gives it a public page Google Scholar reads (its citation tags are lfm's), linked from the page.
Either way the download page has the title, authors, date, version and abstract, the PDF, the HTML
version with linked citations, and `references.bib`; sold through the page, point the checkout's
success URL at it. What lfm builds is what ships; never edit the PDF or the page
with a tool of your own. When lfm cannot express what the paper needs, say so in your summary.
