---
name: lfm-design
description: Turns an lfm project's research into [[.ConceptFile]], the single brief implementation builds from - buyer, decision path, mechanism, design axes, the chosen direction, page spine, palette, type, form, imagery, motion and copy, every decision cited to research IDs. Use after research is collected and before building or rebuilding a page, when new research batches should reshape an existing page, or when asked to design, concept or art-direct an lfm page or the look a whole site shares. Not for collecting research or writing the page's code.
license: MIT
compatibility: Needs the research files of the project; works with any toolset. lfm checks the result on every save.
---

# Design for an lfm page

The page a model designs from its own taste is the typical page. This skill designs from the research
instead: what buyers wrote decides what to match, what competitors show decides what to break from, and
every decision in [[.ConceptFile]] names the evidence it stands on. [[.ConceptFile]] is the only file you
write; it is the whole brief for implementation, so a decision missing from it is a decision nobody made.

## Rules that always hold

1. **The research is the only source of taste.** Read [[.Voices]] and [[.Competitors]] in full, and in a
   site its `_research/` too, and cite them by ID (`V012`, `P003`, `SV004`, `SP001`) wherever a decision
   rests on them. Your preferences, other pages and examples are no evidence: they pull to the average.
2. **Derive, do not recall.** When a concept exists, re-derive voices and axes from the research as it
   is now instead of copying the old interpretation forward.
3. **Write only [[.ConceptFile]].** No markup, styles or assets in this phase.
4. **Strike before you choose.** The first two directions you write are the most probable; they are
   always struck. Choose by recorded criteria, never by feel: preference favours the typical.
5. **Check defaults after choosing, never before.** lfm reports generator defaults in palette, type and
   imagery once the concept is written; naming them while ideating makes them likelier.
6. **Never invent what the owner decides.** The product, price and delivery come from the owner, the
   `offers` in `lfm.json` or the user; content the mechanism needs comes from sources. Write
   `Open: <question>` for whatever you cannot source; implementation resolves it before building that part.

## Before you start

- lfm's answer must show no `research.*` finding, and the research the page stands on must meet its
  minimums ([[.MinVoices]] voices from [[.MinPlatforms]] platforms, [[.MinPeers]] peers), or half of
  them under a named shortfall. Otherwise collect research first (`lfm skills research`).
