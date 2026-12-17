---
name: lfm-book
description: Plans, writes and ships a book as the deliverable of an lfm project, fiction or nonfiction alike - one concept with the change the book makes and what resists it, chapters written one at a time from the context packet lfm assembles, a ledger that keeps the facts straight, and the EPUB that lfm compile builds and checks. Use when the product sold is a novel, a story collection, a guide, a handbook or any book, when asked to outline, write, continue, finish or improve one, or to deliver or publish it. Not for the sales page itself; research, design and implementation of the page have their own skills.
license: MIT
compatibility: Needs lfm. Works unsupervised; asks the owner only for what only the owner decides.
---

# Write a book with lfm

A book a model writes from its own habits is agreeable and samey: nothing resists, the mood never
swings, the middle repeats itself, and facts drift between chapters. This process is built
against exactly that. You plan the change the book makes and what resists it, write each chapter whole
from a packet lfm assembles, keep a ledger lfm checks, and let `lfm compile` measure what a reader
would feel. Fiction and nonfiction follow the same process; a guide needs resistance (the reader's
misconception, the hardest objection) as much as a novel needs conflict.

## Rules that always hold

1. **The concept is the plan.** Every chapter is written from its row. When the story or argument
   changes, change [[.Book.Concept]] first, then the chapters.
2. **Real or invented, never guessed.** Invented people, places and events go into Canon as invented.
   Facts about the real world (history, numbers, studies, law, medicine) are true and sourced, or an
   `Open:` line for the owner. In nonfiction every Canon fact names its source.
3. **The plan plans, the chapter writes.** Rows say what changes, what resists and who is on stage, never
   the lines, gestures or images. Planned lines get copied into the prose and read like a plan.
4. **Write whole chapters.** Draft a chapter scene by scene from start to end, then compile. Answer
   findings by redrafting the scenes they name, once; then move on. Never patch sentences toward a
   number, never swap a word for a synonym to clear a finding, never loop until nothing is left.
5. **The owner decides** the title, author name, price, content limits, ISBN and where it sells.
   Reading along is their choice; the process never waits for it.
6. **The book is about its subject, never about itself.** It opens like any book on the shelf: the
   title page, perhaps a dedication, then the first chapter. No chapter and no front or back matter
   mentions AI, its sources in general or that its people are invented. How the book was made goes
   in the AI section of [[.Book.Listing]], truthfully, for the stores that ask; it is never printed
   in the book. When the subject needs a disclaimer (law, health, money, invented people), write it
   as `Notice:` in the concept's Book section, at most [[.Book.MaxNotice]] words; lfm prints it on
   the copyright page, which closes the book. The chapters state their facts plainly: no hedging,
   no "this is not advice", no sending the reader elsewhere to be safe. `deliver.meta` errs on all of it, in the
   chapters, matter, title, listing and cover alike; a character may hedge in dialogue.
