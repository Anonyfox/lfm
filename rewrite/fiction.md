# Fiction on rails: what one expensive novel taught us, and the lean design that follows

Status: research kept as the record of the romantasy case. The design is superseded by `book.md` (one
process for every book) and `storytelling.md`. **Superseded in part by `storytelling.md`:**
lfm targets unsupervised production by one agent harness, so every owner read below is optional, never a
step the loop waits for; quality signal lives in lfm's deterministic reader model. Source of truth stays `design.md`; the
book is built from `book.md` (2026-12-12), and the open decisions in section 6 are settled there.

## 1. The case: Romantasy Studio, book 1

A Grok bot produced a German office romance with tarot (36 chapters) by delegating drafting to Codex
(`FoxGrokBots/romantasy`, 1,093 commits, 24 Oct to 9 Dec 2026). It used the Go lfm book pipeline and built
everything else itself: a plan generator and validator, nine critic personas, a prose lint, stylometry,
cold-read, heat, A/B, benchmark, texture and cross-chapter repetition gates.

| Measure | Value |
| --- | --- |
| Plan text (BEATS, STYLE, bibles, briefs) | 94,000 words for a book planned at 82,800 |
| Book as shipped | 120,500 words (length became a "floor") |
| LLM judge calls on disk | about 7,600 (critics 2,413, benchmark 2,522, A/B 1,572, cold 647, heat 441) |
| Versions of chapter 1 | about 12; four of them after the owner approved one |
| Chapters that cleared every gate | 9 of 36; 23 installed "below bar" |
| How it stopped | usage limits three times, then "park for a week to save tokens", then "park it longer" |

Every human verdict on record, in order: the plan was "boring like a financial report"; the gate-passing
draft was "bland" and "I am unable to follow it … a mash of sentences"; the redrafted chapter 1 was "much
much better" (the only approval); a second reader found "no idea what Marie looks like", "extremely
dumbed down", "repetitive across chapters".

An independent close reading of the shipped book: correct, continuous, on-brief, and flat. It reads like
a careful case file of a love story, below a typical published German Liebesroman on voice, conflict and
heat. The few living pages (a mother's call about duck skin, a petty jab at a colleague, banter over a
chair from the cellar) all sit where the plan was silent.

## 2. Why it failed

### 2.1 Every instruction became visible text

A model follows instructions literally, and in fiction the instructions show:

- Dictated lines and beats were pasted in: last sentences, safewords, "taste the dressing", three sex
  scenes with the same mandated glasses choreography, the same position questions in every tarot reading.
- Plan data leaked as noise: seed times („Um 21:57 saß Marie…“), 122 spelled-out dates.
- Process rules became sentence templates. "Open each scene with what she does, where and why" plus "say
  what she wants right now" gave 90 of 142 scene openings starting with a time phrase, „Stuhl“ 173 times,
  "wollte" about 270 times. "Thomas asks and waits" gave „wartete“ 187 times. "Marie asks" gave „Ich
  möchte“ 111 times.
- Briefs as long as the chapter turned every fact into an obligation to insert (CH01-BRIEF: 2,274 words for
  2,300).

### 2.2 Every one-directional rule produced its mirror defect

