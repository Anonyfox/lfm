---
name: lfm-implementation
description: Builds or improves the lfm sales page from [[.ConceptFile]] - page.html, page.css and page.js, config, imagery, motion, copy, metadata, sharing and Stripe checkout - and iterates until lfm reports 0 errors and 0 warnings and every screen of the page holds up on phone and desktop. Use when concept.md exists and the page must be built, rebuilt, extended or polished, or when asked to implement, fix or optimize an lfm page. Not for research or for design decisions; those live in their own skills and files.
license: MIT
compatibility: Needs lfm, the project's research files and [[.ConceptFile]]. Uses image generation and a browser when available, and asks the user for what it cannot produce.
---

# Implement an lfm page

[[.ConceptFile]] decided what the page is; this skill makes it real, then makes it excellent in a few
deliberate rounds. lfm checks what can be measured on every save; you look at what cannot, by viewing
the whole page as a visitor does, on a phone and on a desktop.

## Rules that always hold

1. **[[.ConceptFile]] is the brief.** Build its spine, palette, type, form, imagery, motion and copy. When a
   decision has to change, change [[.ConceptFile]] first with a changelog entry, citing research, then the
   page. lfm reports typefaces, colours, imagery and phrases that drift from it (`concept.fidelity`).
2. **Real or nothing.** Every fact, number, quote, price, person and photo is true and traceable to the
   research, the config or Stripe. No invented testimonials, ratings, customers, stock people, logos or
   statistics; no placeholders shipped. Research voices are not your customers: say what buyers commonly
   say in your own words, never quote a person as if they had bought. A missing fact is asked for or
   left out.
3. **0 errors, 0 warnings.** lfm is the floor. Fix the cause a finding names; never silence it.
   `data-reason="…"` on an element exempts it from copy and design rules only for a choice
   [[.ConceptFile]] states, and its text says that reason.
4. **Look at the whole page after every change.** A fix that looks right in the edited spot often breaks a
   neighbour, the phone layout or a state you did not open.
5. **Keep what works.** Preserve accepted copy, imagery and the `Qualities` of [[.ConceptFile]]. Fix
   locally; rewrite a whole section only when its job fails.

## Before you start

