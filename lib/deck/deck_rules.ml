open Lfm_base

let config =
  Rule.define "deck.config" "Decks in deliverables/deck are configured in lfm.json."
    ~help:
      "Errors when deliverables/deck exists but lfm.json has no deliverables.deck, when it sells \
       on its page without a download path of at least 16 lowercase letters, digits and single \
       hyphens or with one a page of the site uses, when papers names a paper other than a4 and \
       letter, or when offer names no offer in offers. The path is the only lock on the files."

let slides =
  Rule.define "deck.slides" ~severity:Severity.Warning
    "Every Google Slides master in deliverables.deck.slides is a presentation link."
    ~help:
      "Warns when an entry of deliverables.deck.slides is not the address of a Google Slides \
       presentation (https://docs.google.com/presentation/d/…) or names no deck of the set as \
       \"<language>/<deck>\". The start guide and the download page turn each into a link that \
       makes the buyer a copy; a wrong one sends them nowhere."

let concept =
  Rule.define "deck.concept" ~severity:Severity.Warning
    "deliverables/deck/concept.md plans the buyer, promise, decks and look."
    ~help:
      "Warns for missing or misplaced sections, a Buyer without \"Not for:\", a Decks table that \
       does not list every deck by file name with its job, a deck file the table does not plan, \
       Look lines lfm cannot read, and Look lines a deck does not use (Paragraphs:, Line height:, \
       Ornament:). The concept is the brief every deck is written against, and its Look sets one \
       master for the whole set."

let fonts =
  Rule.define "deck.fonts"
    "The Look's fonts are in deliverables/deck/fonts: static, embeddable and licensed."
    ~help:
      "Errors when a family the Look names has no regular face in deliverables/deck/fonts, a face \
       is a variable font, cannot be read or forbids embedding, or the folder has no licence file. \
       PowerPoint shows the faces embedded in each .pptx, Google Slides knows Google Fonts \
       families by name, and Keynote users install the files the ZIP ships: every face is a static \
       TrueType file of a Google Fonts family, with its OFL.txt."

let faces =
  Rule.define "deck.faces" ~severity:Severity.Warning
    "The Look's families have every style and draw every character the decks use."
    ~help:
      "Warns when a family has no bold face, the text family has no italic, a weight and style has \
       two files, or a slide, its title or its notes use a character the text or heading family \
       does not draw: apps fill it in from another font, which shows."

let source =
  Rule.define "deck.source" "Every deck parses and every language has every deck planned for it."
    ~help:
      "Errors for front matter lfm cannot read or without a title, a speaking time or slide count \
       that is none, unknown or unclosed ::: directives, rules other than a --- line between \
       slides, headings deeper than ###, raw HTML, code blocks, images that are missing, outside \
       images/ or not PNG or JPEG, empty slides, a second # or ## heading on a slide, columns \
       other than two or beside more content, a picture beside more content, tables or pictures in \
       a box or a column, a quiz inside a box or columns or two on one slide, and a language that \
       lacks a deck the concept plans for it. A deck that does not parse ships nothing."

let theme =
  Rule.define "deck.theme" "The Look reads well on every slide."
    ~help:
      "Errors when the ink falls below 7:1 on white or on the tint, the muted color below 4.5:1 on \
       white, or the accent below 4.5:1 against the white the cover sets its title in. lfm sets \
       sizes, spacing and boxes from the Look; these are the choices it cannot make."

let design =
  Rule.define "deck.design" ~severity:Severity.Warning
    "Every slide's text fits its box and reads from the back of the room."
    ~help:
      "Warns where a slide's text needs more room than its box or a title more lines than it has, \
       where a slide has no title, shows more than 60 words or lists more than seven points, for \
       tables over six columns or eight rows, pictures without a description or under 144 pixels \
       per inch on the slide (1680 pixels across for a full-width picture, sharp on a 1080p \
       projector), less than half a minute a slide, and a slide count other than the front matter \
       plans."

let content =
  Rule.define "deck.content" ~severity:Severity.Warning
    "The notes carry the talk, quizzes ask clearly, sample content reads as real."
    ~help:
      "Warns for lorem ipsum, John Doe and other filler, long runs of capitals, emoji, game-show \
       brand names, the tells of generated text every deliverable's prose is read for (stock \
       phrases, words that mark it, constructions repeated, claims of what studies show without a \
       source), a question with more than six answers, and a translated deck whose slides differ \
       from the first language's in count or layout. A deck with planned minutes also warns for \
       slides without speaker notes and for notes that carry less than a fifth of its time at 130 \
       words a minute: a deck bought to present is bought for what the presenter says."

let layout =
  Rule.define "deck.layout" ~severity:Severity.Warning
    "Every slide, notes page and quiz sheet prints as planned."
    ~help:
      "Warns when a slide's or notes page's text runs past its box in the print, a print has \
       another page count or size than planned or lays out wider than its page, or text is set in \
       a font other than the Look's, which means a character its fonts do not draw. The print \
       places every box as the .pptx does and takes the taller of PowerPoint's line and the font's \
       own, so a slide that fits the print fits PowerPoint, Keynote, Google Slides and \
       LibreOffice."

let package =
  Rule.define "deck.package" "Every .pptx is a package PowerPoint opens without repair."
    ~help:
      "Errors when a part of a .pptx breaks the ECMA-376 schemas or Microsoft's extensions, a part \
       has no content type, a relationship points at nothing, an id repeats, a slide names a \
       layout the master lacks, an embedded font is unreadable, or a ZIP entry lacks the version \
       and date PowerPoint wants. PowerPoint answers each by offering to repair the file. These \
       are lfm's faults: report them."

let listing =
  Rule.define "deck.listing" ~severity:Severity.Warning
    "deliverables/deck/listing.md holds shop texts every channel accepts."
    ~help:
      "Warns where a shop would refuse the listing: a title over 140 characters, more than 13 tags \
       or one over 20 characters, a description under 200 characters or with links, a price that \
       differs from the page's offer, or an AI section without the use and tools. lfm renders it \
       into every shop's guide with the facts of the decks."

let channels =
  Rule.define "deck.channels" ~severity:Severity.Warning
    "The shop packages meet each shop's limits."
    ~help:
      "Warns when a shop would refuse what lfm built: a file over Etsy's 20 MB or more files than \
       Etsy's five. A refused upload costs the sales the decks were made for."

let%test "every deck rule's help opens with what it does at its level, as one paragraph" =
  List.for_all
    (fun r ->
      match Rule.help r with
      | Some h ->
          String.starts_with
            ~prefix:(if Rule.severity r = Severity.Error then "Errors" else "Warns")
            h
          && (not (Text.contains h "  "))
          && (not (String.contains h '\n'))
          && String.ends_with ~suffix:"." (Rule.summary r)
      | None -> false)
    [
      config;
      concept;
      fonts;
      faces;
      source;
      theme;
      design;
      content;
      layout;
      package;
      listing;
      channels;
      slides;
    ]
