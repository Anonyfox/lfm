open Lfm_base

let config =
  Rule.define "paper.config" "A paper in deliverables/paper is configured in lfm.json."
    ~help:
      "Errors when deliverables/paper exists but lfm.json has no deliverables.paper, when it sells \
       on its page without a download path of at least 16 lowercase letters, digits and single \
       hyphens or with one a page of the site uses, when style names a citation style other than \
       apa, ieee, vancouver, chicago and nature, when paper names a paper other than a4 and \
       letter, when columns is not 1 or 2, or when offer names no offer in offers. The path is the \
       only lock on the files."

let concept =
  Rule.define "paper.concept" ~severity:Severity.Warning
    "deliverables/paper/concept.md plans the thesis, kind, outline, evidence and look."
    ~help:
      "Warns for missing or misplaced sections, a Thesis shorter than one claim, a Kind other than \
       empirical, review, systematic-review, position and whitepaper, an Outline that is not a \
       table of Section, Argument and Words with a whole number of words a row, an Evidence \
       section that names no data or source, and Look lines lfm cannot read. The concept plans the \
       argument and the evidence the paper rests on; every section is written against its row."

let source =
  Rule.define "paper.source" "paper.md parses: front matter, sections, math, captions and notes."
    ~help:
      "Errors for front matter lfm cannot read, without a title or with an author without a name, \
       an author's placeholder name, affiliation or reserved email address, an ORCID whose check \
       digit is wrong, headings deeper than ###, section labels that do not start with sec:, \
       display formulas without a closing $$ or with text after it, a chart fence that is not \
       closed, caption lines under no table, images inside a paragraph, footnotes referred to but \
       not defined, defined but never referred to or defined twice, and brackets that mix \
       citations and cross-references. A paper that does not parse ships nothing."

let references =
  Rule.define "paper.references" "Every reference is real, cited, verified and complete."
    ~help:
      "Errors when a citation names no entry in references.bib, an entry is never cited, a cited \
       entry has no record in references.lock or its title, first author or year differ from the \
       record, the work was retracted, or an entry lacks a field its type needs (an article its \
       journal, a book its publisher). Invented references are the worst failure of a written \
       paper: lfm paper cite fetches each work's record from Crossref, arXiv or OpenAlex and \
       writes the entry and its record; compile reads the lock and never fetches."

let fonts =
  Rule.define "paper.fonts"
    "The Look's fonts are in deliverables/paper/fonts: static, embeddable and licensed."
    ~help:
      "Errors when a family the Look names has no regular face in deliverables/paper/fonts, a face \
       is a variable font, cannot be read or forbids embedding, or the folder has no licence file. \
       The PDF embeds every face it sets, and the HTML version serves them."

let faces =
  Rule.define "paper.faces" ~severity:Severity.Warning
    "The Look's families have every style and draw every character the paper uses."
    ~help:
      "Warns when a family has no bold face, the text family has no italic, a weight and style has \
       two files, or the paper uses a character the text or heading family does not draw: a reader \
       sees another font fill it in."

let structure =
  Rule.define "paper.structure"
    "The paper has its kind's sections in order, an abstract, keywords and its statements."
    ~help:
      "Errors when a section the kind requires is missing or out of order (IMRaD for an empirical \
       paper, PRISMA 2020 for a systematic review), the abstract has fewer than 150 or more than \
       250 words (an executive summary more than 300), there are fewer than 3 or more than 8 \
       keywords, the paper names no author, there are several authors or an email but none is \
       marked corresponding with an email, or an empirical paper does not state data availability, \
       funding and conflicts of interest. Length is paper.length's."

let length =
  Rule.define "paper.length" ~severity:Severity.Warning
    "The paper is as long and as cited as its kind, each section as its Outline row plans."
    ~help:
      "Warns when the body is shorter or cites fewer references than its kind needs, or a \
       section's words are far off its Outline row. Reviewers and readers judge a paper's weight \
       by its kind first; write what is missing, or change the Outline row if the plan changed."

let figures =
  Rule.define "paper.figures"
    "Figures, tables and equations are numbered, captioned and called out before they appear."
    ~help:
      "Errors when a cross-reference names no label, a label is defined twice, a figure, table or \
       equation is never called out or appears before its first callout, a figure or table has no \
       caption, a figure's image or a chart's data file is missing, or a chart names a column its \
       data file does not have. Numbers follow the order of first callout, as journals number \
       them. Resolution is paper.figure-resolution's."

let figure_resolution =
  Rule.define "paper.figure-resolution" ~severity:Severity.Warning
    "Every raster figure prints sharp at its width in the column."
    ~help:
      "Warns when a raster figure has fewer than 300 pixels per inch at the width it takes in the \
       column: print shows the pixels. Export it wider, or as SVG."

let writing =
  Rule.define "paper.writing" ~severity:Severity.Warning
    "The paper reads as its authors wrote it: defined terms, exact statistics, cited claims."
    ~help:
      "Warns for abbreviations used before they are defined, statistics not written as APA 7 \
       writes them (an exact p value, no leading zero for values that cannot exceed 1, confidence \
       intervals in brackets), the tells of generated text every deliverable's prose is read for \
       (stock phrases, words that grew far more frequent in papers since chatbots wrote them, \
       constructions repeated), and sentences in the introduction and discussion that make a claim \
       with no citation. Hedging that states real uncertainty stays."

let layout =
  Rule.define "paper.layout" ~severity:Severity.Warning
    "Every page of the PDF holds its text, floats and footnotes within its margins."
    ~help:
      "Warns where a line runs past the text block, a figure or table could not be placed after \
       its callout, a footnote does not fit on the page that refers to it, or a face is not \
       embedded. The PDF is proven page by page, as every print lfm makes."

let design =
  Rule.define "paper.design" ~severity:Severity.Warning "Charts and tables show the data plainly."
    ~help:
      "Warns for charts with more than six series, bars for samples under 20 points where the \
       points themselves belong, pie charts, axes without units, error bars the caption does not \
       define, and tables wider than the text block. A reader judges the evidence by the figure \
       before the text."
