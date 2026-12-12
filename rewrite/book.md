# Books: one process for every book

Status: built 2026-12-12:
- `lib/book`: the plan, chapter and ledger checks, the context packet, Markdown to XHTML, the EPUB
  and the store packages;
- `lfm book next`;
- the `lfm-book` skill.

The paginator for the PDF and paperback is built too: `native/rust/src/book.rs` lays the book out
over Blitz and Krilla, and `lib/book/pages.ml` prints the screen PDF and the paperback interior.
This replaces Go's two book processes
(lfm-book and lfm-fiction) and the fiction design in `fiction.md`. Breaking changes are allowed. Builds on `storytelling.md` (the reader
model) and design.md's "deliverables are planned like the page".

## 1. Why one process

A novel and a guide fail the same ways:
- a plan that writes the prose;
- facts that drift between chapters;
- a middle that repeats itself;
- flat, conflict-free text;
- generated habits.

They succeed the same ways:
- a reader and a change worth reading for;
- something that resists the change;
- true or consistent facts;
- a voice;
- chapters that each move.

Accuracy matters for both: a historical novel's facts, a guide's numbers. Storytelling matters for both
too: a guide's cases, scenes and objections. So there is one concept format, one loop and one rule
family. A book's kind changes only two things:
- the human ranges its prose is read against;
- which facts must carry a source.

## 2. What this rests on, and how sure we are

Each decision below names its evidence. Where the evidence is one case (the romantasy book), the
decision is a ceiling or a report, never a rule that shapes prose.

| Lesson | Evidence | Strength |
| --- | --- | --- |
| Instructions in the plan show up in the prose (dictated lines, mandated gestures, fact-drops) | Romantasy case; instruction-following is how these models work | Strong in kind, one case in detail |
| A plan with turning points and even granularity helps coherence and suspense | Tian et al. 2024 (+40 % suspense), DOC and CONCOCT | Several studies |
| More outline detail can *help* (DOC); what hurt was dictated prose and contradicting rules | DOC vs the romantasy case | Mixed, so plan size gets a ceiling, not a target |
| A writer cannot judge its own prose; same-family judges agree with experts at about chance | Chakrabarty et al. 2024, LitBench, the romantasy critics (94 % of scores were 9) | Strong |
| A number handed to the writer is gamed; one-directional rules breed their opposite | Romantasy (synonym swaps, recaps after "say less") | Strong in that case; Goodhart is general |
| Facts drift mid-book unless kept as data | ConStory, FlawedFictions, practitioners' ledgers | Several sources |
| Repeated self-revision homogenises and drifts | LLM Review 2026, Huang et al. 2024 | Several studies |
| Generated fiction reads emotionally calm, with little resistance | Reader model on held-out GPT and Claude text (storytelling.md §7.2) | Two model families, two languages |

## 3. The concept: one file, one format

`deliverables/book/concept.md`. The sections replace both Go formats; what went is listed in §8.

```markdown
# Book: <working name>
## Book
Kind: <fiction | nonfiction>
Language: <optional: the book's language when it is not the page's, such as de>
Title: "<title>"
Subtitle: "<optional>"
## Reader
<who reads it, what they already read or tried, what they want from this book> V001 V014
Not for: <who should not pick it up>
## Promise
<what the reader has after it: can do, understands, has lived through> V003
Won't cover: <what it leaves out>
## Change
Whose: <the reader (most nonfiction) | a named person in Cast (fiction, memoir, case-led books)>
Before: <their situation at the start, observable>
After: <their situation at the end, observable>
## Spark
<what comparable books all do, and the one idea this book organises around instead> P002 V019
- Obvious: <a version any writer would produce> - struck: <why not>
- Obvious: <…> - struck: <…>
## Cast
- <Name>: <role>; wants <…>; stands in the way: <…>; speaks <how, in one line>
## Canon
| Fact | Value | Source |
| --- | --- | --- |
| <a name, age, place, date, term, number> | <value> | <research ID, link, or "invented"> |
## Arc
| Beat | Chapter | What happens |
| --- | --- | --- |
| Opening | 1 | <what is wrong at the start> |
| Turn | <n> | <what changes direction> |
| Worst | <n> | <the hardest setback or objection> |
| Climax | <n> | <where the change is won or lost> |
| Ending | <n> | <the After, and what it cost> |
## Voice
Person: <first | second | third, close or wide>
Tense: <past | present>
Sample: [voice](voice.md)
- <up to eight plain decisions: rhythm, humour, how much is said outright>
- Avoid: "<a phrase the book never says>"
## Chapters
| # | Title | Change | Resists | On stage | Words | File | Status |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | <title> | <what is different at its end> | <what pushes back: a person, a cost, an objection, a misconception> | <cast and canon names> | 3000 | [01](chapters/01.md) | planned |
## Matter
## Imagery
## Look
## Changelog
```

