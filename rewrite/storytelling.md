# The reader model: one storytelling layer for every artifact

Status: research done 2026-12-12; phases 1, 3 and 4 built 2026-12-12 (`lib/lang`: `Split`, `Freq`,
`Syllables`, `Classes`, `Cohesion`, `Vectors`, `Norms`, `Reader`; `lib/book`), phase 2 built for
books (`book.reader`) and `lfm tools read`, not yet for pages and listings (section 8). Builds on
`fiction.md` (the romantasy case).
The source of truth stays `design.md`; once decided, this becomes a section there.

## 0. The constraint and the claim

**Constraint.** One agent harness (Codex, Claude Code…) produces any artifact end to end, unsupervised: a
landing page, a listing, an email, a deck, a document, a 120,000-word novel. There is no human read, no
second model and no guaranteed subagent. Whatever judges quality has to be lfm: deterministic, fast, and
the same on every run.

**What the romantasy case and the literature both show:**

1. The writer cannot judge itself. Same-family judges agree with experts at about chance level on craft.
2. Every number handed back to the writer as a target gets gamed, and every one-directional rule produces
   its mirror defect.
3. A small set of cheap text measures does track human reading:
   - processing cost: word frequency, sentence length, dependency distance;
   - coherence: entity overlap between adjacent sentences, semantic relatedness;
   - redundancy: restatement, explicit-connective density;
   - emotional dynamics: volatility of valence, negative excursions, where the turning point falls;
   - semantic speed: distance between consecutive passages;
   - concreteness.

   Several of these are validated against real outcomes: reading time, comprehension, ratings, reading
   depth, satisfaction, clicks.

**Claim.** lfm gets one shared **reader model**: a deterministic simulation of what a reader meets, unit by
unit, through any text. Every artifact is a sequence of units: page sections, slides, email paragraphs,
chapters and scenes. The same machinery measures a hero section and a novel. Storytelling becomes a
layer, not a book feature.

## 1. Three uses, kept apart (the anti-Goodhart architecture)

The romantasy machinery failed because measurement, steering and acceptance were one loop. Here they
are three uses with different rules.

| Use | When | What the agent sees | Gameable? |
| --- | --- | --- | --- |
| **Plan checks** | Before any prose | Findings on the plan: no setback, turning point too early, uneven row concreteness, dictated lines, plan over budget | No. Fixing the plan is the real fix |
| **Feed-forward** | Before writing each unit | A context packet: the plan slice, canon, open threads, what this book or page has already used too much of, the previous ending verbatim | Weakly. It shapes the next draft and is never a score to hit |
| **Findings** | After writing | Only defects whose honest fix is a better scene or sentence, named with their place, plus a fix that says *redraft this scene*, never *raise metric X* | Designed not to be (§3) |

The research behind the split:
- Tension, setbacks and turning points belong in the plan. Conditioning on turning points lifted suspense
  by about 40 % (Tian et al. 2024). The plan is checked for them before any prose exists.
- After writing, lfm checks **fidelity to that plan**, not absolute quality. For example: "the plan's worst
  moment, chapter 27, reads as the third most positive chapter of the book". The only way to clear that
  is to write the scene as planned.

## 2. What the reader model computes

One pass per text, shared by every rule. The engine runs per language; the data is listed in §5.

| Layer | Per unit (sentence, paragraph, section, scene) | Resources |
| --- | --- | --- |
| Tokens | Words, sentences (one splitter for all of lfm; today there are three), paragraphs, dialogue vs narration, quoted spans | Code |
| Lexical | Frequency (Zipf), length, syllables, concreteness, valence, arousal, class memberships (connectives by kind, cognitive verbs, gesture verbs, time and place shift markers, hedges, hype, therapy register…) | Frequency list, our own norms lexicon, hand-written closed classes |
| Entities | Names and nouns (German capitals make nouns nearly free; English uses a frequency-tagged noun list), first and last mention, adjacency overlap | Code + lexicon |
| Semantics | A vector per sentence and per window (frequency-weighted mean of word vectors) | Compressed aligned word vectors |
| Curves | Per window: valence, arousal, concreteness, semantic step size, cognitive-word share, shift markers | Derived |
| Structure | Openings, endings, repeated n-grams and repeated templates across units, positions of the plan's beats | Derived + plan |

