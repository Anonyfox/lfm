# Generator defaults and intensity (step 8): spec

Status: designed and built 2026-12-14, on the owner's go: step 8 end to end, refactoring what stands in the
way. It finishes design sections 13 and 14. What is already built is not repeated: the copy engine's
17 rules, copy.machine (refit, `train/report.md`), the 22 design rules on computed styles,
`data-reason`, the tells vocabulary in 8 languages, the intensity key with its tighten-only merge,
and the concept's motion fields.

Owner decisions of 2026-12-14: the human pages of design.machine come from the Internet Archive
(2019 snapshots of the domains of copy.machine's C4 sample, capped at about 400 MB in
`~/.cache/lfm-corpus/pages`); the generated pages from about 120 single-file pages written through
the OpenAI API (at most $15), plus the pages of the unsupervised Codex trials.

## 1. What is missing

| Area | Today | Step 8 |
| --- | --- | --- |
| Language packs | tells in 8 languages; reveal, hype, superlative, food filler, trailing clause, triad, comma chain, population numbers, weak action labels, stock section headings and proof claims in English and German at most | every list in all 8 languages, one data file per language, each entry with text it must and must not match, run by the tests |
| Images | stock hosts in `design.proof` | provenance read from the image file (C2PA, IPTC/XMP digital source type, generator signatures); the Imagery table states each image's kind; `images.generated` |
| Surfaces | copy engine on pages, text files and Markdown deliverables; design rules on pages | the copy engine on every text a buyer reads (download pages, listings, start guides, workbook guides); design rules on printables and download pages; a stock-theme check for decks and documents |
| design.machine | none | features from painted frames, two corpora, a fitted and calibrated model, `design.machine` (error) |
| Sameness | `copy.cross-page` | `design.cross-page`: perceptual hashes of section frames across pages |
| Intensity | a key, a concept field, `/_dev/` shows it | the seven registers measured per section, the contract per level as errors, budgets that follow the level, the rules that apply at every level |
| Severity | strong design signals are errors | the same for every strong signal named in section 13; weak ones warn and add up in `design.defaults` |

## 2. Language packs

`lib/lang/data/pack/<lang>.txt`, read by `Lfm_lang.Pack`, beside the tells (which stay where they
are: copy.machine's features read them, and a change to them means a refit). One section per list:

| Section | Read by |
| --- | --- |
| `[reveal]` | `copy.reveal`: the "not X, but Y" frame of the language |
| `[negation]` | `copy.negative-list`: the words that open a negative item |
| `[superlative]`, `[hype]`, `[food]` | `copy.superlative`, `copy.hype`, `copy.food-filler` |
| `[benefit]` | `copy.trailing-clause`: the participles and relatives of a trailing benefit clause |
| `[adjective]` | `copy.triad`: adjective endings |
| `[conjunction]` | `copy.triad`, `copy.comma-chain`: "and", the subordinators |
| `[population]`, `[percent]` | `copy.unsourced-number` |
| `[actions]` | `copy.actions`: labels that say nothing on their own |
| `[sections]` | `design.sections`: the stock section headings (how it works, testimonials, FAQ, …) |
| `[proof]`, `[proof-nouns]` | `design.proof`, proof furniture: "trusted by", "as seen in", and who |
| `[photo-to-come]` | `copy.placeholder`: the label of a picture nobody has put in yet, at the start of a text |
| `[hedges]` | copy.machine's hedge habit and the deliverables' hedge checks, where they read lists now |

Each entry may carry `  + text it matches` and `  - text it must not` lines under it; every section
of every language has at least one of each, and the test runs them all. A rule's pattern is the
union of the page language's section (every language's for an unknown one, as the tells are); the
`language` field of the copy engine (`Any | En | De`) goes. One automaton per language still scans
the text once.

## 3. Images

- **Provenance** (`Lfm_native.Image` reads it with the header, no second decode): a C2PA manifest
  (JUMBF in JPEG APP11, PNG `caBX`, WebP/AVIF `C2PA` boxes) whose actions or assertions name
  `trainedAlgorithmicMedia` or `compositeWithTrainedAlgorithmicMedia`; XMP or IPTC
  `DigitalSourceType` with those values; generator signatures (PNG `parameters` text of Stable
  Diffusion tools, `Software`/`CreatorTool` naming DALL·E, Midjourney, Firefly, Imagen, Ideogram,
  Flux and the like). The answer is `Photo | Generated of string (* what said so *) | Unknown`.