- Read [[.ConceptFile]] in full (in a site, the site's too: the page inherits the sections it omits),
  then the voices it cites, then `lfm config <page>` and `page.html`.
- lfm's next step must name implementation. If it still names research or design, finish those first
  (`lfm skills research`, `lfm skills design`). `concept.open` lists questions for the owner: get the
  answers and write them into [[.ConceptFile]] before building the part they affect.
- Choose the mode: **Build** (page.html is still lfm init's starter: build the spine first), **Rebuild**
  (a page exists and [[.ConceptFile]] has a `Diagnosis`: build the new spine beside the old markup, move
  over only what the concept keeps, delete the rest), or **Grow** ([[.ConceptFile]] gained a changelog
  entry: change only the sections it names, then review the whole page).
- Say in one line which capabilities you have: image generation, a browser for `lfm dev`, a way to view
  images, Stripe access. The rounds below name a fallback for each.
- **Done** means: every part of [[.ConceptFile]] is built except those waiting on an `Open:` line, lfm
  reports nothing apart from `concept.open`, and the review below passed. Something you cannot produce
  becomes an `Open:` in [[.ConceptFile]] where it belongs, never a stand-in.

## The page's files

- `lfm.json`: the page's config and its data; in a site, merged over `lfm-root.json`.
- `page.html`: the template, a strict Jinja subset. `page.css` and `page.js` (or `page.ts`, `page.jsx`,
  `page.tsx`) are its style and script entries; lfm init writes both with only a comment, and an entry
  with no code ships nothing. npm imports resolve through a `package.json` at the root.
- Any other file (images, fonts, video) ships only when referenced by a relative path from the file that
  names it; lfm hashes it under `/_assets/` or inlines it. `public/` ships verbatim.
- `output/` (`_output/` in a site) is what lfm writes. Never edit it.
- `lfm dev --open` serves the built page and reloads on every save, with lfm's findings over the page.

## Round 1: the working spine

Make the core loop work with real content before any polish.

1. **Facts into config.** Every product value lives in `lfm.json` (offer, inputs, delivery, FAQ answers)
   and the template renders it: any key is `page.<key>`, the root's keys reach every page. The template
   never repeats a literal. lfm's own keys are a fixed set (`title`, `description`, `language`, `url`,
   `trailingSlash`, `assets`, `deliverables`,
   `updated`, `translationKey`, `offers`, `socialImage`, `social`, `seller`, `jsonld`, `linkParams`, `mounts`, `feed`, `intensity`, `budgets`, `rules`,
   `copyBans`, `copyRequires`, `copyAllow`); every other key is yours, and a key nothing reads is
   reported with the nearest real name. Template essentials:
   - `{{ page.headline }}` prints strings and numbers only, always escaped; there is no `safe`.
   - `{% if page.note is defined %}` is the only guard for an absent key; a component's optional input
     is passed as `none` and tested with `is none`.
   - `{% for item in page.items %}…{% endfor %}` with `loop.index`, `loop.first`, `loop.last`.
   - Fifteen filters: `lower upper trim replace length first last join reverse sort selectattr
     rejectattr map items tojson`. Arithmetic is `+ - * %` on numbers; `~` joins text and numbers; there is no
     division, so store values the page shows in config.
   - `page.offers.<key>.price.decimal` gives the price as `"9.00"`.
   - A block (`if`, `for`) wraps whole elements or whole attributes; every element is closed explicitly.
   - `page.css` and `page.js` are templates too: in a script, `const plans = {{ page.plans }};` prints a
     JSON literal (never quote it); in CSS a value goes through a custom property. `{% raw %}` keeps
     literal braces; between elements it also ships its markup byte for byte, so a third-party embed
     that must stay exact (a badge, a widget) goes inside it as pasted. lfm still checks it, and
     repairs nothing in it.
2. **One section per spine item**, in order, each doing the job [[.ConceptFile]] gives it. Headings name
   what the section answers; one `h1`. Semantic landmarks, native controls, real `href`s: a page is its
   root path (`/pricing/`), a file is `./hero.jpg`, and an external URL must appear somewhere in the
   config before a link uses it.
3. **The mechanism first.** The tool, sample, configurator or game works with real data before anything
   is styled, and the initial HTML already shows a meaningful starting case (a worked example, filled
   defaults, a real excerpt), never an empty box, a zero result or a disabled button. Assumptions behind a
   result are shown next to it and editable where they matter. A value that depends on today renders a
   default that is true all year, and the script replaces it.
4. **Tokens from the concept.** Declare the palette as custom properties named by role, the typefaces of
   the Type table and the Form rules once; components use the tokens only. Body text meets 4.5:1 against
   its actual ground, including over images. Font files are WOFF2 beside the page or in a shared
   component, a small set of weights, subset to the page's language, declared with `@font-face` and a
   relative `url()`.
5. **Offer and checkout.** The Offer of [[.ConceptFile]]: price, what arrives, how and when, beside a
   native `<a href>` to the offer's `checkout` (see Commerce). The first screen links to the offer, so a
   ready buyer never scrolls the whole story. A page that sells links the owner's privacy policy, and in
   Germany the Impressum; selling digital goods in the EU also needs the withdrawal notice and consent to
   immediate delivery at checkout. Legal text comes from the owner: an `Open:` line until it does.
   A deliverable given away (`"sell": "free"`) has its own public page: link it where it earns the
   reader's trust, such as beside the evidence, as a plain `<a href="/<its path>/">`; a bundle is an
   offer like any other, its checkout's success URL at the bundle's path.

## Round 2: pixels, motion and words

**Imagery.** Produce each image of the Imagery table for its job. Brief every image in writing first:
job and placement; the one visual idea; fixed facts that must stay accurate; medium, viewpoint, framing
and focal point; light and how the materials respond; palette roles; aspect ratios with phone crop and
copy space; acceptance criteria. Take art direction from what the buyers photograph and film.
- Explore a few distinct images, choose, then refine by changing one named fault at a time, judging each
  revision against the brief.
- Inspect at full size and at the sizes it ships: anatomy, hands, contact and shadows, object counts,
  perspective, material texture, lettering, domain details. Reject waxy surfaces, global glow, repeated
  textures, generic faces and spectacle that forgets the offer.
- Exact text, numbers, logos, charts and interface stay in HTML or SVG, layered over the image.
- Evidence (what the buyer receives or encounters) must be real; generated images may illustrate, never
  stand in for the product, a place, a person or a result. lfm reads each image file's provenance (C2PA,
  the IPTC digital source type, generator metadata) and fails a generated image outside a `generated`
  Imagery row, or one whose alt text or caption names a person, the product or a place
  (`images.generated`); `data-reason` cannot excuse it.
