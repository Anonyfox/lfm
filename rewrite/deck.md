# The deck: spec

Status: designed and built 2026-12-13. Step 7 of design.md's order of work, after the document.
Inputs: Go lfm's `internal/deck` and the slide parts of `markup`, `office` and `typeface` (about 3,600
lines, surveyed whole on 2026-12-13, scratchpad `deck-survey.md`), the document deliverable it shares
its office layer with (rewrite/document.md), and buyer and shop research (section 2). design.md 6.6
decided the shape: `.pptx` with a master, six layouts, notes and embedded fonts; slide, notes and quiz
prints; text that fits its box, checked with the real fonts.

## 1. What a deck is

A presentation the buyer pays for what it says: a training briefing a business must hold every year,
a workshop or course a trainer runs, a quiz game with its questions written. It sells through the
page's own checkout, Etsy, Gumroad, Payhip and Ko-fi, as one ZIP per language holding the `.pptx`, its
slides as PDF, the speaker notes and (for quizzes) the quiz sheet with its answer key as PDF per paper,
a start guide and the fonts.

What the buyer pays for, in order:

1. **It presents well the moment it opens**, in PowerPoint, Keynote or Google Slides: the look lives in
   the master and its layouts, every slide's text fits its box in every app, the fonts are embedded.
2. **The notes carry the talk.** A deck bought to present is bought for what the presenter says and asks.
3. **The content holds up**: real-sounding, specific, current, and for trainings the record a business
   must keep (the quiz with its key; an attendance sheet comes from a document set in a bundle).

## 2. What this rests on

- **Go lfm** (survey): the slides dialect on the office Markdown (`---` splits slides, `::: notes`, quiz
  as a task list with a right and a wrong answer), six layouts chosen by the slide's shape, sizes from
  the Look, a font-measured fit check held to Chrome's print, the `.pptx` writer with EOT-embedded fonts,
  slide, notes and quiz prints, ten rules. Its defects are fixed in the port (section 10).
- **Buyer and shop research** (2026-12-13; a sample, Etsy and Reddit refuse automated reading):
  - Prices: Etsy quiz and trivia decks $5–15; workshop kits $37–89 with facilitator rights as a selling
    point; B2B compliance decks $39–104 on their own marketplaces; TPT slide activities $4–20.
  - Complaints: missing fonts (Google Slides sets Arial, text runs off the slide), restricted embedded
    fonts that make a file read-only, school and company accounts that block "make a copy", AI-made
    teaching material full of errors.
  - Compatibility: PowerPoint embeds TrueType and OpenType faces whose licence allows it (Mac since
    16.17); Google Slides keeps notes, sets non-Google fonts in Arial, shrinks overflowing placeholder
    text; Keynote supports notes and slide numbers, not all layout types, and no autofit; normAutofit is
    computed by each app, so a deck must fit without it.
  - Records: German Unterweisung (DGUV Vorschrift 1 §4) yearly and documented; GDPR accountability
    asks for a training record; OSHA inspectors check rosters; UK food hygiene asks for proof of
    training. Buyers of training decks expect a quiz with its key and a way to record attendance.
  - Etsy's rules of 2026-10-22 ban AI-generated functional guides; a training deck that tells people how
    to act plausibly counts, a quiz deck plausibly not. TPT has announced a ban on AI-generated
    resources. Content decks drafted with AI sell on the page, Gumroad, Payhip and Ko-fi.
  - Delivery: Google Slides `/copy` links in a PDF; "PPTX and PDF" and "PowerPoint & Google Slides" are
    what listings offer; notes do not survive a PDF export from Google Slides, so notes ship as their own
    PDF.

## 3. Files

```
deliverables/deck/
  concept.md        # Decks: <name>; Buyer, Promise, Decks, Look, Changelog
  fonts/            static TrueType faces of the Look's families, with OFL.txt
  images/           PNG and JPEG the slides place
  en/briefing.md    one file per deck and language
  listing.md        the shop listing; listing.<lang>.md per other language
```