| Rule or gate | What it pushed | The defect it caused | The rule added next |
| --- | --- | --- | --- |
| Critics and lint against explaining ("one stroke per point") | cut connective tissue | readers could not follow | "linking words freely" |
| Cold read counts only missing information | add explanation | recaps, 142 told-twice, "dumbed down" | "say it once" (the first rule again) |
| "Name emotions rarely" (also in Go lfm's own fiction skill) | gestures instead of feeling | distance; named emotion 0.19× published prose | "feelings may be named" |
| Length is a floor | grow every chapter | padding, then a repetition gate | synonym swaps to pass it |
| Pull score ≥ 7 | cheapest open question | 9 of 36 chapters end on a phone message | more pull gates |
| Cross-chapter phrase lint | change the words | „legte das Telefon weg“ → „schob das Telefon beiseite“ | — |

Each fix was local and lexical; the causes were upstream (plan density, mandated beats) and structural.

### 2.3 The judges could not judge

- All judges were the writer's own model. 94 % of about 15,800 critic scores were exactly 9. Seven of seven
  personas preferred the bot's chapter 1 to loved published passages. "Strong" scenes beat Emily Henry
  6/7 in most benchmark gates.
- Absolute scales collapsed into a narrow band, so bars inside it became coin flips: the unchanged CH31
  scored 6.5, 7, 6.5, 6.5, 6.5 against a bar of 7 and failed nine times.
- Swapping the judge model (sol → astra) failed an all-pass chapter on four of five gates. A/B votes
  tracked seat position (34 of 36 to "Version 1" on near-identical texts).
- Conjunctive noisy gates make the pass rate collapse regardless of quality.

The only instruments that tracked the humans: a context-free cold read with retell, book-level counts
against a published pool used as diagnosis, and A/B in both orders against the previous version.

### 2.4 What is inherent, and what was induced

Induced by the process, so fixable:

- **Over-planning.** Plans were too long, dictated content, and contradicted themselves across three
  generations of rules.
- **Measures used as targets.** Lint numbers and pull scores were handed to the writer.
- **Patching instead of redrafting.** Synonym swaps and "texture" stapled on.
- **No stopping rule and no cost ceiling.**

Inherent in today's models, so the design must work around them:

- **Mode collapse to the typical.** Instruction tuning, not the base model, homogenises output (Padmakumar
  & He 2024; Kirk et al. 2024). Typicality bias in preference data is the mechanism (Verbalized Sampling,
  Zhang et al. 2025). Output repeats the same plot combinations within and across models (Xu et al., PNAS
  2025).
- **Niceness.** LLM stories are "homogeneously positive and lack tension" and fail to build setbacks and
  climax (Tian et al. 2024). Fidelity drops steadily toward villains, steepest at egoists (Yi et al. 2025).
  In the book every conflict ends in a calm, articulated I-statement.
- **No self-judgement.** LLM judges of fiction correlate near zero with experts on craft tests
  (Chakrabarty et al., CHI 2024). The best off-the-shelf pairwise judge reaches 73 % agreement on reader
  preferences, and chain-of-thought makes it worse (LitBench 2025). Judges prefer their own text
  (Panickssery et al. 2024), longer text and ornament.
- **Long-range continuity.** Plot-hole detection is near chance; errors peak mid-book (FlawedFictions
  2025; ConStory 2026).
- **Weaker outside English.** GPT-4 was less creative in Spanish than in English (Pron vs Prompt 2024). No
  German study exists.

What works, with evidence:

- **Turning points in the plan.** Naming them in the plan lifts suspense by about 40 % (Tian).
- **Plans of even concreteness.** CONCOCT (Wang et al. 2023) gets more consistent pacing this way. DOC's
  hierarchical outlines beat flat plans by +22 points on coherence.
- **Picking from the tail of k options.** This gives 1.6–2.1× the diversity (Verbalized Sampling).
- **Human-seeded premises and exemplars over rules.** Few-shot style beats zero-shot. "Write like X"
  fails, and a plain description of the qualities works better (Marche).
- **Edits targeted at categories.** The LAMP taxonomy (Chakrabarty et al. 2025) covers awkward word choice
  28 %, sentence structure 20 %, unnecessary exposition 18 % and cliché 17 %. LLM span-flagging per
  category is near expert level (precision 0.21 against 0.23).
- **Regenerating a flagged span instead of banning words.** This is Antislop's finding.
- **Diversity and surprise.** These predict expert creativity ratings; syntactic complexity does not
  (Ismayilzada et al. 2024).

## 3. Principles

1. **The plan describes situations, wants and costs; it never writes the book.** No dictated lines, no
   mandated gestures, no verbatim hooks. A chapter row names what changes, for whom, what it costs and what
   resists. The plan has a word budget.
2. **Conflict is structural.** The arc names the setbacks, the worst moment, the climax and what the hero
   loses. Every cast member who opposes the hero has a self-serving want and a tactic, and may lie, sneer
   or win. Pettiness, envy and appetite are allowed on the page.
3. **Voice comes from an exemplar, not from rules.** Three short auditions of the opening page in
   different voices; the agent picks the one furthest from the genre's default (the owner may overrule). That page is the anchor every chapter is written against, plus
   at most eight plain lines of voice decisions. No "show, don't tell" dogma.
4. **Diverge where it matters, before writing.** For each chapter, list the obvious version and two
   unlikely ones that only this cast in this world would produce, and write a non-obvious one. Plot and
   scene choices only, never word choices.
5. **Draft whole chapters fresh; never patch sentences to clear a finding.** A finding is answered by
   redrafting the scene it names, from the plan and the anchor. At most two drafts per chapter before
   moving on; the whole-book pass comes once at the end.
6. **lfm measures; it never judges.** lfm checks are deterministic, take milliseconds, and target defects
   whose only honest fix is a better scene.
7. **Measure classes and distributions, not words.** A finding on a gesture class („nickte, wartete,
   lächelte, seufzte, zuckte mit den Schultern“) is not cleared by a synonym. Book-level ratios against
   human prose, with the worst instances quoted, are not cleared by a per-chapter tweak. No message gives a
   number to aim at.
8. **Canon is data.** Names, ages, looks, speech, the register each pair uses (du/Sie, you/first name),
   places and the timeline sit in one small table that lfm checks. They are not prose the model must
   remember.
9. **Optional owner reads** sit at the three points of most information: the voice audition, the first three
   chapters, the finished book. Everything else is cheap. The Next line asks for each read, and the
   concept records it with a date.
10. **Budgets are part of the design.** Expected model calls for a 36-chapter novel: about 3 for the plan,
    3 auditions, 36 drafts, at most about 15 redrafts, 1 cold retell per chapter where the harness can run
    a fresh-context reader, and one whole-book pass. That is under 120 calls, not 7,600.

## 4. Design

### 4.1 The concept (fiction)

The Go format (Reader, Premise, Cast, World, Arc, Hooks, Voice, Chapters, Matter, Imagery, Look) stays
in outline. These parts change:

- **Cast.** Each person gets: role, want, what they hide or fear, how they fight for it (tactic) and how
  they speak (one line). It sits beside a **Canon** table: name, age, looks (three concrete details),
  register per pair, and where they live and work.
- **Arc.** Named beats: the opening wound, the first setback, the midpoint, the worst moment, the climax,
  the ending and its cost. lfm checks they exist and sit in plausible places (the worst moment in the last
  third, and so on).
- **Chapters.** `# | Title | What changes | Cost or resistance | On stage | Words | File | Status`. A row's
  text is capped (about 40 words): it reads as a situation, not a script. The Hook is no longer a quoted
  closing line the prose must contain. A chapter's end is free.
- **Voice.** POV, tense, the anchor file (`voice.md`, the chosen audition), at most eight plain decisions,
  Avoid phrases. No mandated stylistic doctrine.
- **Reads.** `- Voice: approved 2026-12-14 (owner)`, `- Chapters 1–3: …`, `- Book: …`. These are dated
  lines the Next line asks for.
- **Plan budget.** The whole concept, the cast and the canon stay under about 5 % of the book's word target.
  Past that it is a finding: the plan is writing the book.

### 4.2 Checks, all deterministic

The book is about 120k words. Every check below shares one tokenisation pass. Budget: a whole-book check
in well under 100 ms.

| Rule | What it finds | Why the only fix is a better scene |
| --- | --- | --- |
| `fiction.canon` | Names not in the cast; a pair using the wrong register; a person's age, looks or place contradicting Canon; the timeline running backwards | Facts are facts |
| `fiction.bleed` | Runs of 6+ words copied from the concept into the prose; clock times and plan IDs | Plan text in prose is always a leak |
| `fiction.openings` | Scene and chapter openings sharing a template (a time phrase plus name plus verb, the same first word, the same setting verb), as a share of all openings with the worst examples | Openings are a structure; a synonym does not change the template |
| `fiction.endings` | Chapter endings sharing a device (a message sent or received, a decision announced, a question restated), the same way | The same |
| `fiction.tells` | Book-level rates against human fiction in the same language, by class: gesture verbs, counterfactual hedging („hätte gern“, „am liebsten hätte“), narrator certification („sie verstand, dass“, "which meant"), therapy register (I-statements, „Grenzen“, scripted apologies), not-X-but-Y, explained subtext right after dialogue | Classes make synonyms useless; the fix text says which scene to redraft |
| `fiction.echo` | Repeated 5+ word passages and repeated beats across chapters (the same joke, the same dinner shape), with a `callback` mark for deliberate ones | Carried over from Go, which caught a real repeat |
| `fiction.rhythm` | One book-level finding when sentence-length mean, spread or share over 25 words sit far outside human fiction (narration and dialogue apart) | Diagnostic; quotes the flattest stretch |
| `fiction.plan` | Plan over budget; rows that dictate (quoted lines, exact gestures); rows of very uneven concreteness; arc beats missing | Upstream causes, fixed before any prose |

What lfm deliberately does not do: LLM judges, quality scores, gates on noise, per-chapter rhythm floors,
emotion quotas. copy.machine (the AI-text detector) runs on fiction only once it has a fiction corpus; the
page-copy model would misfire on dialogue.

### 4.3 The writing loop (lfm-fiction skill)

1. Concept and canon. The owner decides the premise, the ending and the content limits.
2. Three auditions of page one; one becomes `voice.md` (the owner may pick instead).
3. Chapters 1–3, each written whole from: the anchor, Cast, Canon, Arc, its row, the end of the previous
   chapter and the next row. Diverge on the scene first (principle 4). The owner may read them; the loop does not wait.
4. The remaining chapters, the same way. After each, `lfm compile`, plus where the harness allows one cold
   retell by a fresh-context reader. The reader names "wait, what?" places *and* anything told twice, so
   it cannot ratchet one way. Its notes guide a redraft and are never a score.
5. The whole-book pass: read in one go, three one-star reviews (from Go), fix by redrafting scenes. Then
   the owner may read the book.

### 4.4 Nonfiction

Same pipeline, same no-judge stance. The Go value checks (first usable step, sources, Use phrases)
carry over. Bleed, echo and tells apply to both kinds; canon, openings and endings are fiction-only.

## 5. Calibration and validation

- **Tells and rhythm need human reference text per language.** Public-domain prose that reads modern
  enough: German from Projekt Gutenberg (Fallada, Tucholsky, Schnitzler, Zweig; authors dead
  over 70 years, so Kästner and Keun are not free); English from Gutenberg (Wodehouse in the US, Christie's early
  novels, Fitzgerald). Only statistics ship in lfm, never the text. LLM-side reference: drafts we generate
  ourselves.
- **The romantasy book is a labelled negative.** Every check above must fire on it where its readers
  complained, and stay quiet on the reference corpus.
- **End-to-end trial.** Give Codex (astra) the same premise as the romantasy book with the lean pipeline.
  Compare model calls, words kept against words generated, and a blind owner read of chapters 1–3 from
  both. Then a second, unrelated premise in English to guard against overfitting to one book.

## 6. Open decisions (resolved)

- **Reference corpus.** Use only public-domain prose; living authors' text never enters the repository.
  Resolved: only statistics from public-domain fiction ship (storytelling.md §5, reference
  distributions).
- **Owner reads.** Are the reads a hard stop? Proposed: the Next line asks and the book builds anyway, but
  the store packages wait for the book read. Resolved: no required owner reads; the loop is
  unsupervised (book.md §8).
- **The trial premise.** Reuse the romantasy premise (the best comparison), or a fresh one. Resolved:
  fresh premises, a German novella and an English guide (book.md §10).