Budget: a 700-word page in well under 2 ms, a 120,000-word book in well under 100 ms, all in one pass.
The hot loops (vector sums, n-gram hashing) go native if OCaml misses the budget.

## 3. Rules for the measures themselves

1. **Two-sided bands, never floors.** Every measure that can fail in both directions is a band around
   human text of the same register and language:
   - Cohesion: too low reads as incoherent; too high reads as over-explained (the reverse cohesion effect).
   - Shift markers: too many is confusing, too few is static.
   - Length: tolerance on both sides.

   One instrument covers both directions, so fixing one cannot breed the other unseen.
2. **Classes, not words.** A gesture-verb finding counts the whole class („nickte, wartete, lächelte,
   seufzte…“), so a synonym does not clear it. The same goes for therapy register, narrator
   certification, hedges and hype.
3. **Distributions, with instances.** Book-level and page-level ratios against reference text. Each
   finding quotes the worst instances and their places, so the agent redrafts those scenes and does not
   chase a number.
4. **Calibrated per register.** Fiction narration, fiction dialogue, landing copy and nonfiction prose each
   get their own reference distributions. Thresholds sit beyond what good human text shows, measured by
   the same rule-quiet tests lfm already uses.
5. **Fixes name actions on the text, never targets.** "Chapter 14 and 15 open the same way (time phrase,
   Marie, a chair): open each from what is new in it." Never "reduce openers to 30 %".
6. **Fidelity before absolutes.** Where a plan states intent (setback here, climax there, this section
   proves, this one offers), check that the text does what the plan says.
7. **No AI detector in the steering loop for fiction.** copy.machine stays a finding on pages and
   nonfiction, where it is calibrated. Optimising prose against a detector is the textbook Goodhart case.

## 4. The measures

The evidence grade is roughly A (field experiments or large causal datasets), B (one field or large
observational study), C (lab, vendor or craft knowledge).

### 4.1 Every text

| Measure | Catches | Evidence |
| --- | --- | --- |
| **Adjacent-sentence entity overlap; runs of sentences sharing nothing (NOCB)** | "Subsequent sentences barely relate to each other" | A–B: Coh-Metrix referential cohesion; centering (NOCB the strongest single metric); the entity grid predicts human coherence judgements |
| **Restatement:** sentence pairs with high content overlap or vector similarity, adjacent or not | Told twice, recaps, "dumbed down" | B: redundancy in summarisation (MMR); explicitation research |
| **Connective and meta-discourse density by class** (two-sided) | Over-explaining ("das heißt", "which meant") vs no links | B: Coh-Metrix deep cohesion; reverse cohesion effect |
| **Processing cost:** rare-word share, long sentences, Satzklammer distance (German), words before the main verb | Hard copy | A for word frequency and sentence length; tiny effects on clicks (r ≈ .02–.06), but real |
| **Concreteness of claims and headings** | Abstraction, generic copy | A–B: +1 SD concreteness gave about +9 % satisfaction and at least +13 % spend (Packard & Berger 2021); clicks (Banerjee & Urminsky) |
| **Cross-unit echo:** repeated 5+ word passages, repeated templates of openings and endings | Sameness | B: homogenisation; caught a real repeat in Go |
| **Class tells:** hype, triplets, not-X-but-Y, therapy register, narrator certification, counterfactual hedging, gesture verbs | The LLM register | B for sameness and AI-likeness; no conversion claim made |

### 4.2 Arcs: fiction, and any text that tells a story

| Measure | Catches | Evidence |
| --- | --- | --- |
| **Valence volatility** (spread of window-to-window changes) | Flat, uniformly positive | A–B: higher volatility gave higher film ratings and deeper reading in 30,000 articles, with causal experiments (Berger, Kim & Meyer 2021) |
| **Negative excursions:** count and depth of dips below the text's own mean; does the ending rise from a low? | No setback | B: LLM stories are "homogeneously positive" with fewer setbacks (Tian et al. 2024) |
| **Position of the largest turn** | Turns too early | B: Tian et al. |
| **Semantic speed** (distance between consecutive windows), with the ending weighted | Stalled middles, "the same stalemate again" | B: small effects on IMDb ratings (Toubia et al. 2021); direction flips for exposition |
| **Arousal mix:** anxious, excited and hopeful words vs sad and certain ones | Bland certainty | B: holds attention across 600,000 reading sessions (Berger, Moe & Schweidel 2023) |
| **Plan fidelity:** the plan's setbacks and climax show up in the curves where the plan puts them | Plan says danger, prose stays safe | Derived; the strongest guard against generic positivity |

