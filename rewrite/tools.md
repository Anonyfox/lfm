# `lfm tools`: single jobs on any page or text — Built (decided 2026-12-09)

The engines lfm built for its own checks answer questions people usually start a browser for:
Lighthouse scores, critical CSS, screenshots, whether prose reads as generated. They work on any page
or text, in milliseconds, without Chrome or a network service. This spec puts them behind **one**
top-level command, so the main flow (`init`, `compile`, `check`, `dev`) stays as small as C5 asks.
Each tool does one job end to end.

Status: built. Decided 2026-12-09 with seven tools; `read` (the reader model) joined on 2026-12-12, so
there are eight (`lib/cli/spec.ml`). design.md section 7 lists the command; this file stays its spec.

## 1. Why a battery, and why only these tools

**Demand** (npm downloads in the week before 2026-12-09, as a rough proxy for what developers reach
for):

| Job | What people use today | Weekly downloads | What that says |
| --- | --- | --- | --- |
| Lighthouse scores | `lighthouse` · `@lhci/cli` | 9.0 M · 3.1 M | The largest demand here: scores in CI, gated by thresholds, each run starting Chrome |
| Critical CSS | `beasties` · `critters` · `penthouse` · `critical` | 7.1 M · 1.5 M · 41 k · 36 k | Mostly built into frameworks (Nuxt, Angular) without layout. Browser-based extraction is the accurate kind, and it is slow and rarely run |
| Image variants | `sharp` · `sharp-cli` · `@squoosh/cli` | 181 M · 108 k · 2 k | A library everyone uses. No CLI that does it right by default has stuck since squoosh's |
| Accessibility | `axe-core` · `pa11y` · `@axe-core/cli` | 128 M · 348 k · 94 k | Mostly inside test runners; already one of `score`'s four categories |
| Screenshots | `playwright` · `puppeteer` · `capture-website` | 197 M · 17 M · 10 k | Absorbed by browser automation; a dedicated CLI only when it beats starting a browser |
| AI-text detection | GPTZero, Originality.ai, Copyleaks (cloud, paid per word) | n/a | Large consumer search demand, nothing offline. Agents writing copy have no way to check their own output |
| Favicons | RealFaviconGenerator (web), `favicons` | n/a | A chore every site has, done in a web form |

**What earns a tool:**

1. The job is wanted on its own, outside lfm's build: someone would search for it.
2. lfm does it in a way nobody else offers: no browser, milliseconds, the same result every run,
   verified, offline.
3. It produces something whole: an artifact, a number to gate on, or an answer. Not one rule's
   finding, which `lfm check` already gives.

**Left out on purpose:**

- **CSS and JS minifying or bundling.** Lightning CSS and esbuild already have their own good CLIs.
- **Running scripts, accessibility, SEO and fonts as separate tools.** They are findings, and
  `lfm check` reports every finding on any page. `score` carries accessibility as a category.
- **Anything that needs a project.** Tools never read `lfm.json`.

## 2. The name

One word, a plural noun that reads as a set of instruments, which an agent guesses without help:

| Candidate | For | Against |
| --- | --- | --- |
| **`tools`** | Obvious; `lfm tools` naturally lists them; agents guess it | Plain |
| `kit` | Short | Reads as a UI kit or starter |
| `lab` | Short, playful | Sounds experimental, which these are not |
| `web` | Names the domain | `slop` reads `.md` files, which are not the web |
| `x` | Shortest | Cryptic; costs a lookup every time |

**Decided (2026-12-09): `lfm tools`.**

## 3. The battery

Each tool has a short name, a one-line pitch that is also its help line and the search phrase it
answers, and the thing it replaces.