- **The plan**: the Imagery table gains a `Kind` column (`photo`, `generated`, `illustration`,
  `render`, `screenshot`); `concept.format` requires it, `concept.defaults` keeps judging the art
  direction.
- **`images.generated`** (error, no exemption): an image that says it was generated stands where the
  concept plans no generated image, or stands in for a person, the product or a place (its
  alternative text or figure caption names one, or its Imagery row's kind is `photo`). Rows are
  matched to images as `concept.fidelity` matches them.
- Stock hosts and placeholder services stay in `design.proof`.

## 4. Every surface

- The copy engine and copy.machine read the download pages (sold and free), shop listings
  (`listing.md` in every language), start guides and a workbook's guide sheet: wherever a buyer
  reads lfm-built text. One entry point, `Lfm_check.Copy_engine` through `Lfm_deliver`, so a kind
  does not wire it again.
- The design rules run on printables (their pages are HTML) and on download pages.
- **`office.theme`** (warning): a deck or a document whose theme keeps a default Office theme: the
  Office palettes (2007–2013 and 2023+), their stock pairs (Calibri/Cambria, Aptos, Arial, Times New
  Roman as the only faces). One rule for both kinds, read from the theme lfm writes.

## 5. design.machine

The visual twin of copy.machine: does the page look like what generators produce by default.

- **Input**: frames lfm paints anyway, desktop (1440 × 900) and phone (390 × 844), light, scripts
  run, the first four screens and the whole page at a low scale.
- **Features** (`lib/check/design_machine.ml`, counted in OCaml from the painted pixels and the
  style model's boxes, about 30):
  - colour: hue concentration (entropy of the hue histogram over saturated pixels), share of violet
    and blue among saturated pixels, gradient area (smooth two-hue ramps over large boxes), mean and
    spread of saturation, the ground's lightness, dark-mode-by-default;
  - surface: uniformity of large surfaces, blurred orbs (soft radial blobs), glass (backdrop blur
    area), soft shadow repetition, rounded-corner radius spread;
  - composition: centred text share of the first screen, the formula (centred headline, subline,
    two buttons), repeated card geometry (rows of equal boxes), section skeleton repetition, empty
    stretches, media share of the area, full-bleed share;
  - type: display scale, the number of faces, weight contrast.
  Every feature is described in words for the finding, as copy.machine's signals are.
- **Model**: one logistic model over standardized features, fitted with every source group held out
  in turn (`train/design_train.ml`), `--write` for `lib/check/design_machine_model.ml` and
  `train/design-report.md`. Threshold: at most 1 % of unseen human pages above it.
- **Corpora** (`train/pages.llm.ml`, never shipped): human pages are 2019 Wayback snapshots
  (`id_` URLs, raw bytes) of the home pages of domains in the C4 sample, with their CSS and images,
  stored as `page.html` plus files, each domain a group; the owner's horizon pages as a check set.
  Generated pages: about 120 single-file landing pages from two OpenAI models over lfm's genres and
  languages, half asked to avoid the generated look, and the Codex trial outputs. Each source is a
  group.
- **`design.machine`** (error above threshold): the score, up to three signals in words, and the
  sections that weigh most.
- **`design.cross-page`** (warning): a perceptual hash (DCT of the 32 × 32 grey frame) per section
  per page; two sections on different pages within 6 bits of each other, outside shared
  components, are named once per pair.

## 6. Intensity

### Registers per section

Measured on the page as its scripts leave it, at desktop and phone, per section of `Sections`:

| Register | Measured as |
| --- | --- |
| media | union area of `img`, `picture`, `video`, `canvas`, `svg` and CSS `background-image` URLs whose box is at least 96 px on its short side and that show, over the section's area |
| motion | moments: each distinct CSS animation that changes `transform` or `opacity` (or a scroll-driven one), each script animation (`element.animate`, a `requestAnimationFrame` loop that moves something), each element the scroll walk moves or fades; a hover-only transition is feedback, not a moment |
| interaction | elements that respond to input beyond colour: native controls that change state (`details`, range, select), and elements with click, input, change, pointer or key listeners whose synthetic event changes the section's text, attributes or a box (colour-only style changes do not count) |
| typography | display scale (largest text over body text) of 2.5 or more, or a typographic moment (a heading over 1.5 × the page's h2) |
| composition | the skeleton: column count of the section's content boxes, full bleed, overlap; consecutive sections compared |
| colour and depth | the section's ground differs from its neighbour's, or layers overlap with shadow or translucency |
| detail | an inline drawing (an `svg` with 8 or more shapes over 96 px), a border or rule from the concept, a texture |

The script tier answers motion and interaction: the probe already scrolls the page with scripts;
it now also records which elements moved or faded and why, and dispatches one synthetic event to
each listener's element, comparing the section before and after.

### Contract

The numbers of design section 14, with these readings:

- Restrained: at most one motion moment on the page (a ceiling; none is lean too), no interaction
  required beyond forms, a first screen with an image or poster that is sized.
- Balanced: media in at least half the sections, media covering 30 % of the first screen, 2 to 4
  moments, one interactive element beyond forms, no three consecutive sections with one skeleton.
- Immersive: every content section has media covering 20 % of it, a moment and an interaction, and
  three of typography, composition, colour and detail; the first screen's media covers 50 % and
  moves or responds; no two consecutive sections share a skeleton.

Rules, all errors, each naming the section and what it lacks:
`intensity.section` (a section below its level), `intensity.page` (the page's counts: moments,
interactions, skeleton runs), `intensity.first-screen`, `intensity.ceiling` (a restrained page doing
more than lean). The concept's plan is compared too: a Spine item that names an interaction or a
moment the section does not have is part of the `intensity.section` finding.

### Budgets follow the level

`imageKiB`, `firstScreenKiB`, `videoKiB` and `jsKiB` take their default from the effective
intensity: restrained tighter than Go's defaults, balanced Go's, immersive higher. The tighten-only
merge compares budgets after these defaults.

### At every level

- `ux.reduced-motion` measures movement on the virtual clock under the preference (built).
- `ux.pause` (error): something moving longer than 5 s (an infinite or long animation, an autoplaying
  video, a carousel) has a control that pauses it (WCAG 2.2.2), or stops by itself within 5 s.
- `perf.layout-animation` (built) keeps animations to `transform` and `opacity`.
- `ux.captions` (warning): an autoplaying looping video that is not muted decoration (it has no
  `aria-hidden` and no empty `alt`-like role) carries a caption track or a text alternative next to
  it.

### Calibration

The numbers are checked on the horizon pages (immersive reference: all must pass immersive) and on
the trial pages (restrained or balanced); a contract no reference page meets is wrong, not the pages.

## 7. copy.machine

Refit once the language packs land, since habits and hedges feed its features, with the report
rewritten; the same tool and corpus.

## 8. Order of work

Four parallel streams in their own worktrees, merged into `ocaml-rewrite` in this order:
1. Language packs (section 2).
2. Images (section 3) and every surface (section 4).
3. The page corpus: fetcher and generator (section 5, corpora).
4. Intensity (section 6).
Then design.machine's features, training and rule on the corpus, design.cross-page, the copy.machine
refit, the severity sweep, Codex trials at each level, and the record below.

## 9. Built

### Images and every surface (2026-12-14)

- **Provenance**: `Lfm_native.Provenance`, OCaml over the bytes the probe's file holds, walking
  segment and chunk headers and seeking past image data (a 2 MB IDAT is never read): JPEG APP1
  (EXIF, XMP, extended XMP) and APP11 (JUMBF split over segments), PNG `tEXt`/`zTXt`/`iTXt`/`caBX`/
  `eXIf`, WebP `XMP `/`EXIF`/`C2PA`. `Lfm_native.Image.probe` answers it in `info.provenance`;
  `.lfm/index` keeps it (format 3), so a warm compile reads nothing again. A capture's digital
  source type says `Photo`; GIF, SVG and AVIF (which lfm does not read) are `Unknown`. A fuzz
  property stitches containers from real pieces, cuts and flips them (600 inputs in `dune test`).
  It is kept in OCaml, not in the Rust probe: the same walk serves compile (files), `lfm check` on a
  folder (files), fetched pages and inlined images (bytes), and the printable's files, with one
  fuzz target, and the native archive's key does not move.
- **Through compile**: encoding drops metadata, so the media stage keeps each source's provenance
  under every address its variants ship at, files and `data:` URLs alike; `Page.made` answers it
  by URL. `Lfm_check.Imagery` is the set of shown images concept.fidelity always counted, now shared.
- **The plan**: `| Image | Job | Art direction | Kind | Source |`; `Lfm_base.Image_kind`; a row
  without a kind of the five, or the old four columns, is `concept.format`. The design skill says so.
- **`images.generated`** (error, `Both`, never exempted): a generated image where the concept has no
  `generated` row, or whose matched row says `photo` (a row matches when every significant word of
  its Image cell names the image: file name, alt text, title, caption), or whose alt text or caption
  names a person, the product or a place. The words are `lib/lang/data/depicts/{people,places,
  product}.txt`, all 8 languages at once with words of one language that are ordinary in another
  left out, plus the page's offer names. On printables the plan's `Art:` line stands for the table.
- **Every surface**: `Lfm_deliver.Prose.check` is the one entry to the copy rules for deliverables:
  shop listings (every language, as before, now the book's with the project's `copyAllow` too), a
  download page's `name` and a freebie's `description` from config, and what a kind hands in
  `Goods.prose` (the workbook's guide sheet lines, which the spreadsheet no longer checks itself).
  `Product.v` runs it, so no kind wires the copy engine. Deck and document start guides hold only
  lfm's fixed wording and the decks' titles (held by their wording tests). Design rules already ran
  on printables (`Both`); the download page is lfm's own design, so a test holds it, sold and free,
  to the design rules: it set everything in one system sans, which `design.type` names, and now sets
  its headings in a system serif.
- **`office.theme`** (warning, `Lfm_office.Office_rules`): accent, ink or muted from the Office
  2007–2010, 2013–2022 or 2023+ palettes; faces only Calibri/Cambria (Light), only Aptos, or only
  Arial and Times New Roman. Read from the resolved theme both kinds write, at the Look's line.

### Language packs (2026-12-14)

- **Language packs** (2026-12-14): `lib/lang/data/pack/<lang>.txt` for en, de, fr, es, it, pt, nl
  and pl, read by `Lfm_lang.Pack`. Sections as in section 2, with five more: `[reveal-except]`
  (the "not only … but also" frames that open like a reveal; a reveal starting where one starts is
  not reported), `[subordinator]` (split from `[conjunction]`: "and" and "or" there, the clause
  openers here), `[sources]` (what names a source, read by `Lfm_lang.Tells.sources`; the tells'
  own `[sources]` lines are no longer read and go with the refit), `[badge]` (what a stock hero
  badge opens with, for `design.hero`) and `[popular]` (the "most popular" label). `[proof]` writes a count and who
  as `{who}`, a number and one of `[proof-nouns]`; `[sections/how-it-works]`, `/testimonials`,
  `/pricing` and `/faq` hold the stock headings by kind. Every section of every language has text
  it must and must not match, and one test runs all of them through the folded matcher.
- The copy engine builds each rule's pattern from the page language's pack (every pack's for a
  language without one), one automaton per language; `language : Any | En | De` is gone and
  `copy.german-dash` keeps to German copy by its kind. Each pack-reading rule has examples beyond
  English and German. `copy.tells`, `copy.filler` and `copy.vague-source` still read the tells, as
  every language's union, until the refit.
- `copy.actions`, `design.sections`, `design.proof` and `design.hero` read the pack of the page's
  language (its `lang`, else the language its copy is written in), all of a page's candidates in
  one scan.
- The leak scan's hedges (`deliver.meta`, listings, books) are the packs' `[hedges]`;
  `data/leak/hedge.txt` is gone. copy.machine's fillers are untouched.
- Measured (`bench/copy_loop`, a 700-word page, against the engine before the packs): warm
  0.22 to 0.37 ms in each language as before; an unknown language, which now reads all eight
  packs, 0.24 → 0.33 ms. The first call of a process compiles the language's automaton: 1.7 ms for
  English as before, 2.2 to 2.3 ms for German, French or Polish (1.8 to 2.0 before, with fewer
  rules), 5.2 ms for an unknown language (1.8 before). The catalogue over a page
  (`bench/engine_loop`) is unchanged within noise.
- **Tidy** (2026-12-14): `images.generated` reads `[people]`, `[product]` and `[places]` from the
  pack of the page's language (its `lang`, else the language its copy is written in; every pack's
  for an unknown one), so words ordinary in another language are back in their own ("kind" in
  German and Dutch, "via" in Italian, "para" in Polish); `data/depicts` and `Lfm_lang.Depicts` are
  gone. The tells' unread `[sources]` sections are deleted, and `Lfm_lang.Tells` refuses one.

### Intensity (2026-12-14)

- **The script tier measures two more registers** (`native/rust/src/script.rs`, `script.js`):
  - *What moves on its own*: the scroll walk records each element's opacity, transforms,
    the animations it and its `::before` and `::after` run, and its inline style (a scroll scene's
    `--progress`), at the phone and the widest screen. An element whose record differs between
    positions moved as the visitor scrolled. An entrance that a class starts ends at rest, so the
    animation name is what tells the positions apart; horizon's rules exist at 900 px and wider
    only, which is why the desktop's walk counts too. `element.animate` with motion is reported
    as a script animation.
  - *What responds*: on a document of its own, each element with a click, input, change,
    pointer or key listener (or, for listeners on the document, each control a handler could
    serve), at most 24, is given one input. What changes by itself over six seconds (a
    carousel's timer) is watched first and never counted; colours never count, so a hover
    tint is no interaction.
- **`Lfm_check.Shape`** measures each section's registers from the style model and those two
  lists: media share (union of boxes 96 px or more, at the lower of phone and desktop), moments,
  interactions, display type, a layout skeleton (columns, full bleed, overlap, content measure,
  where the largest media sits), ground, depth and detail. design.machine reads it too.
- **Rules**: `intensity.section`, `intensity.page`, `intensity.first-screen`,
  `intensity.ceiling` (errors) judge a page lfm builds, or any page given
  `lfm check --intensity <level>`; a page with neither is not judged. `ux.pause` (error) and
  `ux.captions` (warning) hold at every level. A Spine plan the page does not keep is part of the
  section's finding.
- **Budgets** follow the level (`Intensity.budget`), in `perf.budgets` and in the tighten-only
  merge.
- **Calibration, restrained**: no first-screen floor. A floor of media failed every plain page,
  and a lean page of text is restrained too; restrained keeps its ceiling (one moment at most).
- **Calibration, immersive, on horizon** (`lfm check dist/www --intensity immersive`, 22 pages,
  153 sections): interaction in 114 sections, media over a fifth of the section in 71, motion in
  24; half the pages run no moment at all; the first screen's media covers 22 to 75 % at the
  phone. By the contract as decided, horizon is rich in media and interaction and nearly still.
  The contract is kept as decided. **Owner's decision (2026-12-14)**: the finding is correct;
  horizon is balanced as built, though its brief asked for immersive, and it is redone once the
  new lfm runs in production. Judged at balanced it has 26 intensity findings: 18 pages run 0, 1
  or 5 moments (2 to 4 asked), 5 lay out three sections in a row alike, 3 show under 30 % media on
  the phone's first screen; every section's registers pass. Motion is what the redo must add.

### Exemptions and ground (2026-12-14)

- **`html.reason`** (error): a `data-reason` of fewer than three words, an ellipsis or a marker
  of unfinished work exempts nothing and is named. Reports count exemptions per page
  (`Site.page.reasons`, a `data-reason` line in `lfm compile` and `lfm check`, `reasons` in JSON).
- **The ground as painted was tried and left out**: the style call's paint holds no images (it
  loads none, by design, and design.machine leaves media out anyway), so a ground a background
  picture paints is not visible there; decoding every image in the style call would cost every
  compile for a case the texture rule (feTurbulence, file names, ruled lines) covers. The 0.25
  scale also averages a fine grain away.

### copy.machine

No refit: the packs changed no feature it reads (habits and fillers stay in the tells; the leak
scan's hedges moved, and copy.machine never read them). The tells' `[sources]` sections, which it
never read either, are gone.

### design.machine and design.cross-page (2026-12-14)

- **Features** (`Lfm_check.Design_features`, 24): from the page the style call paints at the
  desktop, a quarter of its CSS pixels, down to 12,000 px (`Style.painted`; no images are loaded
  there, and media boxes are left out of the pixels, so the design is judged and not its photos):
  saturated share, hue entropy, violet and blue share, mean saturation, ground, dark share,
  palette, flat surfaces, ramps, soft blobs, empty rows (`Lfm_check.Pixels`, every second pixel
  each way); and from the style model: centred text on the first screen, the centred hero with
  two buttons, card rows, repeated layouts (`Shape`), display scale, faces, weight contrast,
  corner radius and its share, shadows, glass, gradient text, small uppercase labels.
- **Left out, on evidence**: media share (the generated pages had none, so it would have learned
  that pictures are human), page length and section count (they tell a genre, long 2019 home
  pages against landing pages, not a generator).
- **Corpus** (`train/pages.llm.ml`, `manifest-pages.jsonl`): human pages are Design2Code's 484
  pages from C4's 2019 crawl (SALT-NLP/Design2Code-hf, ODC-By, approved by the owner when the
  Wayback Machine throttled the fetch to some twenty pages an hour), 55 Wayback snapshots of the
  same C4 domains' 2019 home pages (HTML and stylesheets only: what the style call reads), and the
  owner's production sites, horizon (22) and the shop (28), as section 13 names them. Generated
  pages: 118 single-file landing pages from gpt-6.2-sol and gpt-6.3-astra over lfm's genres and
  eight languages, half asked to avoid the generated look ($13.25 of $15), and the Codex trials'
  compiled pages.
- **Fit** (`train/design_train.ml`, `design-report.md`): one logistic model, centred on
  human pages and scaled by every page's spread, ten folds by group; the signals generators are
  known for keep weights of zero or above (a 2019 page with blue default links is no evidence
  that violet is human). Out of fold at a threshold keeping 1 % of unseen human pages above it:
  human pages 1 % (Design2Code 1 %, Wayback 0 %, horizon 0 %, the shop 4 %), generated pages 45 %
  (gpt-6.3-astra's most). The Codex trials' pages, which lfm's own rules shaped, are not flagged.
  The strongest weights: display scale, mean saturation, small uppercase labels, the ground,
  palette size.
- **`design.cross-page`** (warning, site rules): a perceptual hash of each content section, from
  the same paint; sections within 6 bits on two pages are named once per pair; shared components
  and sections under 160 px are left out.
- **Speed**: `lfm check` of horizon's 22 pages took 2.2 s before step 8 and 3.6 s after the first
  build; the input probe now watches idle change once and settles once per input (24 at most),
  runs only for pages judged at balanced or immersive (`Style.compute ?interact`), and the pixel
  features sample every second pixel and count colours in an array: the two builds now overlap
  within the machine's noise. design.machine reads about 20 ms a page under load.

### Trials (2026-12-14, Codex, unsupervised, from `lfm init`)

- **Immersive** (a printable stargazing planner, `"intensity": "immersive"`): 0 errors. It met
  every section's contract: original artwork, an interactive month selector, printable previews.
  Found and fixed: a line break was no space in text ("StargazingYear Plannerfor Britain" in
  headings and copy); the layout finding did not name its sections; the section finding did not
  say a link that only leads elsewhere is no interaction; the compile report named a download
  folder while errors kept it unwritten; the tools painted a page's template without saying so.
- **Balanced** (a sourdough schedule spreadsheet, `"intensity": "balanced"`): 0 errors, an
  interactive weekend planner and an illustration. Found and fixed: the section finding did not
  say which register a section already had.
- Both named the contract's demands as friction (media, moments, interaction), which is the
  contract working; neither was confused by a finding after the fixes above.
