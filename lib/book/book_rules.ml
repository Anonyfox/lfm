open Lfm_base

let concept =
  Rule.define "book.concept" "The book's concept is complete in its one format."
    ~help:
      "Errors when deliverables/book/concept.md is missing a section, a field or a table column of \
       its format, when the Arc's beats are missing or out of order, or when a chapter row lacks \
       what changes, what resists or who is on stage. The concept is the plan every chapter is \
       written from; a gap in it becomes a gap in the book. Fill the part named."

let config =
  Rule.define "book.config" "The book's settings say how it sells."
    ~help:
      "Errors when deliverables.book's sell is not shops, page, bundle or free, or its offer names \
       no offer or prices a free book. A book sells in stores by default (sell: shops); sell: page \
       puts its EPUB and PDF on an unlisted download page behind the checkout, free on a public \
       page, bundle only inside the page's bundle. Set the key the finding names."

let author =
  Rule.define "book.author" ~severity:Severity.Warning "A book sold in stores names its author."
    ~help:
      "Warns when a book with a listing.md has no author in the concept's Book section or in \
       deliverables.book.author: stores print the name on every listing. Ask the owner; never \
       invent one."

let plan =
  Rule.define "book.plan" ~severity:Severity.Warning "The plan plans; it does not write the book."
    ~help:
      "Warns when the concept is longer than a tenth of the book's word target, when a chapter row \
       runs past 60 words, or when a row quotes a line of dialogue. Writers given a script copy \
       it: dictated lines, mandated gestures and fact lists show up verbatim in the chapters. Say \
       what changes and what resists; leave the words to the chapter."

let evidence =
  Rule.define "book.evidence" "Every fact the plan relies on has a source."
    ~help:
      "Errors when a research ID the concept cites does not exist, or, in nonfiction, when a Canon \
       fact has no source (a research ID or a link). A fact without a source is a guess the reader \
       pays for. Cite it, write invented for a composite case, or mark it Open: for the owner."

let chapter =
  Rule.define "book.chapter" "Each chapter is the one its row plans."
    ~help:
      "Errors when a chapter file is missing for a written row, its title differs from the row's, \
       or its length is outside its target's band (both too short and too long). Write the chapter \
       its row describes, or change the row first. Who is on stage is book.chapter-cast's."

let chapter_cast =
  Rule.define "book.chapter-cast" ~severity:Severity.Warning
    "Everyone a chapter's row puts on stage appears in it."
    ~help:
      "Warns when a name the row puts on stage never appears in the chapter: the plan and the \
       chapter disagree about who is there. Bring them in, or take them off the row."

let canon =
  Rule.define "book.canon" ~severity:Severity.Warning
    "Every name in the book is one the plan knows."
    ~help:
      "Warns when a chapter uses a capitalised name mid-sentence that is not in Cast, Canon or the \
       ledger and is not a common word of the language: a new person or place nobody planned, or a \
       misspelling. Add it to Canon, or correct it."

let bleed =
  Rule.define "book.bleed" ~severity:Severity.Warning "Plan text stays in the plan."
    ~help:
      "Warns when a chapter repeats six or more words in a row from concept.md, beyond names and \
       titles. Plan wording in prose reads as a summary of the plan, not a scene. Write the moment \
       the row describes in the chapter's own words."

let reader =
  Rule.define "book.reader" ~severity:Severity.Warning
    "The prose keeps the reader with it: it moves, it resists, it feels."
    ~help:
      "Warns when a chapter of fiction lies past the outer 2.5 % of human fiction on two of the \
       reader model's judged measures (lfm tools read): calm words throughout, little that \
       resists, a mood that never swings, a story that stays in place, time signposted again and \
       again, restating, very short sentences. Nonfiction's measures are shown until validated. \
       Redraft the passage named; the numbers are for diagnosis, not targets. In every chapter it \
       also warns for the tells of generated text every deliverable's prose is read for: stock \
       phrases, words that mark it, constructions repeated."