Caveats: lexicon sentiment is noise below a few hundred words, so short copy gets beats, not curves. The
effects are small and depend on genre. These run as book-level and page-level findings, never as
sentence edits.

### 4.3 Long-form state: books, decks, sequences

- **Canon.** Names, ages, looks, register per pair (du/Sie), places, timeline. Each is checked against the
  prose.
- **State ledger.** After each chapter the agent writes a short state update: a summary, character
  changes, threads opened and closed, story time. lfm validates it against the prose:
  - every character named in the prose is in the update;
  - every closed thread was opened before;
  - story time does not run backwards.

  This keeps the memory from drifting on "vibes".
- **Thread and absence.** Setups not paid off; characters gone for more than N chapters.
- **Bleed.** Runs of 6+ words from the plan inside the prose; clock times and plan IDs.

### 4.4 Copy for conversion

| Check | Direction | Evidence |
| --- | --- | --- |
| Words before the first call to action, ideas per section | Flag padding, not length | A for requests to busy readers: 49 words got 4.8 % responses, 127 words got 2.7 % (Rogers & Lasky-Fink) |
| One primary action | Fewer distinct actions | B |
| Specific figures in benefit claims, each traceable to research or a source | More, and sourced | B: numbers and precision effects; unsourced precision is fabrication risk |
| Story element paired with a figure | Both present | B: statistics move beliefs, narrative moves intention (Zebregs et al. 2015) |
| Question as the main heading | Prefer a statement (warning) | A–B: question titles reduce engagement across 22,743 A/B tests (Fang & Wheeler 2026) |
| Positive-emotion inflation in headings | Lower | A for news clicks only; framed as sameness, not conversion |

Deliberately **not** built: gain/loss framing (effect ≈ 0), "be a helper" phrasing (failed
replications), certainty quotas, headline-length targets (vendor data contradicts itself), Flesch
grades tied to conversion claims, negativity for sales copy, "you" stuffing (reader-directed language
*lowered* clicks).

## 5. Data: what lfm ships

Decided with the owner (2026-12-12): the best data first, the licence second (as for libraries,
design.md §10), and the binary may grow for it; size is measured and optimised later.

- **Free licences of every kind are fine**, copyleft included: CC BY and CC BY-SA data ships as embedded
  files with a NOTICE beside lfm's MIT code; lfm is open source and sells no software.
- **Non-commercial (NC) and research-only data is the one exception.** NC restricts how the data is
  *used*, not only how it is sold, and lfm's users sell what they make with it (books, pages, products).
  Bundling NC data would put every user in breach while the MIT licence told them they were fine. The
  artifacts themselves never contain the data, so the risk sits with the use, not the output.
- **NC costs little here.** The best NC resources (the Köper and Schulte im Walde norms, SentiWS) are
  themselves projections or small hand lists. The same projection from a free seed gives a lexicon of
  the same kind under our own terms. An author's written permission (as wordfreq got from SUBTLEX)
  lifts the exception for that resource.

| Component | Source and license | Size (8 languages) |
| --- | --- | --- |
| Word frequency | wordfreq small lists, CC BY-SA 4.0 (includes SUBTLEX by permission, credited); frozen 2021, so free of LLM text | about 3–5 MB |
| Word vectors | fastText aligned vectors (one space for every language), CC BY-SA 3.0. Top 30–50k words, reduced to 48–64 dimensions, int8 | about 12–20 MB |
| Concreteness, valence, arousal | **Our own lexicon.** Seed: Glasgow Norms (5,553 English words, nine scales; CC BY, still to be confirmed for the data). Projected to every language through the aligned vectors, the method of Köper & Schulte im Walde, trained only on licensed seeds | about 2 MB |
| Closed classes (connectives by kind, cognitive verbs, gestures, shift markers, hedges, hype, therapy register, certification) | Written by us, MIT, per language, each with a quiet and a firing test | under 0.5 MB |
| Syllables | Go lfm's vowel-group count (`lib/lang/syllables.ml`), no data | 0 |
| Reference distributions | Statistics only, from public-domain fiction (Gutenberg: Fallada, Zweig, Schnitzler, Fitzgerald…), human web copy already in the copy.machine corpus, and the Upworthy archive for headlines | under 1 MB |

