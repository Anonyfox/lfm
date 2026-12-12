open Lfm_base

let concept =
  Rule.define "book.concept" "The book's concept is complete in its one format."
    ~help:
      "Errors when deliverables/book/concept.md is missing a section, a field or a table column of \
       its format, when the Arc's beats are missing or out of order, or when a chapter row lacks \
       what changes, what resists or who is on stage. The concept is the plan every chapter is \
       written from; a gap in it becomes a gap in the book. Fill the part named."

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
       or its length is outside its target's band (both too short and too long), and warns when a \
       name the row puts on stage never appears. Write the chapter its row describes, or change \
       the row first."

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
       Redraft the passage named; the numbers are for diagnosis, not targets."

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
       to lfm. The prints are reported here too: a PDF that is not accessible (PDF/UA-1), and \
       IngramSpark's black-and-white interior, which errs when it fails lfm's own PDF/X-1a:2001 \
       checks and warns when transparency had to be flattened onto white or small text is not 100% \
       black."

let meta =
  Rule.define "book.meta" "The book never names AI, hedges or talks about how it was made."
    ~help:
      "Errors, in every book language, wherever a reader or buyer meets the text: chapters, front \
       and back matter, title, subtitle, author, Notice:, listing.md outside its AI section, and \
       cover.html. Errors on naming AI (unless the concept's Promise, Cast or Canon makes AI the \
       subject), saying how the book was made, a hedge or disclaimer (not advice, consult a \
       professional, at your own risk, not exhaustive), saying the people are invented, and text \
       left from drafting. In fiction a character may hedge in dialogue; the narration may not. \
       How the book was made is declared in listing.md's AI section, which goes to the stores. A \
       disclaimer the subject truly needs goes in Notice:, printed on the copyright page at the \
       back. Delete the sentence and state what holds."

let matter =
  Rule.define "book.matter" "Front and back matter is listed and short where it must be."
    ~help:
      "Errors when a Matter row names a file that does not exist or does not start with its # \
       heading, and warns when a note in the front matter runs past 150 words: readers skip long \
       notes before chapter one. Say it in a few lines."

let cover =
  Rule.define "book.cover" "A book sold in stores has a cover they accept."
    ~help:
      "Errors when a finished book with a listing.md has no images/cover.jpg or .png, or one \
       smaller than 1000 by 1600 pixels; warns below 1600 by 2560 or far from that 1:1.6 shape. \
       Every store refuses a book without a cover and shows it first. Design it as a page and \
       shoot it: lfm tools shot cover.html --width 1600 -o images/cover.png."