let sources =
  Rule.define "book.sources" ~severity:Severity.Warning
    "Numbers, studies and quotes say where from."
    ~help:
      "Warns, in nonfiction, when a paragraph gives a number, a study or a quotation with no link \
       and no footnote. Readers check; a claim they cannot trace costs the whole book trust, and \
       one that sends them away to read the source costs the flow. Cite at the claim with a \
       footnote, or link the words the claim rests on, and state the fact itself in the text."

let ledger =
  Rule.define "book.ledger" "The ledger keeps up with the chapters."
    ~help:
      "Errors when a written chapter has no ledger row, a row names someone its chapter never \
       mentions, a thread is closed that was never opened, or, at the end, a thread is still open \
       without being marked open on purpose. The ledger is the book's memory between chapters; a \
       wrong one makes the next chapter contradict the last."

let epub =
  Rule.define "book.epub" "The EPUB stores accept is built."
    ~help:
      "Errors when the book's EPUB would fail the checks stores run (EPUBCheck), each under \
       EPUBCheck's message ID: an image a chapter shows is not in images/ or a link points at no \
       chapter (RSC-007), a footnote has no definition (RSC-012), an id repeats (RSC-005); and the \
       package lfm writes, its mimetype, manifest, spine and navigation (PKG, OPF, RSC-001). \
       Apple, Kobo and Google refuse such files. Fix the chapter named; report a package problem \
       to lfm."

let matter =
  Rule.define "book.matter" "Front and back matter is listed and short where it must be."
    ~help:
      "Errors when a Matter row names a file that does not exist or does not start with its # \
       heading. How long a front note runs is book.matter-length's."

let matter_length =
  Rule.define "book.matter-length" ~severity:Severity.Warning "Notes before chapter one are short."
    ~help:
      "Warns when a note in the front matter runs past 150 words: readers skip long notes before \
       chapter one. Say it in a few lines."

let cover =
  Rule.define "book.cover" "A book sold in stores has a cover they accept."
    ~help:
      "Errors when a finished book with a listing.md has no images/cover.jpg or .png, one lfm \
       cannot read, or one smaller than 1000 by 1600 pixels. Every store refuses a book without a \
       cover and shows it first. Design it as a page and shoot it: lfm tools shot cover.html \
       --width 1600 -o images/cover.png. Sharpness and shape are book.cover-quality's."

let cover_quality =
  Rule.define "book.cover-quality" ~severity:Severity.Warning
    "The cover is as sharp and as shaped as stores show it and paperbacks print it."
    ~help:
      "Warns when the cover is below 1600 by 2560 pixels, far from that 1:1.6 shape, or prints \
       below 300 dpi on the paperback's front. Stores show it soft, crop or pad it, and print \
       shows the pixels. Shoot it again at the size the finding names."

(* Go lfm's book IDs: the shared deliverable rules, and what lfm now does itself. *)
let () =
  let module D = Lfm_deliver.Deliver_rules in
  Rule.rename "book.meta" D.meta;
  Rule.rename "book.listing" D.listing;
  Rule.rename "book.channels" D.shops;
  Rule.rename "book.copy" reader;
  Rule.rename "book.machine" Lfm_check.Site.machine;
  Rule.rename "book.value" sources;
  Rule.rename "book.images" cover_quality;
  Rule.rename "book.open" Lfm_concept.Concept_rule.open_;
  Rule.retire "book.pdf" ~why:"lfm builds PDFs without Chrome.";
  Rule.retire "book.fonts"
    ~why:
      "A book is set in lfm's bundled face, or in the fonts book.css loads from the book's folder; \
       the EPUB carries them, and book.epub names a file book.css loads that is missing.";
  Rule.retire "book.layout"
    ~why:"The EPUB reflows on every screen, and lfm lays out the PDFs itself."