Total: about 20–30 MB in the binary. Not shipped: SentiWS, the Köper norms and NRC (all non-commercial),
and the Brysbaert and Warriner norms unless their authors grant permission. An n-gram surprisal model
(5–20 MB per language) waits for phase 2; it needs a clean training corpus.

## 6. The writing loop, one agent, unsupervised

Every artifact follows the same loop; the book is the longest instance.

1. **Plan.** It carries the arc (for a page: the spine from problem to stakes, mechanism, proof and offer;
   for a book: setbacks, worst moment, climax, cost) at even concreteness and within a word budget.
   lfm plan checks run until clean.
2. **Diverge.** For each unit, the agent writes the obvious version and two unlikely ones that only this
   cast or this offer would produce, then picks one that is not obvious. This shapes plot and claims,
   never word choice.
3. **Packet.** `lfm book next` assembles it in this order, so the most-used parts sit where recall is best:
   - the contract (voice anchor, POV, budget);
   - the arc and where this unit sits;
   - a story-so-far ladder;
   - canon entries in scope (by mention);
   - open threads;
   - the timeline;
   - the "already used too often" digest for this book;
   - the previous ending verbatim;
   - this unit's plan last.
4. **Write the whole unit,** at most about 2,500 words per write (scene by scene for chapters).
5. **Findings.** One revision limited to the flagged spans and scenes, then stop. No revise-until-clean
   loop: repeated self-revision homogenises text and drifts its meaning.
6. **State update.** lfm checks it against the prose.
7. **At act boundaries,** lfm reports pacing, absence and repetition across the book. The agent may revise
   the *remaining* plan; it never rewrites finished chapters except to fix a contradiction.

Expected cost for a 36-chapter novel: about 120 model calls.

## 7. Validation: how we know a measure earns its place

Every measure must pass all three before it reports:

1. **Separates.** On held-out text it separates human reference prose from LLM drafts of the same
   register. We generate those drafts ourselves, the way the copy.machine corpus was built.
2. **Agrees with the humans who complained.** On the romantasy book it fires where Fox and his wife
   complained, and stays quiet where readers loved a passage.
3. **Agrees with outcomes where outcomes exist.** Headline measures get checked against the Upworthy A/B
   archive (32,487 real experiments), and coherence and readability against the CLEAR corpus (MIT).

End-to-end trial: Codex with astra writes, unsupervised, a German novel from the romantasy premise, an
English novella, and a landing page. We compare model calls, words kept against generated, and the
measures before and after.

### 7.1 Evidence so far (2026-12-12, `rewrite/train/probe.exe`)

Groups compared:
- 226 German and 232 English samples of human fiction, about 3,000 words each, from public-domain novels:
  Mann, Fontane, Schnitzler, Kafka and Musil; Fitzgerald, Hemingway, Christie, Lewis and Wodehouse;
- the 36 chapters of the romantasy book, as the overnight draft and as shipped;
- the copy.machine corpus: human web text and generated text.

AUC is the share of human/romantasy pairs in which the human sample scores higher:

| Count (German fiction) | Human p10/p50/p90 | Romantasy p10/p50/p90 | AUC |
| --- | --- | --- | --- |
| Echo: content words repeating a word from the 25 before | 0.02/0.03/0.05 | 0.01/0.02/0.02 | 0.96 |
| Contrast connectives per 1,000 words | 9.1/14.9/21.8 | 4.1/7.6/11.4 | 0.93 |
| Time connectives per 1,000 words | 12.5/18.0/24.0 | 24.1/29.0/32.6 | 0.03 (romantasy higher) |
| Consequence connectives per 1,000 words | 4.9/9.2/15.4 | 2.6/5.1/7.5 | 0.83 |
| Restating phrases per 1,000 words | 0.3/1.0/2.3 | 0.9/1.7/2.8 | 0.31 |
| Semantic speed: meaning moved per 250-word passage (1 - cosine) | 0.28/0.36/0.45 | 0.18/0.22/0.27 | 0.98 |
| Meaning similarity of neighbouring sentences | 0.18/0.22/0.26 | 0.19/0.21/0.22 | 0.64 |
| Neighbouring sentences sharing a word | 0.12/0.18/0.30 | 0.04/0.07/0.11 | 0.98, but confounded |
| Mean sentence length | 13.4/17.6/26.5 | 9.0/9.8/11.0 | 1.00 |

What the evidence says about each measure:

- **Echo is the measure to keep.** It does not depend on sentence length: human fiction sits near 0.03
  at every length from 12 to 30 words. It also separates human from generated web text (AUC 0.84 in
  German, 0.91 in English). It measures the generated-text habit of naming the same thing with a new
  word each time, and readers follow what a passage is about by repetition.
- **Semantic speed is the second measure to keep.** The romantasy book's 90th percentile sits below
  human fiction's 10th: its story stands still, which is "the same stalemate again" in the studio's
  own diagnosis. Its direction flips for exposition (Toubia et al.), so it applies to stories only.
  English human fiction sits at 0.33, close to German, once each language's vectors are centred on
  their own mean.
- **Meaning similarity of neighbouring sentences is out for fiction.** It does not separate (AUC
  0.64).
- **Shared words between neighbouring sentences is out.** Most of its signal comes from sentence length,
  so it reports nothing that sentence length does not already.
- **Contrast and time connectives work best as a pair.** The romantasy book scaffolds time heavily and
  rarely sets one thing against another, which fits the research on tension-free generated fiction.
- **The emotional measures** (added 2026-12-12) are the word ratings of `Norms`, predicted from the
  vectors by weights fitted on English human ratings. The ratings come from the Glasgow Norms and
  the Lancaster Sensorimotor Norms, both CC BY 4.0. Cross-validated r: concreteness 0.85,
  imageability 0.81, valence 0.79, arousal 0.66, dominance 0.64, perceptual strength 0.57. On German
  fiction:

  | Measure | Human p10/p50/p90 | Romantasy p10/p50/p90 | AUC |
  | --- | --- | --- | --- |
  | Arousal of content words | 4.66/4.73/4.79 | 4.46/4.55/4.63 | 0.98 |
  | Valence swing between passages | 0.14/0.21/0.28 | 0.09/0.14/0.19 | 0.81 |
  | Valence (mean) | 5.21/5.38/5.48 | 5.41/5.46/5.57 | 0.18 |
  | Concreteness | 4.08/4.21/4.37 | 4.28/4.45/4.63 | 0.08 |

  - Arousal and valence swing are judged.
  - Valence and concreteness are shown only. The generated novel is more positive (the positivity
    bias), but the right mood depends on the genre. It is also *more* concrete, full of office
    objects, so concreteness is no fiction defect.
  - With eight judged fiction measures, warnings need three out of range: 1–2 % of human chapters
    and every romantasy chapter.
  - The book arc does not separate fairly. In the human novels (classics, many tragic) the low point
    mostly falls in the second half; a romance ends high by design. It is shown, and the book check
    will compare it with the plan's own worst moment.
- **These numbers are not thresholds yet.** There is one generated novel, in one language, against
  modernist and realist classics. English generated fiction and modern commercial prose come from the
  end-to-end trial before any band is set.

### 7.2 Overfitting audit (2026-12-12)

**Ranges.** The first ranges came from 226 samples of only 8 German novels. Samples from one book are
not independent, so the effective sample was 8 styles, and the ranges came out far too narrow:

| Held-out human novels | Chapters | Warned under the first rule |
| --- | --- | --- |
| German (Marlitt, Ganghofer, Kellermann, Wassermann) | 169 | 17 % |
| English (Montgomery, Heyer, London, Wharton, Burroughs, Doyle) | 184 | 5 % |

The in-sample rate had been 1–2 %. The fixes:

- **A wider reference.** 128 public-domain books: 66 German and 62 English, from authors born 1860 or
  later, one book per author, at most 8 samples each, so that no book outweighs another.
- **Book-level evaluation.** Every rule was evaluated by leaving out whole books.
- **Held-out AI fiction from another model family.** Claude wrote 12 chapters, 6 in German and 6 in
  English, across six genres each, including romance and romantasy. The romantasy book is GPT.

| Measure (outer 2.5 % of human) | Held-out human de/en | Claude de/en | Romantasy (GPT) |
| --- | --- | --- | --- |
| Intensity (arousal) low | 1 % / 0 % | 100 % / 50 % | 44 % |
| Contrast low | 0 % / 0 % | 0 % / 66 % | 0 % |
| Time signposts high | 0 % / 0 % | 0 % / 0 % | 94 % |
| Pace low | 6 % / 1 % | 0 % / 0 % | 41 % |
| Mood swing low | 4 % / 1 % | 16 % / 16 % | 19 % |
| Echo low | 16 % / 1 % | 0 % / 0 % | 27 % |