**Shared by both kinds:**
- **Reader, Promise, Change, Spark.** The Spark is design.md's Addition 3, kept identical for every
  deliverable.
- **Cast.** For nonfiction this is the people the book follows, the experts it quotes and its running
  case.
- **Canon.** Names and facts as data. Nonfiction facts carry a source; invented fiction facts say
  "invented".
- **Arc.** Nonfiction has one too: the reader's misconception, the turn, the hardest objection, the
  proof, the After.
- **Resists in every chapter row.** In a novel it is conflict, in a guide an objection or a common
  failure. It is the plan-level answer to the "calm, nothing resists" finding.
- **Voice from a sample** (`voice.md`). The agent writes three versions of page one, keeps the one that
  fits the Spark, and the owner may swap it. Few-shot exemplars beat rules (Wang et al. 2025), and a
  style described in plain words beats "write like X".

What the format leaves out on purpose:
- **Beats lists.** They became dictated sequences.
- **Quoted closing lines.** Go required its Hook text verbatim in a chapter's last 300 words.
- **Per-type hook rotation.**
- **Prescribed gestures.**
- **Any field asking for dialogue.**

## 4. The loop: one agent, unsupervised

1. **Research.** The page's research skill, with the book's peers and readers' voices. Nonfiction also
   needs sources for its claims. Fiction runs with fewer voices, and the halved minimums apply.
2. **Concept, then plan checks** (§5.1), until clean.
3. **Voice sample.** Three openings; one becomes `voice.md`.
4. **For each chapter, in order:**
   1. `lfm book next` prints the context packet (§6).
   2. The agent writes the obvious version in its notes, then two unlikely ones that only this book's
      cast or research could produce, and plans the one it picks. This is about content, never word
      choice (Verbalized Sampling).
   3. It writes the whole chapter, scene by scene, about 2,500 words per write at most.
   4. `lfm compile` runs the chapter checks (§5.2). At most one redraft of the scenes they name; then
      move on.
   5. It adds the chapter's ledger entry (§6); `lfm compile` checks it against the prose.
5. **Whole-book pass.** Book checks (§5.3), one redraft round of what they name, then the files and
   store packages, as Go builds them today.

**Budget:** about 3 model calls per chapter plus the plan, so roughly 120 for 36 chapters. Romantasy's
studio made about 7,600 judge calls.

**The owner.** The owner decides title, author, price, content limits, ISBN and stores (`Open:` lines,
as today). Reading is optional; nothing in the loop waits for it.

## 5. Checks: deterministic, milliseconds, report-or-redraft

Rule family `book.*`. Each finding names a place and an action on the text, never a number to hit
(storytelling.md §3).

### 5.1 The plan
- `book.concept`:
  - the format;
  - Kind;
  - every chapter has Change, Resists and On stage;
  - the Arc's beats exist, in chapter order, with Worst before Climax;
  - Canon rows parse.
- `book.plan`:
  - **A ceiling, not a target.** It flags a concept over 10 % of the book's word target and a chapter
    row over 60 words: either is a plan writing the book. Evidence: one case, so it only catches
    runaway plans.
  - Quoted dialogue in a row.
- `book.evidence`: research IDs cited exist. In nonfiction every Canon fact has a source.

### 5.2 Each chapter
- `book.chapter`:
  - its title;
  - its length within the row's target ± tolerance, both sides;
  - the names in On stage appear.
- `book.canon`: a capitalised word used mid-sentence three times or more in the book. It must not be in
  Cast, Canon or the ledger, and must not be a common word in any form (listed, an inflection of a
  listed word, or a compound ending in one).

  Measured: the English Claude chapters gave 6 of 6 real names, the German 9 of 10. German capitalises
  every noun, so once the planned names are known, what is left is mostly rare nouns (2 of 9 in the
  romantasy book). German's unknown names therefore go to the context packet, never to a finding.