- Write a plain `<img src="./hero.jpg" alt="…" width="…" height="…">` (or `sizes` for a fluid image);
  lfm encodes WebP with the right `srcset`. The image on the first screen is never lazy-loaded.
- Fallback ladder: an image generation tool, then photos from the user, then images drawn in code (SVG,
  canvas, CSS) when the concept allows, then an `Open:` in the image's row. Never stock or placeholder
  services.

**Motion.** Follow the page's `intensity` and the concept's Motion section: restrained has one
orchestrated moment at most, plus feedback; balanced two to four moments; immersive a moment, media and
an interaction in every section. Compile measures each section as built (`intensity.*`): media share,
what moves on load or as the visitor scrolls, what one input changes. Patterns, not section types:
- Video loop below the first screen: `muted loop playsinline preload="none"`, a sized poster, WebM plus
  MP4, played and paused by an IntersectionObserver; reduced motion shows the poster.
- Scroll scene: `animation-timeline: view()` inside `@supports` and `prefers-reduced-motion:
  no-preference`, or IntersectionObserver class toggles; transform and opacity only; the end state is the
  default.
- Content reads without animation and without JavaScript; anything moving by itself for more than five
  seconds can be paused.

**Copy.** Write from the Copy section and the voices it cites: the buyers' own words, the stated tone.
- Lead with the recognizable situation or useful outcome; name the product plainly. Every section answers
  one of: what is it, is it for me, what do I get, why believe it, what happens next.
- Proof sits beside the claim it supports; conditions stay attached to the promise they limit.
- Action labels name the actual next step; say when the next step is payment.
- Cut every sentence whose removal changes nothing. FAQs only for real open questions.
- lfm reports stock phrases, reveals, triplets, hype, vague sources and machine-like rhythm (`copy.*`);
  `lfm rules copy` lists them. Rewrite the passage it names; keep the facts. In German, choose du or Sie
  from the voices and keep it.
- Check a passage while you draft it, before it reaches a page: `lfm tools slop draft.md` (or `-` for
  piped text) scores it and names the lines that read as generated; `lfm check draft.md --lang de` runs the
  copy rules that need no `lfm.json` on it.

## Round 3: discovery, sharing and commerce

**Search and answers.** `title` names the task or product and its useful distinction; `description`
previews what the page delivers. The answer, offer, evidence and links are in the initial HTML, readable
without scripts. Each passage stays true when quoted alone. Structured data goes in `jsonld` in
`lfm.json`, whose strings are templates (`"name": "{{ page.offers.plan.name }}"`); lfm emits the block,
the sitemap and robots.txt. `updated` in a page's own `lfm.json` (`"2026-12-19"`) is the day its
content last changed for readers: the sitemap's lastmod, and `page.updated` for a visible date and
`"dateModified": "{{ page.updated }}"`. Set it to today when you change the page's text, structured
data or links in a way readers would notice, never for layout, styles or shared components;
`seo.updated` reminds you when the page's words moved and the date did not.

**Sharing.** Decide the shared object (a result, comparison, plan or challenge), who receives it and what
they do next. Put only public state in the URL and restore it on load; the canonical never changes. The
share image is `socialImage.src`, an SVG template rendered per page at 1200×630 (text on it needs a
`.ttf` or `.otf` beside it); `socialImage.alt` describes it. Set `social.x` to the page's X handle when
known.

**Commerce.** One Stripe Payment Link per fixed offer, opened by a native link; no Stripe.js, no backend:

```json
"offers": { "plan": {
  "sku": "plan", "name": "…", "checkout": "https://buy.stripe.com/…",
  "price": { "amountMinor": 900, "currency": "EUR" },
  "stripe": { "productId": "prod_…", "priceId": "price_…", "paymentLinkId": "plink_…" } } }
```