| Tool | Pitch | Instead of |
| --- | --- | --- |
| `lfm tools score` | **Lighthouse scores without Chrome**: performance, accessibility, best practices and SEO, in milliseconds, the same every run | Lighthouse CLI, Lighthouse CI, PageSpeed Insights |
| `lfm tools critical` | **Critical CSS, verified**: the rules the first screen needs at phone, tablet and desktop, proven by laying the page out again | critical, Penthouse, Beasties |
| `lfm tools shot` | **Screenshots without a browser**: the full page or every screen of a scroll, scripts run | Playwright and Puppeteer scripts, screenshot APIs |
| `lfm tools slop` | **Does this read as AI-written?** A calibrated estimate for prose in 8 languages, with the passages and stock phrases that give it away | GPTZero, Originality.ai |
| `lfm tools read` | **Does this keep the reader?** Continuity, pace, contrast, time signposts and sentence length set against human fiction or prose of the same language, with the passages to redraft | Hemingway Editor, ProWritingAid (which grade style, not continuity) |
| `lfm tools images` | **Responsive images done right**: WebP widths with orientation, colour and metadata handled, plus the `<img>` tag to paste | sharp-cli, squoosh, hand-made srcsets |
| `lfm tools icons` | **Every favicon from one logo**: ICO, SVG, Apple touch, manifest and maskable icons, plus the `<head>` tags | RealFaviconGenerator |
| `lfm tools inspect` | **DevTools for agents**: where an element is, what it computes to, and what a phone shows first, at any width | Opening DevTools by hand; Playwright evaluate scripts |

Eight tools. `score`, `slop`, `read` and `inspect` judge or answer; `critical`, `shot`, `images` and
`icons` make something. `read` was added 2026-12-12 with the reader model (storytelling.md).

**On the names:**

- `score` rather than `lighthouse`: it is Lighthouse's method, but not Google's software. The pitch
  and help say "Lighthouse", which is what people search for.
- `shot` rather than `screenshot`: shorter, and the help says "screenshot".
- `slop` is what people now call generic machine prose. It covers both halves of the tool: the
  statistical estimate and the stock phrases. Its output words claims carefully (section 5).

## 4. The contract every tool keeps

Resolve the frictions once, here, so no tool solves them differently.

**Input: one positional argument.**

- A file: `.html`, `.md`, `.txt`, or an image, depending on the tool.
- A folder: every page in it, where the tool makes sense per page.
- An `http(s)` URL: fetched with `check`'s limits (redirects, sizes, 8 concurrent, timeouts), with
  stylesheets, fonts, images and scripts resolved like a browser.
- `-`: stdin. Relative references then need `--base <url|dir>`. Without it they are reported as not
  loaded, never guessed.
- `--origin` works as in `check`: a loopback URL judged as the public origin.
- `slop`, `images` and `icons` also take several files.

**Output.**

- **A text payload** (CSS, HTML) goes to stdout by default, so pipes work:
  `lfm tools critical page.html > critical.css`.
- **A binary payload** (images) needs `-o`. Binary never goes to a terminal. `-o -` sends a single
  image to stdout explicitly.
- `-o <file|dir>` writes files atomically. A folder input needs a folder output. Writing over the input
  happens only when `-o` names the same path.
- **The summary goes to stderr when stdout carries the payload, otherwise to stdout.** It is one line
  of what was done, for example `critical 4.1 KB of 38 KB · verified at 390, 768 and 1440 px`, plus
  anything that needs attention. A pipe always receives only the payload.
- `--json` prints the report as JSON on stdout. A text payload rides along in the report; files are
  listed by path.

**Exit codes**: the CLI's own, with one meaning each:

- `0`: done.
- `1`: the job could not be done honestly (unreadable input, verification failed), or a judgment
  missed its threshold (`score --min`, `slop` flagging).
- `2`: a mistake in the command line, with the fix.
- `3`: lfm itself failed.

**Defaults are lfm's opinions.**

- The three widths everywhere: phone 390×844, tablet 768×1024, desktop 1440×900. A `--width` takes
  the names (`phone`, `tablet`, `desktop`) or pixels.
- Lighthouse's mobile settings.
- WebP at q78.
- No configuration file, and no environment variable changes behaviour.

**Determinism and privacy.** The same input gives the same bytes. The network is used only to fetch the
input. A page's scripts run without network access, so analytics never fire.

**Help.**

- `lfm tools` lists the eight tools, one line each, plus one example.
- `lfm tools <tool> --help` gives the usage, the flags and two or three real examples.
- The root guide (`lfm`) gains one line for `lfm tools` and nothing more, so the main flow's tokens do
  not grow.

## 5. Each tool

### `score`: Lighthouse scores without Chrome

```
lfm tools score https://example.com/
lfm tools score dist/ --min 90
lfm tools score https://example.com/sitemap.xml --min performance=95,seo=100 --json
lfm tools score dist/ --lhr -o .lighthouseci/ && lhci upload
```

- **Input**:
  - a page, a folder of pages, or a URL;
  - a sitemap URL or file stands for every page it lists, within `check`'s 32 MiB.