What this says about each measure:

- **Intensity is the general signal.** It fires across both model families and both languages.
- **Contrast catches some AI fiction.** It flags four of the six Claude English chapters.
- **Time signposts, pace and echo were mostly traits of one GPT book.** Time signposts and pace stay
  judged, because they never fire on human text.
- **Echo is shown only.** Its five-letter key handles German inflection and compounds badly, and it
  flags 16 % of held-out human German chapters.
- **Sentence length is judged "low" only.** Long sentences flagged human stylists.
- **Prose measures are shown only** until they get a held-out test.

**The rule.** Two judged measures beyond the outer 2.5 % of human fiction. With leave-one-book-out
evaluation it warns 2.2 % (de) and 3.2 % (en) of reference chapters. As shipped, it warns:

| Set | Chapters warned |
| --- | --- |
| Held-out human (353 chapters) | 0 % |
| Romantasy | 75–81 % |
| Claude English | 67 % |
| Claude German | 17 % (its intensity is low in all 6; one measure alone never warns) |

**Data size, ablated:**

- **Vocabulary.** Cutting to 20k words per language loses nothing measurable: rating r 0.78–0.85 and
  speed AUC 0.96, against 0.97 at 40k. The vectors fell from 20 MB to 11 MB.
- **Dimensions.** Dimensions cost more than vocabulary. At 32 dimensions, arousal falls from r 0.66 to
  0.61; at 16, to 0.53.
- **A subword model** (fastText-style hashed character n-grams distilled from the vectors) gives words
  it never saw a vector at cosine 0.50 (de) and 0.44 (en), and a valence that correlates r 0.53 / 0.47
  with the real one. That is useful only as a fallback for unknown words. Content-word coverage is the
  real gap: the 20k table covers 66 % of content tokens in German literature (73 % at 40k) and 86 % in
  English.

## 8. Phases

1. **One text core.** Done 2026-12-12:
   - `Lfm_lang.Split` is one splitter for all of lfm. It replaced the copy engine's, the site rules' and
     copy.machine's own, and copy.machine was refit on it with neutral results.
   - `Freq` holds wordfreq for the 8 languages.
   - `Syllables`, Go's vowel-group count, was ported and then removed unused (2026-12-12); a measure
     that needs syllables counts them with hypher.
   - `Classes` holds function words, pronouns, connectives by kind and restating phrases for the 8
     languages.

   Porting the Go book checks moves to phase 4.
2. **Coherence and redundancy** (two-sided) on pages, listings, documents and books. Started
   2026-12-12:
   - `Cohesion` counts echo, connectives, restating and passages.
   - `Vectors` gives semantic speed.
   - `Reader` judges against human ranges.
   - `lfm tools read` reports it all, with warnings when two measures fall outside the human range.

   The book's rule, `book.reader` (fiction; nonfiction's measures are shown until validated), came
   with the book (book.md). The page and listing rules follow once trials confirm their ranges.
3. **Vectors and the norms lexicon.** Done 2026-12-12: the vectors, semantic speed, `Norms` (six
   rating scales for 8 languages from 65 weights each) and the arc measures in `lfm tools read`.
4. **Long-form:** canon, ledger, packet (`lfm book next`), echo and template checks, plan checks. Book EPUB
   and PDF ride on the printable pipeline. Done 2026-12-12 in `lib/book` (book.md): cross-chapter
   repetition and opening shapes went into the packet, not into findings (book.md §9), and the PDF
   has its own paginator over the same Blitz and Krilla.
5. **Copy-conversion checks,** calibrated on Upworthy.
6. **Trials,** then the skills (book, fiction, implementation) rewritten around the loop. For books,
   done 2026-12-12: two trials (book.md §10) and one `lfm-book` skill for fiction and nonfiction.
   The implementation skill is not rewritten around the loop yet.

## 9. Open points

- **The data bundle** (wordfreq, fastText aligned, Glasgow): approved by the owner 2026-12-12.
- **The Glasgow Norms' data license** must be confirmed. Brysbaert's 40k English concreteness norms would
  be better, but only with the author's written permission; the owner would have to ask for it.
- **A native stemmer** (Snowball rules; BSD-licensed algorithms) is either a small Rust crate or our own
  port. A port is preferred if it fits under 500 lines per language.