- `book.bleed`: a run of 6 or more words copied from the concept, beyond names and the title.
- No repetition finding. Measured (2026-12-12): great human novels repeat 6-word passages across
  chapters more than the generated one did (Buddenbrooks 29 per 10k words, Königliche Hoheit 33,
  romantasy 4). Their refrains are craft. The romantasy book's repetition was structural, which pace
  and mood swing catch. Repeated phrases and opening shapes go to the context packet instead.
- `book.reader`: the reader model as `lfm tools read` reads it. Fiction is judged on its validated
  measures; nonfiction is shown until it gets its own held-out test.
- `book.sources` (nonfiction): a number, study or quote with no link or footnote in its paragraph.
  Ported from Go's value checks, which were calibrated on nonfiction. A research ID is the owner's
  note, never a citation: one left in a chapter is a `book.chapter` error, because the reader would
  see it as it is.
- `book.meta` (lib/book/leak.ml): what a book never prints, an error wherever a reader or buyer
  meets the text. That covers chapters, front and back matter, title, subtitle, author,
  `Notice:`, listing.md outside its AI section, and cover.html. Five kinds, in all eight book
  languages:
  - naming AI, unless the concept's Promise, Cast or Canon makes it the subject;
  - saying how the book was made;
  - hedges and liability boilerplate;
  - saying its people are invented;
  - text left from drafting ("I hope this helps", "[insert …]").

  Each leaked into the trials unprompted: an AI credit as a novella's last line, a guide's opening
  disclaimers, then the same disclaimers moved whole into a "Start Here" page. Matching is by
  phrase, word by word over the text as read: emphasis, quotations, tables, captions and footnotes
  count; link targets, code and comments do not. Short acronyms count only in capitals ("AI",
  "KI", "IA"), since "ai" is Italian for "to the". In fiction a character may hedge in dialogue;
  only the narration may not. Measured:
  - 0 hits in 1,190 human chapters and in the story text of 149 Gutenberg novels (en, de);
  - all 9 leaks in the trial books, with none in the clean ones (the second novella, the Grok
    romantasy);
  - 11 ms for 60,000 words at a load average of 28. One pass over the whole source finds the
    lines a phrase might start on; only their paragraphs get the Markdown-aware sentence reading,
    so a clean book is never split into sentences.

  The phrase lists for fr, es, it, nl, pt and pl have no human corpus behind them yet. They stay
  multi-word boilerplate for that reason.

  How the book was made lives in listing.md's AI section and goes to the stores; it is never
  printed in the book. A needed disclaimer goes in `Notice:` (Book section, at most 50 words) and
  prints on the copyright page at the back.
- `copy.machine` on nonfiction chapters, where it is calibrated: the page's AI-text estimate, one
  finding per chapter at its strongest passage, with `lfm tools slop <chapter>` in the fix. Not on
  fiction until its corpus covers fiction. It is an error, as on pages: the second guide trial's
  chapters score 61 to 90 on four of six, so an agent-written guide is rewritten until it passes.
  It costs about 200 ms of CPU on a 61,000-word book, most of it the predictability model in
  parallel; the bench's nonfiction book (Bennett's essay) holds the while-writing budget.

### 5.3 The whole book
- `book.ledger`: every thread opened is closed, or marked open on purpose. This is read from the
  ledger, not judged from the prose; whether the Change is reached stays the agent's whole-book read.
- Opening shapes do not separate either: at most 3 of 36 romantasy chapters share one, against 1–2
  in human books. They go to the context packet.
- `book.arc`: shown, never judged. The measured mood curve is set against the concept's Worst and
  Climax chapters. Genre decides where a low point belongs (storytelling.md §7.2), so the plan is the
  reference, not a norm.

## 6. The context packet and the ledger

**The ledger.** `deliverables/book/ledger.md` has one row per written chapter:

| # | Summary (50 words or fewer) | Changed facts | Threads opened | Threads closed | Time or terms |
| --- | --- | --- | --- | --- | --- |

Fiction tracks story time; nonfiction tracks the terms introduced.

