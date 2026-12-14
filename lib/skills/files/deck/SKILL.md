---
name: lfm-deck
description: Plans, writes and ships slide decks as the deliverable of an lfm project - training briefings a business must hold every year, workshops and courses a trainer runs, quiz games with their questions written, any deck a buyer presents from PowerPoint, Keynote or Google Slides and pays for what it says. One Markdown file per deck and language, compiled with the concept's Look into .pptx files with a slide master, six layouts, speaker notes and embedded fonts, every slide's text measured against its box on each compile, printed as slides, speaker notes and a quiz sheet with its answer key, shipped as a ZIP per language with fonts, a start guide, listing images and guides for Etsy, Gumroad, Payhip and Ko-fi. Use when the product sold is a presentation, a training deck, a slide-based quiz or a set of them, or when asked to design, fix or list one. Not for the sales page, documents a buyer fills in, spreadsheets, printables or ebooks; those have their own skills.
license: MIT
compatibility: Needs lfm, nothing else; prints, fit checks, schema checks, start guides and listing images are built in. Fonts come from Google Fonts. Works unsupervised; the owner's Google account makes the Google Slides masters.
---

# Build and ship slide decks with lfm

Generic business, pitch and report decks are free everywhere and replaced by AI deck tools; nobody pays
for a layout alone. Buyers pay for a deck that does a job they have to do: the content written, the
notes that let them present it tomorrow, the quiz that checks it landed. Their complaints about bought
decks: fonts that are missing, text that runs off the slide in Google Slides or Keynote, text boxes
instead of real layouts, a download that does not match the preview. lfm owns all of that: the Look
becomes the master and its layouts, every slide is laid out with the embedded fonts at the tallest line
any app sets, and every compile prints it. The content and the plan stay yours.

## Rules that always hold

1. **The concept is the brief.** [[.Deck.Concept]] plans every deck; when the set changes, change the
   concept first, with a Changelog line.
2. **The notes are the product.** A presented deck carries speaker notes on every slide: what to say,
   what to ask, what to show. The slide holds what the audience must read, the notes everything else.
3. **Write what a real presenter has.** Real-sounding places, names and figures; mark what the buyer
   changes as `==Riverside Allotment Society==` so it is highlighted in every app.
4. **Facts with a source.** Training content names the rules it rests on and their date, in the notes.
   State what holds; never add disclaimers, "not legal advice", "see a lawyer" or a word about how the
   deck was made: `deliver.meta` refuses them on slides, in notes and in listings. Whether an expert
   reviews the facts before release is the owner's call.
5. **Name games generically.** Brand names of game shows get listings taken down; lfm warns on them.
6. **Ask the owner** for the price, the seller name and the Google Slides step; never invent reviews.

## What sells

- Training kits a business must run: yearly safety, hygiene and data protection briefings, onboarding.
  Buyers pay for correct, dated content, the notes and the quiz, and for the record the law asks: who
  was trained, when, by whom, on what. A training deck ships that record: set `attendance: true` and
  lfm prints the attendance sheet participants sign. German and other languages are thinly served, and
  translating slide for slide is lfm's strength.
- Course and workshop kits for trainers: the deck, the notes as a trainer's guide, the quiz.
- Quiz and party games with the questions written, themed and seasonal; blank game boards are crowded.
- Smaller corners: activity slides for care homes, church and youth group games.

Etsy has banned AI-written "functional guides" since October 2026, and a training deck that tells
people how to act plausibly counts; Teachers Pay Teachers has announced a ban on AI-made resources.
Sell such decks on the page and Gumroad, Payhip or Ko-fi; quiz and game decks are fine on Etsy.

## Before you start

- Read the page's research (`lfm skills research`) for the buyers' words and complaints, and look at
  what competing kits include and charge.
- Add `"deliverables": {"deck": {"path": "<at least [[.Deliver.MinPath]] random lowercase letters and
  digits>", "version": "2027.1"}}` and `"seller": {"name": "…"}` to `lfm.json`. `lfm config .
  deliverables.deck` describes every key. Notes and quiz sheets print on US Letter and A4 for `en`, A4
  elsewhere; `"papers": {"en": ["letter"], "de": ["a4"]}` sets them per language.

## Phase 1: the concept

```markdown
# Decks: <product name>
## Buyer
<who presents these, to whom, when, from which app>
- Not for: <who it does not serve>
## Promise
<one sentence: what they have done once they presented it>
## Decks
| Deck | Job | Languages |
| --- | --- | --- |
| <file name> | <what the buyer does with it> | <empty for every language, else e.g. de> |
## Look
Text font: <family>
Heading font: <family, when headings take a second one>
Accent: <#rrggbb>
## Changelog
```

Take the faces and the accent from the product's own decisions: the page's concept.md Type and Palette
when the decks belong to the page's product. Families are Google Fonts under the OFL; the accent keeps
4.5:1 against white, since the cover sets its title in white on it. Office's own defaults (its palette
colours, Calibri with Cambria, Aptos, or only the system's standard sans and serif) are a warning,
`office.theme`: the deck would look like every template PowerPoint starts with. Typesetting, where the
set needs it:
`Tables:` booktabs, hairline or grid, `Headings:` bold or regular, `Heading color:` ink or accent,
`Text size:` <pt>, `Heading scale:` <times the level below>. What Look leaves out stays at lfm's base;
the documents' `Paragraphs:`, `Line height:` and `Ornament:` do nothing on a deck, and lfm says so.