- **Output, one page**:

  ```
  performance 69 · accessibility 93 · best practices 96 · seo 100
  FCP 2.0 s · LCP 4.2 s · TBT 440 ms · CLS 0.03 · SI 5.5 s
  ```

  Then the failing audits, each with the elements it names and the fix, as `check` words them.
- **Output, several pages**: a line per page, sorted by the lowest score, then the site's lowest per
  category.
- **`--min N`** or **`--min category=N,…`** turns it into a gate: exit 1 below the threshold, naming
  what failed. This replaces Lighthouse CI's assertions. There are no repeated runs or medians, because
  every run is the same.
- **Honesty**:
  - It simulates mobile lab conditions, as Lighthouse does.
  - Calibration: Horizon within 1 point of Lighthouse 13.7. Unseen sites: Stripe 69 vs 69, Python.org
    91 vs 83.
  - The report never calls the numbers field data.
- **`--lhr`** (decided 2026-12-09) prints Lighthouse's own report JSON (the LHR), so tools that read
  Lighthouse reports take lfm's unchanged: Lighthouse CI's server and `lhci upload`, dashboards, the
  Lighthouse viewer.
  - **Fields**:
    - `lighthouseVersion` is "13.7.0", the version whose audits, weights and curves lfm follows;
    - `requestedUrl` and `finalDisplayedUrl`;
    - `fetchTime`;
    - `configSettings`, Lighthouse's mobile defaults (simulated throttling, form factor mobile,
      screen emulation);
    - `categories`, with `score` from 0 to 1 and `auditRefs` with their weights;
    - `audits`, with `id`, `title`, `score`, `scoreDisplayMode`, `numericValue` and `numericUnit`
      for metrics, and `details.items` naming the elements a failing audit found.

    An extra top-level `lfm` object names lfm's version and says the metrics are simulated.
    Readers ignore keys they do not know.
  - **Output**: one page's report goes to stdout, or into the `-o` file. Several pages need
    `-o <dir>`, one `lhr-<ms>-<n>.json` per page: the names Lighthouse CI itself saves and
    `lhci upload` reads, so `-o .lighthouseci/` then `lhci upload` works unchanged (checked with
    `@lhci/cli` 0.16.1, which also renders Lighthouse's HTML report from these files).
  - **Determinism**: `fetchTime` is the one field that differs between runs, because readers need it.
    Everything else is the same bytes every run.
  - **Not with `--json`**: the two are different reports. `--min` still sets the exit code.
- **Open**:
  - A desktop profile? It is not calibrated yet.
  - Lighthouse 13.7's new "agentic browsing" category?

### `critical`: critical CSS, verified

```
lfm tools critical page.html > critical.css
lfm tools critical https://example.com/ --inline -o index.html
lfm tools critical dist/ --inline -o dist/
cat page.html | lfm tools critical - --base https://example.com/ --css main.css
```

- **Input**: HTML. Its linked stylesheets are loaded as a browser would. `--css <file|url>` (repeatable)
  supplies or overrides stylesheets, for pipelines where HTML and CSS are built apart.
- **What it keeps**:
  - the rules that style anything visible on the first screen at any of the three widths, including
    inherited values from the elements around it;
  - font faces;
  - keyframes those rules name;
  - layer and namespace statements;
  - conditional rules with only their kept children.

  Matching is Stylo's own selector engine, so what is kept is what a browser applies.
- **What the first screen includes** (built 2026-12-09, each found on a real page):
  - everything before its last element in the flow, shown or not: a skip link moved off the screen
    takes room without its rule (Horizon);
  - what its elements hide: a `display: none` child is never visible, yet without its rule it shows
    (python.org's icons);
  - fixed and absolutely placed elements end nothing, so a cookie bar at the body's end does not pull
    in the whole page.
- **Rebased**: the rules' relative `url()`s were written for the stylesheet's address. They are
  rewritten for the page: relative to it on its own origin, absolute otherwise.
- **Verified as it ships**:
  - The page is laid out again as it would first paint: the critical rules in a `<style>` right
    before the first split stylesheet, the split stylesheets not yet arrived.
  - Every first-screen element must keep its box and its painted values. Values that paint the same
    are the same (`0px` and `0%`; `translate3d(x, 0, 0)` and `translate(x)`).
  - Otherwise exit 1, naming the first difference (which element, at which width, what moved), and no
    output is written. A partial result is never emitted.
- **Nothing to do is no error**: a page whose stylesheets load without blocking already (as lfm builds
  them), or that links none, exits 0 and says so. With `--inline` it is given as it is, so a pipeline
  writing it still gets its page. In a folder such pages are counted and left alone.
- **Default output**: the critical CSS, minified, on stdout.
- **`--inline`**: the HTML itself instead, the way `lfm compile` ships it:
  - the critical CSS in a `<style>` in the head;
  - each original stylesheet loaded without blocking (`media=print onload`, with a `<noscript>`
    fallback).

  The full stylesheet stays whole, so it is cached once for every page, rather than being split into a
  per-page remainder.
- **A folder**: each page gets its own critical CSS; `--inline -o <dir>` writes the rewritten pages.
- **Large results** are named: above 50 KB the summary says the inline CSS makes every page's HTML
  heavier and why (rules for most of the site match the first screen).
- **Open**: `--width` to restrict the widths?

### `shot`: screenshots without a browser

```
lfm tools shot page.html -o shots/
lfm tools shot https://example.com/ --width phone -o phone.png
lfm tools shot https://example.com/ --scroll -o frames/
lfm tools shot page.html --dark --width desktop -o - | imgcat
lfm tools shot plan-a4.pdf -o pages/
```

- **Default** (decided 2026-12-09): **the full page at phone, tablet and desktop**, written to the
  folder `-o` names as `phone.png`, `tablet.png` and `desktop.png`. One call is a complete visual
  review.
  - With one width, `-o` may name a file. Its extension picks the format: `.png`, `.jpg` or `.webp`.
  - `-o -` takes exactly one width.
  - A width given in pixels is named `<pixels>.png`.
- **What a full page is** (decided 2026-12-09):
  - Laid out at the real screen height (844, 1024, 900), then painted over the page's whole height.
    That is what Chrome's full-page capture does, so `100vh` sections keep their screen height and are
    not stretched to the page's.
  - Fixed elements appear once, where they sit at the top of the page; sticky elements in their normal
    place.
  - **Scroll-revealed content shows.** The page is painted as the scroll walk leaves it: the scripts
    run, then a visitor scrolls through, so every section a reveal or lazy load would show is shown.
    A full page captured at load would show those sections still hidden, the trap browser screenshots
    fall into. `--no-scripts` paints the page as served.
  - **Scale**: 2× at phone width, where people look at screenshots closely and text at 1× is hard to
    read; 1× at tablet and desktop. `--scale 1|2` sets it for every width.
  - **Tall pages**: WebP cannot hold more than 16,383 px. A taller page in `.webp` is cut there, and the
    summary says so. PNG and JPEG hold the whole page (up to 65,535 px). Pages longer than that are cut,
    and the summary says so.
- **`--width`**: one or more of `phone`, `tablet`, `desktop`, or pixels.
- **`--scroll`**: what a visitor sees while scrolling, instead of the full page.
  - One screen-sized frame every half screen, at most 40 per width.
  - The scripts respond at each position: reveals, sticky headers, lazy images.
  - Named `<width>-<offset>.jpg`, in folders per width with several widths.
- **`--dark`**, **`--reduced-motion`** and **`--no-scripts`**: the page as those visitors see it.
- **A PDF** (decided 2026-12-10, for every PDF deliverable): `lfm tools shot plan-a4.pdf -o pages/`
  writes every page as `page-01.png` on, rendered by hayro as a reader's viewer shows it (the
  renderer that proves lfm's own PDFs), at 96 dpi, 192 with `--scale 2`; one file with `-o` only for
  a one-page PDF. It is how an agent looks at what the buyer gets: 72 A4 pages in about 50 ms.
- **Honesty**: where the page uses something lfm's engine does not draw exactly yet, the summary names
  it (for example `areas lfm cannot render exactly: 3D transforms in .card`), as `check` does.
- **Fonts as browsers match them** (built 2026-12-09, found on Horizon): a face set is chosen by
  weight and style first, and `unicode-range` splits faces within it; a character no face of the
  matched weight covers goes to the next family, never to another weight of the same one. Before,
  every ranged face was tried first whatever its weight, so an ASCII-only ExtraLight face drew an
  ExtraBold heading's letters.
- **System fonts for what the page's fonts lack** (decided 2026-12-09): characters no font of the
  page covers (↗, ✓, ★, other scripts) are drawn from the machine's symbol, math and CJK faces after
  lfm's own font, as a browser on that machine draws them; emoji from its emoji face, read only for
  pages that have emoji. Text lfm's font covers lays out exactly as `check` measures it. No flag: a
  shot is for eyes, so it looks like the browser; the checks stay the same on every machine.
- **Inline boxes painted as browsers paint them** (2026-12-09): an inline element's background
  (colour, gradients, images), border, radius and shadow on each line it spans, its horizontal
  padding, border and margin laid out so the text around it moves over (`box-decoration-break:
  slice`).
- **`lfm dev` too** (decided 2026-12-09): `/_dev/frames/<page>/` shows the same full page at each width
  above its scroll frames. Both share one layout per width; the full page is one more paint. Frames
  cannot be cut from it, because fixed elements move with every screen.
  As with frames, it is painted only for pages whose output changed.

### `slop`: does this read as AI-written?

```
lfm tools slop draft.md
lfm tools slop chapter-*.md --lang de
lfm tools slop https://example.com/blog/post
pbpaste | lfm tools slop -
```

- **Input**:
  - Markdown, text or HTML (its running prose, as `check` reads it), or a URL;
  - several files;
  - stdin.

  The language is the page's `lang`, else detected among the 8 packs by their function words
  (`Lfm_lang.Detect`, which `check` now uses too, where it told only German from English), or set
  with `--lang`.
- **Output per document**:

  ```
  ai.md  machine-like 100 (flags from 50) · en · 208 words · reads as generated
    signals   habits of current models: corrective framing ("It isn't X. It's Y."), …
    passages  line 3    "In today's fast-paced digital world, effective collaborat…"
              line 11   "Ready to elevate your team's performance? Join thousands …"
    stock     "game-changer" line 7 (copy.tells) · "unparalleled" line 11 (copy.hype)
  ```

  Passages are strongest first; each stock phrase names its rule, which `lfm rules` explains. Only
  flagging decides the exit code.

  Under 150 words there is no estimate, but the stock phrases are still listed.
- **Exit**: 1 when a document flags (50 and above, or `--max N`), so writers and agents can loop on
  it.
- **Words**:
  - It says "shares the habits of generated prose" and "machine-like", never "written by AI".
  - The help states the measured rates: about 1–2 % of human texts flag, and 51–88 % of current-model
    texts are caught, by language.
- **Speed**: about 2 ms per page, offline, at no cost per word.
- **Open**: a passage-only mode (`--passages`) for editors?

### `read`: does this keep the reader?

```
lfm tools read chapters/*.md --kind fiction
lfm tools read page.html
pbpaste | lfm tools read - --kind fiction --lang de
```

The reader model of storytelling.md, as a tool. Every measure below was validated by the probe
(storytelling.md §7.1) before it was built.

- **Input:** the same as `slop`. `--kind fiction` uses the human fiction ranges; the default,
  `prose`, uses human web text and covers copy and nonfiction.
- **Measures:** each is set against the 5th to 95th percentile of human text of that kind and
  language (128 public-domain books for fiction, human web text for prose). Data comes from `Lfm_lang.Reader_bands`, generated by `rewrite/train/probe.exe --bands`.

  | Measure | What it shows | Kinds |
  | --- | --- | --- |
  | echo | Things keep their names | both |
  | pace | Semantic speed between passages of 250 words | fiction |
  | contrast | Contrast words per 1,000 words | fiction |
  | time signposts | Time words per 1,000 words | fiction |
  | sentence length | Average words per sentence | both |
  | restating | Restating phrases per 1,000 words | both |
  | intensity | Mean predicted arousal of content words | fiction |
  | mood swing | How much predicted valence moves from passage to passage (Berger et al.) | fiction |
  | mood, concreteness | Shown, never judged: they depend on genre | fiction, and concreteness for prose |

- **Warnings:** only when two judged fiction measures fall past the outer 2.5 % of human fiction.
  On 353 held-out human chapters it warns none; on generated fiction, 17–81 %
  (storytelling.md §7.2). Prose measures, and echo, are shown only until they are validated.
- **Book arc:** with eight or more fiction texts, read as chapters in order, the tool shows where the
  mood is lowest and highest and how much it moves from chapter to chapter. It is never judged:
  where the low point belongs depends on the plan and the genre. Each warning names the passage to redraft (the least echo, the
  smallest step), and its fix says what to do to the scene, never which number to reach.
- **Short texts:** under 1,000 words there is no verdict.
- **Exit:** 0, because these are warnings.
- **Speed:** about 80 ms for a 120,000-word book, the texts read in parallel.

### `images`: responsive images done right

```
lfm tools images hero.jpg -o public/img/
lfm tools images photos/ --sizes "(min-width: 768px) 50vw, 100vw" -o out/
lfm tools images avatar.png --width 96 -o out/
```

- **Output**:
  - WebP variants named `<name>-<width>.webp`;
  - EXIF orientation applied, colour converted to sRGB, all metadata stripped (GPS, camera serials);
  - Lanczos resizing, never wider than the source.
- **Widths**:
  - `--width N`: the 1× and 2× sizes of an image shown at N px;
  - `--sizes`: candidates from about 480 to 2400 px, chosen from that `sizes` value, as `compile`
    chooses them;
  - neither: the `--sizes "100vw"` set.
- **Prints** the `<img>` tag for each source, ready to paste: `src`, `srcset`, `sizes`, `width`,
  `height` and an empty `alt` to fill in.
- **Open**: social cards, a 1200×630 crop or an SVG template per page, as a `--card` mode here or a
  tool of their own?

### `icons`: every favicon from one logo

```
lfm tools icons logo.svg -o public/
lfm tools icons logo.png --name "Acme" -o public/
```

- **Input**: an SVG, or a PNG of at least 512 px. A smaller source exits 1 with the fix.
- **Output**:
  - `favicon.ico` (32 px);
  - `icon.svg` (for an SVG source);
  - `apple-touch-icon.png` (180 px, opaque on white, because iOS fills transparency with black);
  - 192 and 512 px icons, and a maskable icon padded to 70 % on white;
  - `manifest.webmanifest`, named with `--name`.
- **Prints** the `<head>` tags to paste.

### `inspect`: DevTools for agents

```
lfm tools inspect page.html h1
lfm tools inspect https://example.com/ .cta --width phone,desktop
lfm tools inspect page.html "main > p" --props margin,line-height
lfm tools inspect page.html .menu --after 1000
lfm tools inspect page.html
```

- **With a selector**, matched as browsers match it (Stylo's own matching, `:is()`, `:has()` and
  `:nth-child(… of S)` included), each of the first five matches at each width (the first fifty in
  `--json`, for a program to search):
  - its role and accessible name as a screen reader announces them (`link "Get the guide"`,
    `heading level 2`, `link without a name`);
  - its box, and where it stands against the first screen: on it, cut by its bottom edge, below it
    by so many pixels, past its right edge; or why it shows nothing: not rendered (and which
    ancestor's `display: none`, `hidden` or `<template>` hides it), faded, invisible, clipped, in a
    closed `<details>`;
  - lfm's key computed values (display, position with its offsets and z-index, opacity, colour,
    background, font family, size and weight), defaults left out; or the ones `--props` names, any
    CSS property, a shorthand expanded into its longhands;
  - its text's contrast on the ground painted under it, with the colours and the minimum it needs,
    as `layout.contrast` judges it; glyphs its font lacks, as `layout.glyphs` finds them;
  - an area lfm cannot lay out or paint exactly yet, named, so nothing there is passed off as
    verified.
- **Without a selector**: what each first screen shows (headings, ways to act and images, each with
  its box; an image inside a listed link is the link's), whether an h1 and a way to act show, and
  whether the page scrolls sideways and because of which element.
- **One page**: a folder or sitemap with several pages is an input error. Pixels for `--width` are a
  usage error that points at `shot`: inspect reads the three widths the model lays out.
- **Graceful edges**:
  - A selector that matches nothing is a `tools.inspect` warning whose fix names the page's nearest
    classes and ids, and whose next step is the command with the nearest one.
  - A selector browsers would not read is the same warning, saying so.
  - The selector before the page, `--props` without a selector, an empty `--props`, or a misspelt
    property (with "Did you mean color?") are usage errors, caught before the page is read.
  - Markup the browser repairs is a note, not a finding: `check` reports it.
  - When the page's scripts change what renders, a note says these boxes are the page as served.
- **Why**: an agent cannot open DevTools. This answers "why is the button under the fold on phones"
  in one call, from the same model `check` judges with. It stays in the battery (decided 2026-12-09):
  agents are a main audience, and this is the only way they can see a layout.
- **`--after <ms>`** (decided 2026-12-09): the page as its scripts leave it that many virtual
  milliseconds after load, at each width (scripts answer to the screen size), read by the same model
  as any page; with several widths, matches pair by their order on the page, and a width where the
  scripts left fewer says so. Without it, the page as served, and a note says when its scripts
  change what renders and that `--after 2000` shows it as they leave it.

## 6. Building it

- **Engines**: nothing new. The fetcher and served-file model of `check` (`Foreign`, `Served`),
  `Style.compute` with critical CSS and Lantern, frames, the copy engine and copy.machine, and the
  image, favicon and share pipelines of assemble.
- **New**:
  - the `tools` spec in the CLI's argument data, so help and usage errors are generated as for every
    command;
  - the payload versus report output split (section 4);
  - an input resolver shared by the tools (file, folder, URL, stdin with `--base`);
  - `--json` schemas with golden tests.
- **Order, by demand and readiness**: `score`, `critical`, `slop`, `shot`, `images`, `icons`, `inspect`;
  `read` came last, with the reader model (2026-12-12).
- **Budgets**:
  - one page: `score`, `critical` and `inspect` under 50 ms after the fetch (`inspect` takes 5 to
    15 ms), `slop` under 10 ms;
  - `shot`: about 100 ms per width for a full page, or for a scroll series (measured once the full-page
    mode exists; a 2× phone page paints four times the pixels);
  - `images`: as the build's pipeline.

## 7. Open questions

1. The umbrella name is decided (2026-12-09): `lfm tools`.
2. The battery is decided (2026-12-09): seven tools, eight since `read` (2026-12-12).
   - `inspect` stays: agents are a main audience and have no other way to see a layout, so their
     demand counts without search demand.
   - `images` and `icons` stay apart: a responsive photo set and a favicon set are different jobs, with
     different inputs (any photo, or one square logo) and outputs (widths plus an `<img>` tag, or a
     fixed icon set plus a manifest and `<head>` tags).
3. `score --lhr` is decided (2026-12-09): Lighthouse's own report JSON (section 5, `score`).
4. The skills point agents at two tools (decided 2026-12-09); section 8 has the lines.
5. lfm.cash: give each tool its own page with its pitch, written for the search phrase it answers.

## 8. Where the skills point at the tools — Decided (2026-12-09)

Each line lands in the same change that ships its tool, never before: a skill naming a command that does
not exist yet sends agents into a failing call. `TestSkillsFollowTheSpec` (and the rewrite's own skill
tests) check the wording; the root SKILL.md stays unchanged.

- **`slop`**, in `implementation/SKILL.md`, the Copy paragraph of round 2, after the line that
  `lfm rules copy` lists the copy rules:

  > Check a passage while you draft it, before it reaches a page: `lfm tools slop draft.md` (or `-` for
  > piped text) scores it and names the lines that read as generated.

  Why: `compile` judges copy only once it is on a page. Drafting in Markdown and looping on `slop`
  finds machine-like passages while they are still cheap to rewrite. The same line goes into the book
  and fiction skills when the deliverables arrive (design.md step 7), where chapters are drafted.
- **`inspect`**, in `implementation/SKILL.md`, round 4, step 3 (Findings), as its second sentence:

  > When a layout finding or a screen is unclear, `lfm tools inspect page.html "<selector>" --width
  > phone` shows where the element is, what it computes to, and its contrast; without a selector, what
  > the first screen shows.

  Why: agents cannot open DevTools, and a layout finding names an element but not why it sits where it
  does.

- **`shot`**, in `implementation/SKILL.md`, round 4, step 1 (Screens), replacing "Without a browser,
  ask the user for phone and desktop screenshots and report the review as not done." (decided
  2026-12-09):

  > Without a browser, `lfm tools shot page.html --scroll --width phone,desktop -o shots/` renders
  > every screen a visitor scrolls through; review those images. Only if you cannot read images, ask
  > the user for screenshots and report the review as not done.

  Why: the frames are the screens a visitor sees, scripts and sticky boxes included, so reviewing them
  is the review. What `shot` reports it cannot render exactly is named in the review, never passed.
  Interactions that frames cannot show (input, keyboard, zoom, back and reload) stay a manual check:
  without a browser the review says which of them were not exercised.