`lfm compile` checks each row against its chapter (`book.ledger`):
- every written chapter has its row;
- the plan's names in the summary appear in the chapter, and the summary has 50 words or fewer;
- a closed thread was opened earlier;
- once the book is complete, every thread is closed or left open on purpose.

Story time is not checked (§9): it feeds the packet only.

**The packet.** `lfm book next` prints it in this order, so the most-used parts sit where recall is
best:
1. The contract: Kind, Voice, the voice sample and the word target.
2. Promise, Change, Spark, and the Arc with this chapter's place in it.
3. The ledger as a ladder: one line per chapter, the last two at full length.
4. Cast and Canon for the names on stage and in the ledger's open threads.
5. Open threads, and the cast no ledger row names in the last five chapters, with the chapter each
   was last in (the narrator excepted).
6. What this book already uses too often: repeated opening shapes and the most repeated phrases. Kept
   short, and named as things to avoid.
7. The previous chapter's last 1,500 words, verbatim.
8. This chapter's row, last.

The agent may ask for more (`lfm book next --show <name>`: the name's cast and canon entries and
every ledger row that mentions it) rather than lfm loading everything.

## 7. Outputs

Unchanged in substance from Go: EPUB 3, screen PDF, paperback interior and cover wrap, store packages,
AI disclosure. Ported onto the rewrite's engines: the paginator over Blitz and Krilla (design.md §6.6),
and the EPUB writer and validator. Front and back matter follow Go's Matter table.

The copyright page carries the year, author, publisher and the `Notice:`, and closes the book, in
the EPUB and the print alike, as in most ebooks: the first pages, and a store's sample, open on the
title and the first chapter. The AI declaration is not in the book. KDP asks it in its upload form
and does not show it to readers; Etsy asks it in the description, so its guide carries the
statement; every other guide gives the levels and tools for the store's own questions. The EU AI
Act's labelling duty (Art. 50) reaches deepfakes and AI text published to inform the public on
matters of public interest under no human editorial responsibility, not books. Footnotes (`[^n]`) close each chapter in the EPUB and the
print.

The cover is `images/cover.jpg` or `.png`, designed as a page and shot with `lfm tools shot`.
`book.cover` errs, once a finished book has a listing, without one or under 1000×1600 pixels, and
warns under 1600×2560, off the 1:1.6 shape, or under 300 dpi on the paperback's front panel. The
store package gets `cover.jpg` (the source when it already is an RGB JPEG under 5 MB) and, for KDP
and Lulu, a one-piece cover per spine formula (KDP white paper: 0.002252 in a page; Lulu: pages/444
+ 0.06 in): back with the listing's optional `Back cover` text and room for the printer's barcode,
the spine (titled from 79 pages), the front with bleed. Barnes & Noble and IngramSpark get their
own templates' instructions. A whole book with its covers compiles in about 0.5 s.

IngramSpark takes no interior but PDF/X-1a:2001 or PDF/X-3:2002, without ICC profiles. When its
channel is prepared (never for generated text, which it refuses), the paperback's last layout pass
is replayed once more into `paperback-interior-ingramspark.pdf`: the same pages in gray from each
colour's luminance (black text 100 % K), transparency and blend modes flattened over white, written
as PDF/X-1a:2001 with the SWOP output condition and no profile, and checked by lfm itself (no open
PDF/X validator exists; design.md, "Print and PDF"). Its guide lists that file instead of
`paperback-interior.pdf` and says it is the black-and-white interior; colour interiors are not
prepared. A failed check is a `book.epub` error and the file is left out; what was flattened, and
text of 24 pt or less that is not black, are warnings. KDP, Lulu and Barnes & Noble keep
`paperback-interior.pdf`.

## 8. What goes, and what is deliberately not built