## Phase 2: fonts

Put the static TrueType files of every family Look names in [[.Deck.Fonts]]/, with the family's
`OFL.txt`. The Google Fonts API lists them: `curl -s "https://fonts.googleapis.com/css2?family=<Family>:ital,wght@0,400;0,700;1,400;1,700"`
(spaces in the family as `+`) prints one `.ttf` link per face; download each; lfm reads each file's
family, weight and style from the file itself, so the names only help you. lfm embeds them in every
.pptx (PowerPoint), Google Slides knows the family by name, and the ZIP ships the files for Keynote users.

## Phase 3: the decks

One file per deck and language: `[[.Deck.Dir]]/en/<deck>.md`, `[[.Deck.Dir]]/de/<deck>.md`. The file
name is the deck's key in every language; its `title` is in the language and names the file buyers get.

```markdown
---
title: Annual General Meeting
minutes: 20
---
# Annual meeting of ==Riverside Allotment Society==
==12 March 2026==

---
## The season in numbers

- 48 plots, 46 let
- Water use down by a fifth

::: notes
What the presenter says and asks on this slide.
:::
```

- Front matter: `title` (names the file), `minutes` (the speaking time; lfm then holds the notes to it at
  130 words a minute), `slides` (the slide count it must have, when planned), `attendance: true` (prints
  an attendance sheet per paper: the slide titles as its contents, lines for date, trainer and place,
  rows for each participant's name and signature).
- A line `---` starts the next slide. The first `#` heading is the cover with an optional line below
  it; later `#` slides open sections; `##` titles every other slide; `###` sets a subheading inside one.
- lfm picks the layout from the content: text and lists; `::: columns` with two columns separated by
  `+++`; one picture; one `> quote` as a statement; a table; a `> note` below text. A picture and columns
  take a slide of their own.
- A checklist with `- [x]` on the right answers and `- [ ]` on the others is a quiz question: the slide
  shows A, B, C; the notes and the quiz sheet's answer key carry the answer. A paragraph above the
  answers is the question; else the slide title is. One question a slide.
- `::: notes` holds the speaker notes for the slide it is on: text, lists and tables.
- `![what it shows](images/plan.png)` places a PNG or JPEG from [[.Deck.Dir]]/images; at least 1680
  pixels wide for a full-width picture, with a description for screen readers.
- Quotes, dashes and ellipses become the language's typographic ones by themselves.

Run `lfm compile` after every change. `deck.source`, `deck.fonts`, `deck.theme` and `deck.package` are
errors and ship nothing; clear every `deck.design`, `deck.content` and `deck.layout` warning. Every
compile lays each slide out with the embedded fonts at the tallest line PowerPoint, Keynote and Google
Slides set, and names the slide whose title wraps past its lines or whose text would run off its box,
the notes page whose notes run off the paper, a slide with more than 60 words or seven points, without a
title or without notes. Translate decks slide for slide; lfm compares every language's slides and
layouts. `lfm dev` shows every deck slide by slide with its notes at `/_dev/`: read them there.

## Phase 4: Google Slides, optional, the owner's step

Only the owner's Google account can make the masters: upload a .pptx to Google Drive, open it with
Google Slides, share it as anyone with the link, viewer, and add its address to
`deliverables.deck.slides` as `"en/briefing"`. The start guide and the download page then carry a copy
link. Never edit a master after selling.

## Phase 5: listing, delivery, shops

Write [[.Deck.Listing]] in the product's own language, and `listing.<lang>.md` for each other language:

```markdown
# Listing: <product name>
## Title
<the job, the buyer, PowerPoint and Google Slides; up to [[.Listing.MaxTitle]] characters>
## Description
<the job the buyer has to do, the decks with their slides, minutes, notes and quiz as a list, the apps, the languages and that nothing is shipped; at least [[.Listing.MinDescription]] characters, no links>
## Tags
- <up to [[.Listing.MaxTags]] phrases buyers type, each at most [[.Listing.MaxTag]] characters>
## Price
<19.00 USD, the page's offer>
## AI
- Text: <none | assisted | generated>
- Images: <none | assisted | generated>
- Tools: <every AI tool used, each with its model>
```

The AI section answers the shops' own questions; it is never shown to buyers. A deck you drafted is
`generated`, however much it was edited; a false answer costs the owner their shop. Each shop's guide
says where the answer goes in that shop's form. Never put AI use or how the decks were made into a
description, a title, a slide, a note or an image. Run `lfm compile` until `deliver.listing` and
`deliver.shops` report nothing.

[[.Deliver.Selling]]

- Sold through the page (`sell: page`), the report prints the download address: one ZIP per language
  with every .pptx, its slides, notes and quiz sheets as PDF, the start guide and the fonts.
- Sold in shops (`sell: shops`), `distribution/deck/` holds every ZIP, the listing images and a guide
  per shop with every field; link the live listing back to the page's offer.
- Hand the owner the README: accounts, prices, tax and uploads are theirs.
- What lfm builds is what ships. Never repack, rename or edit its ZIPs, guides or images with a script
  of your own: such a copy is unchecked and goes stale on the next compile. When lfm cannot express
  what the decks need, say so in your summary.