`lfm.json`'s `deliverables.deck`: `sell`, `path`, `offer`, `language`, `version`, `papers` (by
language, the notes' and quiz sheets' papers), `slides` (`"<lang>/<key>"` → Google Slides master).
The concept: `Buyer` with `Not for:`, `Promise`, a `Decks` table (`Deck | Job`, optional `Languages`),
`Look` (text and heading font, accent, `Tables:`, `Headings:`, `Heading color:`, `Text size:`,
`Heading scale:`; `Paragraphs:`, `Line height:` and `Ornament:` are a finding on a deck, not ignored).
Front matter: `title`, `minutes` (1–600, the speaking time), `slides` (1–500, the planned count),
`attendance` (`true` or `yes`: print the attendance sheet; any other value is a `deck.source` finding).

## 4. The slides dialect

The office profile of `Lfm_lang.Markdown` with a slides option, as Go's: a line `---` outside `:::`
blocks starts a slide (no setext heading on a deck); `::: title` opens the first slide; `::: columns`
holds exactly two columns of text, headings and lists; `::: notes` holds what the presenter says (any
text, lists and tables), several on one slide concatenate. A slide's first heading is its title; `#` with
at most one paragraph after it is the cover on slide 1 and a section slide elsewhere. Layouts: cover,
content, section, two (columns), picture (an image alone), statement (a quote alone). A quiz question is
a top-level task list with at least one `[x]` and one `[ ]`: answers lettered A, B, C on the slide, the
answer in the notes and on the key. Every Go refusal keeps its message (forms, signatures, ornaments,
second `#`/`##`, columns beside more content, a picture beside more content, empty slides).

## 5. Layout and fit

Go's sizes and boxes on a 960 × 540 pt slide, from the Look (survey 3.2, 3.3). The fit check is the
layout itself: the slide print's HTML laid out by Blitz with the embedded faces, every text box
measured against its height, at the taller of PowerPoint's single line (1.2) and the face's typographic
line, as Keynote and LibreOffice set it. A slide that fits there fits in every app. It replaces Go's
width arithmetic (unkerned advances, breaks at spaces only), so the check and the print can never
disagree; the notes pages are measured the same way (Go never checked them). Titles keep their line
limits (three on the cover, two elsewhere).

## 6. The writer