**Removed from Go:**
- the separate fiction skill and concept;
- Objections, Hooks (except Title and Subtitle, which move into Promise), Devices, Cases and Beats;
- the verbatim chapter Hook;
- "concrete over named feelings";
- nonfiction-only checks applied to fiction (`book.value`'s first usable step, Use-phrases in prose).

**Not built, and why:**
- **LLM judges and persona critics:** chance-level agreement on craft.
- **Scores or targets given to the writer:** Goodhart.
- **Mandated beats, gestures, hook types or scene shapes:** they leak into the prose.
- **A plan validator with hundreds of checks:** 997 checks caught nothing a reader cared about.
- **Genre templates and lists of what best sellers include:** they make the most generic book.
- **Required owner reads:** the loop is unsupervised.
- **Floors without ceilings:** length bands are two-sided.

**Watch for:**
- **One correct rule applied in the same shape to every book** (design.md's warning): that rule becomes
  the next template.
- **Ceilings from the romantasy case:** they stay ceilings until other books confirm them.

## 9. Measured while building (2026-12-12)

- **Cross-chapter repetition and opening shapes** do not separate human from generated books (§5.2),
  so they are context-packet material, not findings.
- **`book.canon` precision**: English Claude chapters 6 of 6, German 9 of 10. In a German book whose
  planned names are known, only 2 of 9 reports were names, so German names are listed in the packet
  instead.
- **Sharp s.** wordfreq lists "ß" as "ss", and lfm did not fold it, so German words with ß had no
  frequency, vector or rating. Fixed; the ranges were regenerated and the held-out validation is
  unchanged.
- **The ledger's "story time never runs backwards"** cannot be checked from free text: the column feeds
  the packet only.
- **A book's own `Language:`** is needed when it differs from the page's. Without it the first
  end-to-end compile read a German book as English.
- **Compile of a page with a book:** 55 ms end to end, EPUB included.

## 10. The first trials (2026-12-12, Codex gpt-6.3-astra, unsupervised, from lfm init)

| | German novella "Die fremden Gäste" | English guide "Get Your Deposit Back" |
| --- | --- | --- |
| Result | 8 chapters, 19,800 words, 0 errors, EPUB, PDF, paperback, store guides | 6 chapters, 15,900 words, 0 errors, sourced legal facts, the same files |
| Prose | Alive: first person, comic, specific objects and subtext | Concrete, with worked cases and checklists, sources linked in place |
| Reader model | Intensity low in all 8 chapters; warned only on chapters 1 and 8 (contrast also low) | Shown, not judged (nonfiction) |

What the trials found, all fixed:
- the skill lacked the listing format;
- `book.sources` read links away and flagged every number (48 warnings, then 2);
- a nonfiction composite case could not be `invented`;
- the EPUB had no author and the plan's text as its description;
- there was no store choice;
- the Next line sent a finished book back to page research;
- a first-person narrator was expected by name.

**The second guide trial** (same brief, after `book.meta`, footnotes and covers) came back
sellable in substance: 15,150 words, 40 footnotes in place of signposted sources, two useful
referrals to local help in place of a caveat on every step, a listing that sells without a word
about AI, a designed cover with a matching one-piece paperback cover. What it found, all fixed: the
disclaimers moved, whole, into a "Start Here" page (now `book.meta` on matter, and `Notice:` on the
copyright page); footnotes printed their labels out of order and the notes had no numbers; a
placeholder "Anonymous" stood in for an undecided author; the Stop hook held the finished book to
its optional page.

**The second novella trial** ("Die zweite Stimme", 20,093 words) came back with a cover and listing
that sell, its fiction notice in `Notice:` unprompted, no matter and no talk about the book. What
it found, fixed: the ledger missed a first-person narrator who is named only there; the Next line
called the store guides built before listing.md existed (it now asks for the listing and the
cover); and `book.reader` gave one finding per measure, 19 in all, now one per chapter. Seven of
eight chapters still warn on reader measures: below.

**The reader measures stand.** Seven of eight novella chapters warn on low arousal, contrast and
mood swing. The owner's reading: what the model calls restrained, today's buyers read as flat, so
the warnings are right and the skill now asks for stakes on the first page and feelings on the
page. Intensity still needs a second measure to warn, and no threshold moved.

## 11. Order of work

1. The concept parser and plan checks; the chapter and book checks reading the existing reader model.
2. `lfm book next` and the ledger checks.
3. The EPUB writer and validator; the paginator for the PDF and paperback; store packages.
4. One `book` skill replacing both Go skills.
5. An end-to-end Codex trial (astra): a German novel and an English nonfiction guide, both through
   this loop. It validates the nonfiction reader ranges and `book.canon`'s precision.

All five done 2026-12-12 (§9, §10). The nonfiction reader ranges are still shown, not judged.