7. **Cite like a book.** A claim states its fact in the sentence and carries a footnote at its end
   (`[^1]`, and `[^1]: author, title, year, link` at the chapter's end), or links the words it
   rests on. Never a sentence that sends the reader away to read a source; never a research ID.

## Phase 1: what the book stands on

Run `lfm skills research` for the book's readers: what they love and miss in comparable books, the
words they use, what they complain about. Nonfiction also needs the sources its claims will cite.
Fiction needs fewer voices; the reader's taste and the comparable books matter more than volume.

## Phase 2: the concept

Write [[.Book.Concept]] in this format; the words are yours:

```markdown
# Book: <working name>
## Book
Kind: <fiction | nonfiction>
Language: <only when the book's language is not the page's: de, en, fr …>
Title: "<title>"
Subtitle: "<optional>"
Author: <the name on the cover; Open: until the owner decides>
Notice: <optional: the disclaimer the subject needs, for the copyright page at the back>
## Reader
<who reads it, what they already read or tried, what they want from this book> V001
Not for: <who should not pick it up>
## Promise
<what the reader has after it: can do, understands, has lived through>
Won't cover: <what it leaves out>
## Change
Whose: <the reader, or a named person in Cast>
Before: <their situation at the start, observable>
After: <their situation at the end, observable>
## Spark
<what comparable books all do, and the one idea this book organises around instead> P002 V019
- Obvious: <a version any writer would produce> - struck: <why not>
- Obvious: <another> - struck: <why not>
## Cast
- <Name>: <role>; wants <…>; stands in the way: <…>; speaks <how, in one line>
## Canon
| Fact | Value | Source |
| --- | --- | --- |
| <a name, age, place, date, term, number> | <value> | <research ID, link, or invented> |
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
| 1 | <title> | <what is different at its end> | <what pushes back> | <names> | 3000 | [01](chapters/01.md) | planned |
## Matter
| Part | Place | File |
| --- | --- | --- |
| <the part's title: a dedication, a note, acknowledgments, about the author> | <front or back> | [<name>](matter/<name>.md) |
## Look
Trim: <[[.Book.Trims]]; [[.Book.Trim]] when left out>
```

How to fill it so the book is not the average of its genre:

- **Change** is the spine. A novel changes a person; a guide changes the reader. Before and After are
  situations someone could observe, not feelings in general.
- **Spark**: write down the versions any writer would produce first, strike each with its reason, then
  name the idea this book organises around instead.
- **Cast**: everyone wants something the story can refuse, and someone stands in the way. In
  nonfiction the cast is the people the book follows, its running case, the experts it argues with.
- **Arc**: name the Worst beat honestly: the setback that costs something real, or the objection that
  nearly wins. A book where nothing goes wrong reads flat, whatever its sentences do.
- **Resists** in every row: a person, a cost, a fear, a misconception, a constraint. If nothing resists
  a chapter, it does not need to exist yet.
- **Matter** is optional; each file starts with `# <its Part>`. Front matter is read before chapter
  one: a dedication, or how to use the book in at most [[.Book.MaxFrontNote]] words, never a
  disclaimer. Everything else goes in the back.
- **Rows stay short**: at most [[.Book.MaxRow]] words for Change, Resists and On stage together, and the
  whole concept under [[.Book.MaxShare]]% of the book's words. Word targets from [[.Book.MinWords]] to
  [[.Book.MaxWords]]; a chapter lands within [[.Book.Tolerance]]% of its target, on both sides.

Run `lfm compile` and fix every `book.concept` and `book.evidence` finding; `book.plan` warns when the
plan starts writing the book.

## Phase 3: the voice

Write three versions of the first page in three different voices. Keep the one that fits the Spark and
the reader as [[.Book.Sample]]; link it as `Sample:`. Every chapter is written to sound like that page.
Then write at most eight plain decisions under Voice (how long sentences run, how much is said
outright, where humour lives). An example of the voice teaches more than any rule about it.

## Phase 4: one chapter at a time

For the chapter the Next line names:

1. Run `lfm book next`. It prints the context packet: the voice and its sample, the promise, change,
   spark and arc with this chapter's place, the ledger so far, the cast and canon on stage, open
   threads and who has been absent for five chapters, what the book already uses too often, how the
   last chapter ended, and this chapter's row last. Write from it; ask for more only when you need
   it: `lfm book next --show <name>` prints what the plan and the ledger hold on one name.
2. In your notes, write the obvious version of this chapter in two lines. Then two versions only this
   book's cast, world or research could produce. Write the one that is not obvious.
3. Write the chapter whole, scene by scene, `# <the row's title>` first, into its file. What readers
   finish books for, and what generated chapters lack most:
   - **Write for today's reader**: something at stake on the first page, feelings on the page
     rather than implied, scenes that end on a turn or a question. Understatement reads flat to
     most buyers; holding back is a choice for one moment, never the book's register.
   - **Stay in the moments that cost something** (fear, desire, anger, shame, danger, a hard truth)
     and give them their length; summarise the routine around them, not the other way round.
   - **Let something resist in every scene**: a refusal, a cost, a want that pulls the other way.
   - **Let the mood move**: a setback after a gain, a loss inside a good scene.
   - **Move on**: when a passage says what the last one said, the story is standing still.
   - **Keep names**: call each person, place and thing by one name and keep it.
   - **Say it once**, at its best. Do not explain a moment after showing it, and do not withhold every
     feeling either; name one when naming it makes the moment sharper.
   - **Let time pass without announcing it** in every sentence; start scenes inside the moment.
   - **Say what holds.** Where a fact truly varies (by place, by contract), say once what it
     depends on and how to find the version that applies, then go on as if the reader had. Never
     end a step with a caveat, and never repeat one.
4. Set the row's Status to `draft` and add its ledger row to [[.Book.Ledger]]:

   ```markdown
   # Ledger: <working name>
   ## Chapters
   | # | Summary | Changed | Opened | Closed | Time |
   | --- | --- | --- | --- | --- | --- |
   | 1 | <what happened, 50 words or fewer> | <facts that changed: who knows what, who is where> | <threads opened; separated by ;> | <threads closed> | <story time, or the terms introduced> |
   Left open: <threads the book leaves open on purpose>
   ```

5. Run `lfm compile`. Fix every `book.chapter`, `deliver.meta`, `book.ledger` and `book.epub` error, and in
   nonfiction every `copy.machine` error: rewrite the passages it names with what only this book
   knows. For warnings (`book.chapter-cast`, `book.reader`, `book.bleed`, `book.canon`,
   `book.sources`): redraft the scenes named, once, then go to the next chapter even if a warning remains.
   `lfm tools read chapters/<n>.md --kind fiction` shows every measure and the passages behind it.
   The numbers diagnose; they are never targets. Check a passage while you draft it, before it
   reaches a chapter: `lfm tools slop draft.md` (or `-` for piped text) scores it and names the lines
   that read as generated.

## Phase 5: the whole book

When every row is written, read the book in one pass with `lfm tools read deliverables/book/chapters/*.md
--kind fiction` (or `prose`): it shows each chapter and the arc of the mood across them. Set the
arc against the concept's Worst and Climax. Close every thread the ledger still has open, or list it
under `Left open:`. Redraft what the read names, once.

`lfm compile` builds the EPUB into the distribution folder with every chapter: a preview while
chapters are still planned, the book once all are written. Once all are written it also prints the
PDF (contents with page numbers, outline, links) and the paperback interior (the Look's trim, mirrored
margins and a gutter for the page count, chapters on right-hand pages). The EPUB and the PDFs are set
in lfm's bundled book face, which the EPUB carries with its licence, unless `book.css` beside the
concept brings fonts of its own with `@font-face`, their files in the book's folder. Look at the
pages: `lfm tools shot <the pdf> -o sheets/` writes contact sheets.

## Phase 6: the stores

Write [[.Book.Listing]] for the stores, in exactly this format:

```markdown
# Listing: <working name>
## Title
<the store title: what it is and for whom, the words readers search>
## Description
<what the reader gets, in Markdown, at least [[.Listing.MinDescription]] characters; no links, no prices>
## Back cover
<only when a paperback sells: the back's text, a few short paragraphs, at most [[.Listing.MaxBackCover]] characters>
## Tags
- <a phrase readers search, at most [[.Listing.MaxTag]] characters; at most [[.Listing.MaxTags]] tags, the first 7 go to KDP>
## Price
<4.99 EUR>
## AI
- Text: <none | assisted | generated>
- Images: <none | assisted | generated>
- Tools: <every AI tool used, each with its model in parentheses>
```

Title, description and back cover sell the book: what the reader gets and why it is worth their
evening. No disclaimers and no word about AI there. The AI section answers the stores' own
questions, in the stores' terms (`deliver.meta` errs on AI named anywhere else in the listing): text a person wrote and AI only edited is `assisted`; text an AI
drafted is `generated`, however much it was steered or edited afterwards. If you drafted the
chapters, it is `generated`. A false answer costs the owner their store account. The store
description is the book's description everywhere, in the EPUB too.

Every store shows the cover first, as a thumbnail. Design it as a page of 1600 by 2560 pixels in
`cover.html` beside the concept, with title and author readable at that small size, shoot it with
`lfm tools shot deliverables/book/cover.html --width 1600 -o deliverables/book/images/cover.jpg`,
and look at it. Compile passes it to the stores as cover.jpg and lays out the paperback's one-piece
cover from it: the back cover text, a spine as wide as the page count, the front. Give `.wrap` the
cover's background and ink in `book.css` so back and front belong together; `book.cover` names what
a store or printer would refuse, `book.cover-quality` what it would show soft or crop. Once every chapter is
written, compile adds a README and a guide per store beside the EPUB. To prepare only the stores the
owner sells in, list them in `lfm.json`: `"deliverables": {"book": {"stores": ["kdp", "apple",
"kobo"]}}` (any of [[.Book.Stores]]). Stores that refuse generated text are named in the README only.
Ask the owner for title, author, price and stores as `Open:` lines when they are not decided.
[[.Deliver.Selling]]