Our own, in OCaml, every part in schema order by construction: presentation, master with its text
styles, six layouts, slides, notes master and notes slides, theme (the shared DrawingML theme), fonts
embedded as EOT 2.1 (`.fntdata`, PowerPoint's format; survey 4.3), properties, content types. Units and
fragments as the survey's §4. Text boxes carry explicit sizes and bullets wherever a slide mixes text
with a table or a box (Go left them to the master, which PowerPoint may set at 18 pt). Deterministic: the
same input, the same bytes.

## 7. Verification, in every compile

1. **Schemas**: every part against ECMA-376 PresentationML and DrawingML and the Microsoft extensions
   (libxml2), as the document and the spreadsheet.
2. **The package**: content types, relationships, ids, slide and layout references, embedded fonts.
3. **The prints**: slides (one 16:9 page a slide), notes (one page a slide, on each paper of the
   language), quiz sheet and answer key (flowing, on each paper) laid out by Blitz and written by
   Krilla. Fit (section 5) on slides and notes; page counts, sizes and print scale (the notes' 70 %
   lesson: nothing lays out wider than the page) as `deck.layout`.
4. PowerPoint, Keynote, LibreOffice and Google Slides are not run (design.md); the fit rule stands in.

## 8. Outputs

- **Per language** one ZIP: `<Title>.pptx` per deck; `PDF/<Title>.pdf` (the slides), `PDF/<Title> -
  Notes (A4).pdf` per paper, `PDF/<Title> - Quiz (A4).pdf` per paper when the deck has questions,
  `PDF/<Title> - Attendance (A4).pdf` per paper with `attendance: true` (de `Unterweisungsnachweis`,
  fr `Feuille d'émargement`, es `Registro de asistencia`); the start guide; `Fonts/` with every face
  and licence.
- **Attendance sheet**: the record DGUV Vorschrift 1 §4, OSHA and GDPR practice expect of a briefing.
  `<Title>: Attendance`, lines for date, trainer and place, the topics (every slide title but the
  cover's, each once), then a Name | Signature table whose rows fill the page, at least 15; when fewer
  fit under the topics, the table opens its own page under the heading again with its header row. Rows
  counted from the faces' advances, no layout pass; flowing like the quiz sheet, its paper checked by
  `deck.layout`. The start guide says what it is for and the listing facts name it.
- **Start guide**: open in PowerPoint, Keynote, Google Slides (copy link when linked), LibreOffice;
  present with the notes; the quiz key; the attendance sheet when a deck has one; restyle through the
  master; licence; seller and version. en, de, fr, es; others in English.
- **Download page**, **listing images** from the real slides (cover, the decks together, a notes page,
  the quiz sheet, works-with), **shop packages**, **preview** at `/_dev/`, as the document's; listing
  images kept by content in `.lfm/listing`.

## 9. Checks (rule ids)

Errors: `deck.config`, `deck.fonts`, `deck.source`, `deck.theme` (contrast, the cover's white title on
the accent), `deck.package`. Warnings: `deck.concept`, `deck.faces`, `deck.design` (fit, titles, words,
points, tables, picture sharpness and descriptions, pace, planned slide count), `deck.content` (filler,
shouting, emoji, trademarks, notes missing or too short for the minutes at 130 words a minute, quiz
answers, translations that differ slide for slide), `deck.layout`, `deliver.listing` and `deliver.shops` (`deck.listing` and `deck.channels` until
2026-12-13),
`deck.slides` (Google Slides links). Shared: `deliver.path`, `deliver.leak`, `deliver.meta` (no AI, no
hedges, no disclaimers in slides, notes or listings). Go's trademark list stays.

## 10. Changed from Go

- Fit by Blitz's layout of the print, not width arithmetic; notes pages measured too.
- The notes print never shrinks (Go's unmerged 70 % fix, and its print-scale check, are in).
- Explicit sizes and bullets on mixed slides; links in table cells and notes kept; tables and images in
  a box reported instead of dropped.
- `***`, `___` and `- - -` handled as Go's documents do (ornament or page break) are findings on a deck,
  never a silent slide break; a `---` inside a fence or directive never splits.
- Look lines a deck does not use are a finding; the picture sharpness hint and check agree (1680 px for a
  full-width picture); the accent contrast is reported once; "1 deck"; translations compared by slide
  count and by layout sequence.
- Papers by language; a deck may be in some languages only.
- Edition ZIPs, listing images and the build key include the seller and product name.
- Prints in every compile, by lfm's own engine; no Chrome, LibreOffice or PowerPoint runs.
- The attendance sheet (`attendance: true`): Go shipped training decks without the record of who was
  trained.

## 11. Order of work

1. Shared office layer: `Fonts` and `Images` move from lib/document to lib/office; the slides option
   in `Lfm_lang.Markdown`.
2. `lib/deck`: `Plan`, `Source` and the slide model, `Design` (sizes, boxes), `Slide_html` and fit,
   `Pptx` with EOT, `Package_check`, `Checks`, `Deck_rules`.
3. Prints, `Wording`, `Start`, `Pictures`, `Sell`, `Deliverable`; compile; `lfm-deck` skill.
4. Bench: Go's briefing in two languages, 61 pages printed and proven, under 1000 ms (a proven page
   costs what the binder's do; every print of every deck runs as one list of jobs).
5. Unsupervised Codex trials from `lfm init`, fixed until clean.

## 12. The trials (2026-12-13, Codex, unsupervised, from `lfm init`)

Brief: the yearly kitchen hygiene briefing a small restaurant owner holds, about 20 minutes with
notes and a quiz, English for the US and German for Germany, on Gumroad and Payhip, drafted with AI
and declared honestly.

- **First trial**: 14 slides a language, read-aloud notes, three quiz questions, 0 errors; the German
  edition kept the yearly hygiene training apart from the IfSG §43 instruction, the US one followed
  the FDA Food Code. Nothing about AI or disclaimers reached a slide, a note or a description, and no
  script repacked lfm's output. Found: the degree sign read as an emoji (now only pictographs from
  U+2300 on are, in documents too); a missing seller name passed silently (now a listing warning);
  no attendance record for a training (now `attendance: true` prints one per paper).
- **Second trial**: 15 slides a language with the attendance sheet, its notes closing on the
  signatures, 0 errors, nothing leaked. Glyph coverage caught an arrow Lato lacks. Both trials began
  at the sales-page research; the research skill now names products sold in shops too.