- Read `intensity` (`lfm config <page> intensity`): `restrained` (the default), `balanced` or
  `immersive`, set by the owner in `lfm.json` (a site's floor in `lfm-root.json`, pages only raise it). If
  the research calls for more, ask the owner; the level lives in config, the concept says why.
- Choose the mode:
  - **New**: no concept yet. Write every section.
  - **Rebuild**: a page exists without a concept (the starter page of `lfm init` does not count). Write
    `## Diagnosis` first (what is generic, what is strong, what the visitor came to do), then set the old
    page aside until a direction is chosen.
  - **Grow**: research gained a batch since the concept's last changelog entry. Re-derive voices and axes
    from the whole files, then classify each change: depth (a new phrase, objection or proof: edit the
    affected sections), shift (an axis moves because the balance of evidence flipped, not because new
    items are vivid: redo only the decisions on that axis), or reset (the buyer or the core job was wrong:
    start a new concept). Keep the `## Qualities` intact unless the evidence says otherwise, and log it.
  - **Site look**: a site root may hold its own [[.ConceptFile]] with the sections every page shares,
    usually Palette, Type, Form, Imagery and Copy, citing only site research (`SV`, `SP`). A page's
    concept inherits each section it omits; a section it writes replaces the site's whole.

## Workflow (the sections in order, each building on the one before)

1. **Voices.** Code the voices: the phrases buyers use, the feelings they want and dread, their rituals
   and in-jokes, what they photograph and film and how, their complaints about current options.
   At least [[.Design.MinVoiceNotes]] observations, each citing its voices. When the research reaches wider than
   the offer, code what concerns the offer's job and say in Buyer which part of it the page serves.
2. **Buyer.** Who arrives, from where, what just happened, what they compare against, what they must
   believe to pay, and the hesitation most likely to stop them.
3. **Decision path.** The visitor's questions in order, each with the job of the section that answers it:
   recognize the offer, get first value, see proof beside the claim, meet the objection at the decision,
   the offer itself, what happens after paying. At least [[.Design.MinPathSteps]] steps.
4. **Mechanism.** What the visitor does on the page: a tool or calculator, a configurator, a sample to read
   or use, an explainer, a diagnostic or quiz, a comparison, a game, a simulation, or a plain answer. Score
   the candidates on speed to first value, strength of proof, effort, honesty risk and share value. Choose
   one, reject at least [[.Design.MinRejected]] with reasons. A plain page wins when it serves best. Data
   the mechanism needs and the research lacks is an `Open:` line.
5. **Offer.** What the buyer pays for, the price and how it arrives, from the owner, the config's
   `offers` or the user. Research tells you the hesitations around it, not the facts.
6. **Facts.** At least [[.Design.MinFacts]] checked facts true of this subject and hardly any other:
   numbers, units and timings, textures, sounds and light, tools and vocabulary, failure modes and
   rituals, places. Words that only rate or label a style are not facts; a fact can be checked against the
   subject. Each fact cites its source: a research ID, a web link, or a relative Markdown link to an
   existing file inside the site.
7. **Axes.** At least [[.Design.MinAxes]] design axes on which the data separates. Per axis: the market
   position with the peers that hold it, the voice position with the voices that hold it, and your chosen
   position: break from the market where it clusters, match the voices; where both agree, the axis is free,
   so choose by the spine and the sparks. Then imagine the page a generator makes for this topic with no
   research; if a chosen position lands there, it is no break, unless it is the subject's literal material
   and the voices support it.
8. **Sparks.** [[.Design.MinSparks]] to [[.Design.MaxSparks]] details that are specific, surprising, recur
   in the voices (two or more IDs each) and appear in no peer. Check the competitor files before you call
   something unused.
9. **Directions.** Write at least [[.Design.MinDirections]] directions fast, each built from a spark and
   three facts, seen through ordinary people in the topic rather than a visionary. Make them differ in
   representation (scene, notation, data, type, sound, plain tool), interaction, time and what the visitor
   takes away. Write them in the order they come. Push each one further, on a continuation line, before
   judging any. Then strike, with the reason: the first two; any whose one-line description still works
   with a competitor's product swapped in; any that matches the market baseline on opening, palette,
   imagery or mechanism; any that slows the first value; any that is merely tasteful where the voices are
   not. Mark exactly one as chosen.
10. **Concept.** The chosen direction, pushed once more: what would make it astonishing without slowing
   the visitor? Say how it builds on its sparks.
11. **Spine.** The page's sections in order, each with its job and the evidence it shows. At `balanced`
   and `immersive` intensity each section also plans what it brings:
   `<section>: <job> · media: <what> · moment: <what moves> · interaction: <what responds>`, with `none`
   only where the level allows it. The Imagery table then has a row for every section that brings media.
12. **Visual system.** Grounds are white, cool or neutral grey, dark, or a saturated colour from the
   subject; never cream, beige, ivory or other warm off-whites, and no paper, parchment or notebook styling
   (grain or noise overlays, ruled lines, torn edges as page decoration); lfm fails on them. Derive palette,
   type, form, imagery and motion from the concept and the axes. For each, list about eight candidates of
   your own in your notes (not in the file), estimate the chance a typical generator picks each, and
   choose one below roughly 10% that serves the spine. Cite a voice, peer or fact for it: type and form
   rarely appear in voices, so derive them from facts and the topic's own artifacts (signs, labels, tools,
   documents) and cite those. Declare every colour the page will use; one text and ground pair must reach
   4.5:1. Plan the images by job (protagonist, proof, atmosphere, explanation, share preview), with art
   direction taken from what the buyers photograph and film. Plan motion for the page's intensity:
   - `restrained`: one orchestrated moment at most, plus feedback; more is a finding, lean means lean.
   - `balanced`: two to four moments, media in at least half the sections, every section bringing at
     least two registers beyond text.
   - `immersive`: media, a moment and an interaction in every section, scroll-linked scenes, no two
     neighbouring sections laid out alike.
   At every level, movement stops under reduced motion and anything moving longer than five seconds can
   be paused. Decide feedback and what each moment shows instead with reduced motion.
13. **Copy.** The buyers' own words to use, the tone, and the words to avoid, each citing voices. Write the
    exact phrases as `Use: "…"` and `Avoid: "…"` lines; lfm holds the page to them. Only the leading quoted
    list counts on an Avoid line; explanation text or IDs end the list. On English pages, simple s, es, ed
    and ing forms of the final Use word count too; other languages keep exact word forms.

