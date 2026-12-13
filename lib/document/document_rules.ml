open Lfm_base

let config =
  Rule.define "document.config" "Documents in deliverables/document are configured in lfm.json."
    ~help:
      "Errors when deliverables/document exists but lfm.json has no deliverables.document, when it \
       sells on its page without a download path of at least 16 lowercase letters, digits and \
       single hyphens or with one a page of the site uses, when papers names a paper other than a4 \
       and letter, or when offer names no offer in offers. The path is the only lock on the files."

let docs =
  Rule.define "document.docs" ~severity:Severity.Warning
    "Every Google Docs master in deliverables.document.docs is a document link."
    ~help:
      "Warns when an entry of deliverables.document.docs is not the address of a Google Docs \
       document (https://docs.google.com/document/d/…) or names no document of the set as \
       \"<language>/<document>\". The start guide and the download page turn each into a link that \
       makes the buyer a copy; a wrong one sends them nowhere."

let concept =
  Rule.define "document.concept" ~severity:Severity.Warning
    "deliverables/document/concept.md plans the buyer, promise, documents and look."
    ~help:
      "Warns for missing or misplaced sections, a Buyer without \"Not for:\", a Documents table \
       that does not list every document by file name with its job, a document file the table does \
       not plan, and Look lines lfm cannot read. The concept is the brief every document is \
       written against, and its Look sets one style for the whole set."

let fonts =
  Rule.define "document.fonts"
    "The Look's fonts are in deliverables/document/fonts: static, embeddable and licensed."
    ~help:
      "Errors when a family the Look names has no regular face in deliverables/document/fonts, a \
       face is a variable font, cannot be read or forbids embedding, or the folder has no licence \
       file. Word and LibreOffice show the faces embedded in each .docx, Google Docs knows Google \
       Fonts families by name, and Pages users install the files the ZIP ships: every face is a \
       static TrueType file of a Google Fonts family, with its OFL.txt."

let faces =
  Rule.define "document.faces" ~severity:Severity.Warning
    "The Look's families have every style and draw every character the documents use."
    ~help:
      "Warns when a family has no bold face, the text family has no italic, a weight and style has \
       two files, or a document uses a character the text or heading family does not draw: apps \
       fill it in from another font, which shows."

let source =
  Rule.define "document.source" "Every document parses and every language has every document."
    ~help:
      "Errors for front matter lfm cannot read or without a title, a pages count that is none, \
       unknown or unclosed ::: directives, centered text outside ceremonial documents, headings \
       deeper than ###, lists deeper than three levels, raw HTML, code blocks, images that are \
       missing, outside images/ or not PNG or JPEG, a folder that is no language, two documents of \
       one language with the same title, and a language that lacks a document the concept plans. A \
       document that does not parse ships nothing."

let theme =
  Rule.define "document.theme" "The Look reads well on every paper."
    ~help:
      "Errors when the ink falls below 7:1 on white or on the tint, the muted color or the accent \
       below 4.5:1 on white, or a body line holds fewer than 45 or more than 90 characters on a \
       paper the documents print on. lfm sets sizes, spacing and margins from the Look; these are \
       the choices it cannot make."

let design =
  Rule.define "document.design" ~severity:Severity.Warning
    "Tables, figures and pictures keep to what reads well."
    ~help:
      "Warns for tables with more than seven columns, number columns aligned left, and pictures \
       that print below 150 dpi at their printed width."

let content =
  Rule.define "document.content" ~severity:Severity.Warning
    "Sample content reads as real and marks what the buyer replaces."
    ~help:
      "Warns for lorem ipsum, John Doe, Acme and other filler, long runs of capitals, emoji, the \
       tells of generated text every deliverable's prose is read for (stock phrases, words that \
       mark it, constructions repeated, claims of what studies show without a source), and \
       documents without fields (==…==) for the buyer to replace. Buyers judge a template by its \
       sample content: it should read like the real thing, with every field to change highlighted."

let layout =
  Rule.define "document.layout" ~severity:Severity.Warning
    "Every document prints on its planned pages, paper and fonts."
    ~help:
      "Warns when a document's print runs over or under the pages its front matter plans, lands on \
       another paper size, or sets text in a font other than the Look's, which means a character \
       its fonts do not draw. The print follows the .docx line for line and takes the taller of \
       the design's line and the font's own, as Word for Windows sets it, so a document that fits \
       the print fits Word, Pages and LibreOffice."

let package =
  Rule.define "document.package" "Every .docx is a package Word opens without repair."
    ~help:
      "Errors when a part of a .docx breaks the ECMA-376 schemas or Microsoft's extensions, a part \
       has no content type, a relationship points at nothing, an id repeats, or a ZIP entry lacks \
       the version and date Word wants. Word answers each with \"unreadable content\" and offers \
       to repair the file. These are lfm's faults: report them."

let listing =
  Rule.define "document.listing" ~severity:Severity.Warning
    "deliverables/document/listing.md holds shop texts every channel accepts."
    ~help:
      "Warns where a shop would refuse the listing: a title over 140 characters, more than 13 tags \
       or one over 20 characters, a description under 200 characters or with links, a price that \
       differs from the page's offer, or an AI section without the use and tools. lfm renders it \
       into every shop's guide with the facts of the set."

let channels =
  Rule.define "document.channels" ~severity:Severity.Warning
    "The shop packages meet each shop's limits."
    ~help:
      "Warns when a shop would refuse what lfm built: a file over Etsy's 20 MB or more files than \
       Etsy's five. A refused upload costs the sales the set was made for."