Stripe IDs are copied from Stripe, or left out when you have no access; never invented. The offer in
`jsonld` writes its price as `"{{ page.offers.plan.price.decimal }}"` with a `BuyAction` whose target is
the checkout. Inputs the delivery needs are Stripe custom fields (at most three). No secret keys in the
project. To learn which page a sale came from, tag the checkout links in config rather than in each
URL: `"linkParams": {"https://buy.stripe.com/": {"client_reference_id": "{{ page.path }}"}}` in
`lfm-root.json` adds the parameter to every link under that prefix before lfm checks the page, and
the report counts the links it tagged. A parameter a link already has stays.

## Round 4: review and fix

`lfm compile --strict-warnings` is the release gate: it fails on any warning and on any page still
short of implementation. Then review by looking, with `lfm dev` open in a
browser at phone width (390 px) and desktop width:

1. **Screens.** Scroll the whole page in steps of half a screen, phone first. Every screen shows legible
   content or an obvious continuation. Exercise the mechanism: empty, extreme and invalid input, back,
   reload, a shared URL, keyboard only, 200% zoom, reduced motion, the motion moment at normal speed.
   Without a browser, `lfm tools shot page.html --scroll --width phone,desktop -o shots/` renders every
   screen a visitor scrolls through; review those images. Only if you cannot read images, ask the user
   for screenshots and report the review as not done.
2. **Passes.** Answer each question with the screen that shows it; a "no" is a finding.
   - *Conversion*: does the first phone screen say who it is for, what they get and what to do? Are
     price, delivery and the next step in one screen? Does each objection appear where the visitor
     decides?
   - *Research fidelity*: for each row of the Axes table, name a screen where the chosen position shows.
   - *Coherence*: which screen could belong to another site?
   - *Specificity*: in which section would a competitor's product fit unchanged?
   - *Detail*: the failure modes below, in every screen and state.
3. **Findings.** At most five, ranked by buyer impact, each with screen, cause and the quality to keep.
   When a layout finding or a screen is unclear, `lfm tools inspect page.html "<selector>" --width
   phone` shows where the element is, what it computes to, and its contrast; without a selector, what
   the first screen shows. Fix causes, look again at the changed screens and their neighbours, repeat until nothing is above
   detail level. A second agent, if you have one, reviews from the research, the concept and the screens.
4. **Ceiling.** Pick the weakest screen and the signature moment; make one concrete change to each that
   adds substance, not decoration. Then a final full review.

The page is done when lfm reports 0 errors and 0 warnings, the review left nothing above detail level,
and lfm's next step says deploy. After deploying, `lfm check <url>` checks the live page; for a dev
server that serves loopback URLs, `--origin https://example.org` judges them on the intended origin. A preview
build (test checkout, `noindex`) is a profile, never an edited `lfm.json`: `lfm skills site` explains.

## Detail failure modes

| Failure | Countermeasure |
| --- | --- |
| Empty or half-faded screens in scroll scenes | Each item's legible span exceeds the distance to the next; fade whole units |
| Label above every heading | Keep one only when it adds what the heading lacks: time, step, price, status |
| Decoration cut at a section edge | Keep it inside its section or fade it before the clipping edge |
| Numbers and units split across lines | Render values as one unbreakable token; test the longest value at 320 to 390 px |
| Positioned labels clipped on phones | Place per breakpoint or let them flow |
| Empty default state dominates | Show a labelled example the visitor overwrites |
| Pinned object covers text on phones | Give phones a reading zone it never overlaps |
| Long uniform stretch | Fold secondary detail into disclosures; vary each screen's composition |
| Orphans in short text | `text-wrap: balance` for four lines or fewer; tighten the copy first |
| Result off screen after input on phones | Put the answer beside the input, or bring it into view when it changes |

## Gotchas

- Set fonts through tokens (`font-family: var(--body)`); lfm follows them to the concept's faces.
- Values that change with input use tabular numerals and units in the same element.
- Page grounds are white, cool or neutral grey, dark, or saturated subject colours; warm off-whites and
  paper, parchment or torn-edge decoration fail `design.ground`, and `data-reason` does not exempt it.
- `design.machine` estimates whether the page looks generated and names the signals that weigh most;
  change those as the concept decides them, never by adding noise. A `data-reason` gives a reason in
  words, citing research or the concept (`html.reason`).
- A warning you cannot fix without breaking the concept means the concept needs a change; edit
  [[.ConceptFile]] first, then the page.