14. **Deliverables.** A product the page sells (a folder in `deliverables/`) is planned here before it
    is built, one `### <Kind>` block each (`### Printable: sample` for `printable-sample/`): `Spark:` the idea that organizes it, from a detail of the
    buyer's world (the unit they think in, a ritual, a number they live by), citing the voice;
    `Device:` the visual mark drawn from the Spark that recurs on every page, so one page alone names
    the product; `Art:` its pictures and their source (drawn by you, the owner's, licensed, generated),
    or `none:` and why; `Better:` what buyers miss, cited; the versions anyone would build first,
    struck with reasons. It is set in this Palette and Type, as the page that sells it.

A hub that routes to other pages and sells nothing itself lists them from `site.pages`, one named link
each, with ItemList JSON-LD in the `jsonld` config; offers stay on the pages that sell.

## [[.ConceptFile]] format

Use exactly these headings in this order; the words under them are yours. `Diagnosis`, `Qualities` and
`Changelog` are optional, `Deliverables` too while the page sells no product; every other section is required in a page's concept, inherited or written.
Replace every `<…>`.

```markdown
# Concept: <project>

## Diagnosis
<only when rebuilding: what is generic, what is strong, what the visitor came to do …>

## Voices
- <observation in your words …> V001 V014

## Buyer
<who arrives and why, citing voices …>

## Decision path
1. <question the visitor asks …> → <job of the section that answers it …>

## Mechanism
Chosen: <mechanism and why …>
Rejected: <alternative …>: <why …>

## Offer
Product: <what the buyer pays for …>
Price: <amount and currency …>
Delivery: <how and when it arrives …>

## Facts
- <fact true of this subject …> V007 or P002 or https://source

## Axes
| Axis | Market | Voices | Chosen |
| --- | --- | --- | --- |
| <axis …> | <position …> P001 P004 | <position …> V003 V019 | <position …> |

## Sparks
- <recurring detail no peer uses …> V011 V023

## Directions
1. <name>: <direction …> V011 → struck: <reason …>
  <the direction pushed further …>
2. <name>: <direction …> V023 → chosen
  <the direction pushed further …>

## Concept
<the chosen direction pushed once more, built on its sparks …> V011

## Spine
1. <section …>: <its job and the evidence it shows …>

## Palette
| Role | Color | Source |
| --- | --- | --- |
| <role …> | #rrggbb | <where it comes from …> V005 |

## Type
| Role | Family | Source |
| --- | --- | --- |
| <role …> | <family>, <fallback families>, <generic family> | <why this face …> |

## Form
<shape, corners, edges, elevation and the layout idea …>

## Imagery
| Image | Job | Art direction | Kind | Source |
| --- | --- | --- | --- | --- |
| <image …> | <job …> | <art direction …> V008 | <photo, generated, illustration, render or screenshot> | <who makes it, from what …> |

## Motion
Intensity reason: <what the research shows …> V008 or P002 or https://source
Moment: <one moment for restrained; several on separate lines for balanced and immersive …>
Feedback: <motion that answers the visitor …>
Reduced motion: <what each moment shows instead …>

## Copy
- Use: "<the buyers' exact phrase …>", "<another …>" V002
- Avoid: "<word the page must not say …>" V030
- <tone and other rules …> V005

## Deliverables
### <Kind of product, or Kind: name for deliverables/<kind>-<name>; one block per folder …>
Spark: <the idea that organizes the product, from a detail of the buyer's world …> V004
Device: <the visual mark from the Spark that recurs on every page …>
Art: <the pictures, and drawn | the owner's | licensed | generated; or none: why …>
Better: <what buyers miss in the products they have now …> V031 P012
- <the version anyone would build first …> → struck: <why …>
- <the next obvious version …> → struck: <why …>

## Qualities
- <approved quality implementation must keep …>

## Changelog
- <YYYY-MM-DD>: <what changed, from which research batch, what was kept …>
```

- Citations are bare IDs anywhere in the text. Every ID must exist in the research the page stands on.
- `Intensity reason:` is required above `restrained` and cites research or a source, never the level.
- A deliberately imageless page writes `None: <reason>` under Imagery instead of the table.
- Kind is `photo` for evidence (people, the product, places); `generated` only illustrates, and lfm
  fails a generated file elsewhere (`images.generated`). Name the Image cell as its file or alt text will.
- `Open: <question>` is a question for the owner, on its own line in any section or as the value of an
  Offer field (`Price: Open: <question>`) or a table cell; lfm lists each one. Write notes as plain text.
- The verdict ends a direction's first line; the pushed version continues below it.
- Every list item stays on one line or continues on lines indented by two spaces.

## Checked on every save

lfm names each `concept.*` finding on every save (sections, citations and their spread, generator
defaults, grounds, deliverables); `concept.open` stays until the owner answers. Reread it as the implementer:

- Could someone build the page from this file alone, asking only the `Open:` questions?
- Does every axis's chosen position show up in the spine, the visual system or the copy?
- Would it still work with a competitor's product swapped in? Then it is a theme; back to the directions.
- Is anything justified by taste, another project or an example page rather than an ID or a fact?

## Gotchas

- A spark that appears in a peer is the market, not a spark.
- Many IDs on a line do not make a weak claim strong; colours from your usual kit are not research.
- Research voices are evidence, not customers: the page never shows them as testimonials or reviews.
- lfm holds the page and its products to this file (`concept.fidelity`); change it first, logged.
