Notable changes per release. Older releases: https://github.com/Anonyfox/lfm/releases.

## Unreleased

- `copy.placeholder` finds pictures nobody has put in yet: a frame labelled "Photo placeholder: …", "Bildplatzhalter", "Photo à venir" or "Miejsce na zdjęcie", in 8 languages, in text or as an image's name.
- New rule `design.numbering` (error): three to nine sections, features or questions numbered 01, 02, 03 with a leading zero, in the text or through a CSS counter. Lists that reach 10, tables, dates and forms are left alone.
- New rule `copy.cadence` (warning): two or more headings of a page built only of short full-stop sentences ("Good beer. No hurry.").
- `copy.internal-leak` also reports what chat assistants leave in pasted text and links: `oaicite`, `turn0search1`, `[cite: 12]`, `sandbox:/mnt/data/…`, `utm_source=chatgpt.com`.
- Hard offset shadows and repeating stripes count towards `design.defaults`.
- Fixed: `lfm check` ran for minutes on a page whose section holds content parked far off screen (`left: -9999px` and the like, in the millions of pixels). It now takes no longer than any other page.

## 0.3.2 (2026-12-22)

- `rules` in the config now reaches what the build itself says of a page: `links.*`, `seo.updated`, `images.sizes`, feeds and language versions follow `off`, `warn` and `error`, where every link finding stayed an error before. The `links.unknown` fix also names `mounts`, which declares the paths of a host lfm does not build.
- A script may import an image, font, media file or PDF again: `import hero from './hero.webp'` is its URL, and the file ships under `_assets/` (a `data:` URL with `assets: "compact"`).
- `LFM_NO_ATTACH=1` also keeps `lfm init` and `lfm skills install` from hooking the agent they run in; only `lfm agent attach` does then.
- `lfm check`: an error page (`404.html`) may say `noindex`; one page checked alone is named from its site's root (`a/index.html`), as a check of the whole folder names it; `layout.glyphs` no longer reports the browser's own list and `<summary>` markers.
- Every `--json` report starts with `schemaVersion` (1), raised when a field changes its meaning or goes.
- `lfm migrate`: a book's `kind`, `paper`, `formats` and `isbn` go with the migration instead of stopping it, and its advice names fiction as fiction; `data-design-reason` becomes `data-reason`; `.gitignore` gets the folders lfm makes; links to files now served from `_assets/` no longer count as a different page.

## 0.3.1 (2026-12-22)

- Table columns in documents and decks are never narrower than their longest word: a column of single words, such as "gebraucht" beside a price, no longer runs into the next one. Widths now come from the letters of the Look's fonts, tabular figures included, in the PDF, the `.docx` and the `.pptx` alike; a word wider than the table can give wraps inside its cell. Tables that fitted keep their widths. Where a column grows, its neighbours wrap sooner, so a document's page count can change: check pages your sales copy or `pages:` names.

## 0.3.0 (2026-12-22)

lfm is rewritten from the ground up, in OCaml with Rust engines. Layout, painting, scripts, printing and Lighthouse's scoring now run inside one binary: no browser, no LibreOffice and no release mode, so every compile runs every check.

**Upgrading from 0.2:** projects need moving to the new format once. Update lfm, commit your project, and run `lfm migrate`: it shows the plan and proves every page against its old output, and `lfm migrate --write` applies it. `lfm skills migrate` guides an agent through the rest, and `lfm rules <old-id>` says where a rule went. To stay on 0.2 for now, install with `LFM_VERSION=0.2.12`.

- Installing: `install.sh` also hooks the coding agents on the machine (`lfm agent attach`; `LFM_NO_ATTACH=1` skips it) and accepts `LFM_VERSION=0.3.0` with or without the `v`. It no longer falls back to `go install`, since lfm is no longer a Go program. Release archives keep their names (`lfm_<os>_<arch>.tar.gz`, with `checksums.txt`), so links to `releases/latest/download/` keep working; each now holds `lfm`, `LICENSE` and `THIRD_PARTY_NOTICES.txt` and has a build attestation (`gh attestation verify lfm_linux_amd64.tar.gz -R Anonyfox/lfm`). `brew install anonyfox/tap/lfm` installs on macOS and Linux.

- Licences travel with lfm: `lfm version --licenses` prints the notices of every crate, module, library, font and data set built into the binary, and each release archive carries `LICENSE` and `THIRD_PARTY_NOTICES.txt` beside `lfm`.

- Every Lighthouse audit is judged, none assumed passed. `lfm check <url>` reads how the page and its files were served: what Chrome's Issues panel would list (mixed content, what a Content Security Policy in a meta tag or header refuses, cookies Chrome flags, files a Cross-Origin-Resource-Policy or -Embedder-Policy blocks), cookies set by other sites (decided by the Public Suffix List), the origin's robots.txt as Lighthouse validates it, the HTTP-to-HTTPS redirect and the page's status. Deprecated APIs are found in markup, stylesheets and the script run, built pages included.

- Filters paint. CSS filter functions, `filter: url(#id)` naming an SVG `<filter>` (every primitive, chained with functions), and `backdrop-filter` now show in screenshots, in the grounds text contrast is judged on and in printed PDFs, where filtered text stays selectable and figures keep their alternative text. Text under a filter is judged in the colour the filter shows it in, so an inverted or washed-out paragraph is read as it looks. Blurs paint faster to the same pixels: a large `blur()` in about half the time, a small one (under 2px, as in most glass) about ten times faster.

- 3D transforms paint as browsers paint them. A `perspective` on a parent or `perspective()` in a transform foreshortens what it turns, `transform-style: preserve-3d` keeps children in one 3D space sorted by depth, and `backface-visibility: hidden` hides a face turned away, so flip cards show the side they show. Screenshots, contrast grounds and PDFs paint them, boxes match `getBoundingClientRect`, printed text under a perspective stays selectable.

- Multi-column layout lays out as browsers lay it out. `columns`, `column-count` and `column-width` balance the content across columns as Chrome balances it, `column-fill: auto` fills to a set height, `column-span: all` spans the columns, `break-inside: avoid` and forced breaks are kept, and `column-rule` paints in every border style. A box a column cuts shows sliced in each column it reaches, with a `getBoundingClientRect` that unites its pieces. Screenshots, contrast grounds and PDFs show the columns, a printable may use them.

- Subgrid lays out as browsers lay it out. `grid-template-columns: subgrid` and `grid-template-rows: subgrid` take the parent's tracks, so the parts of cards in a row line up across cards and a form's labels share one column. Items size the shared tracks, a subgrid's own `gap` and its margin, border and padding are kept, line names pass down and its own names add to them, nested subgrids reach the outer grid, and placements past a subgrid's lines clamp into them as in Chrome. Every part of a page and a printable is now laid out and checked; nothing is left unverified.

- Text in a generic family measures as browsers draw it. `serif`, `sans-serif` and `monospace` are laid out in Liberation Serif, Sans and Mono, whose letters are as wide as Times New Roman's, Arial's and Courier New's, the fonts browsers use for them; a page naming Arial, Helvetica, Times or Courier without shipping the font gets the same. Lines wrap, columns size and boxes overflow where they do in Chrome (a column of serif text measured 112 px where Chrome lays it out 120 px wide). Screenshots, contrast grounds and printed PDFs use these faces too. A fallback face declared with `src: local(Arial)` and `size-adjust` or `ascent-override`, `descent-override` and `line-gap-override` (as Next.js writes for every web font) is drawn as browsers draw it, sized and spaced by those descriptors, so the swap to the web font is judged on the right lines. Pages that ship their own fonts and no such fallback measure as before. `layout.glyphs` judges only fonts a page ships: what a `local()` fallback covers is the visitor's machine's. List bullets are drawn in the bullet face the layout engine carries, as Firefox draws them, no longer in whichever font had a "•".

- The same findings, scores and files on every platform. A Mac and Linux, x64 or arm64, now compute floating point alike: lfm's binary carries one math library (`cbrt`, `pow`, `sin` and the rest, which macOS and glibc answer differently in the last bits, `cbrt` for most colours), and no platform fuses a multiplication into an addition where another rounds them apart. A contrast ratio at the 4.5:1 line, a design score or a chart's coordinates no longer depend on where lfm runs.

- Pages compile faster the more elements they have: the load model placed every text block's box anew from the top of the page, where it now reuses the boxes it placed. A 135-page site with long articles compiles about a fifth faster.

- copy.machine reads text about a third faster: its predictability model keeps the window's contexts as a tree and asks the reference texts once per context, not at every byte. Every estimate is unchanged.

- Spreadsheets, documents and decks compile faster. Compiling the Office schemas their files are validated against takes 44% fewer cycles: the content models' determinism check compared every pair of a state's transitions, where it now looks plain names up by value; every check answers as before. A spreadsheet's start guide prints while its files are verified, and a site bundles its scripts while its images encode.

- Linux and Intel Mac binaries write JPEG images several times faster: their JPEG encoder (mozjpeg) was built without its SIMD code, which needs the NASM assembler on x86 and was left out, silently, where it was missing. lfm's x86 builds now require NASM and install it for releases. The JPEGs are byte for byte the same.

- Books, papers and printables print faster. The proof that a written PDF shows what was laid out compares its pages about six times faster: each 8-pixel block is summed directly, and the painting is searched a pixel around a block only where the block does not match in place. A paper's first citation reads only its style and its language's locales, not all five styles and nine locales. Every PDF and finding is as before.

- Spreadsheets, documents and decks compile faster again. The Office schemas compile in less than half the time: each content model is built when a file first needs it, not every one of the thousands the schemas declare. A spreadsheet's start guide links its fonts rather than inlining them, so its stylesheet is no longer a megabyte of base64 to parse and decode, and the package check reads relationship references without copying every attribute of every cell. A 3,000-formula spreadsheet compiles with about a fifth fewer instructions, and its recalculation no longer starts a thread per core for every file it opens (40 threads on a ten-core machine, whatever `LFM_DOMAINS` said). Every file and finding is byte for byte as before.

- Books, listing images and nonfiction checks are faster, with the same output. A book's PDF lays its paragraphs out on every core, about a quarter faster for a 200-page book. Listing images with soft box shadows paint in about a quarter fewer cycles: each shadow computed its curve three times per pixel, and now reuses what the pixels beside it computed. A nonfiction book being written compiles with about a quarter fewer cycles: copy.machine reads the reference texts from a tree that grows with the window and looks each word up once, cohesion compares sentences by numbered keys, word lists load without a heap block per word, and lowercase words are no longer copied to be lowercased. Every PDF, image, estimate and finding is byte for byte as before.
- Lighthouse's metrics are computed about 30 times faster: Lantern, the load simulator Lighthouse uses, now runs ported to Rust instead of as JavaScript, to the same numbers. A 150-page site compiles cold with about an eighth less work. Scores and metrics are unchanged.

- A crash of lfm itself (exit code 3) names where to report it: https://github.com/Anonyfox/lfm/issues.

- Faster compiles. A book being written compiles about a fifth faster: copy.machine and the cohesion checks look each word up once, and the preview EPUB links chapters, picks its typefaces and renders each chapter once for EPUB and PDF in one pass. A warm site compile is faster too: renderers keep their glyph caches from page to page, scripts are bundled in one pass, and design.machine reads a painted page in about half the time. Spreadsheets compile about a fifth faster and decks a tenth: the Office schemas compile while the files are being written, and parts are validated side by side without queuing on a lock. The binary is 9 MB smaller, since embedded fonts and word vectors are stored as bytes rather than base64 and need no decoding. Output is byte for byte the same.

- Books print about a third faster: a page is written into the PDF while the next one is painted, and a page no longer paints the lines of paragraphs running over from the page before or onto the next. The PDF is byte for byte the same.

- Page scripts see UTC as their local time on every machine, as they already saw a fixed date: `getHours()`, `toString()` and dates written without a zone no longer depend on where lfm runs, so findings and output are the same on a laptop and on CI.

- An unchanged site compiles again in a fraction of the time: each page's verified result is kept in `.lfm/pages` with everything it read, and a new process reuses it only while all of that is unchanged. A 150-page site compiled again went from 0.7 to 0.3 s on a loaded Mac; its findings and output are identical. Deleting `.lfm/` is still always safe.

- Sites compile about a third faster on a busy machine: every core lfm compiles on gets as large a scratch heap as the first, so cores stop each other for memory cleanup a quarter as often. A 150-page site went from 0.93 to 0.60 s on a loaded 10-core Mac.

- Every compile starts its checks sooner: the JavaScript lfm runs pages' scripts and Lighthouse's load simulation on is compiled when lfm is built, where each process compiled it again (about 12 ms on a Mac, before the first page's checks could begin).

- Soft shadows paint about six times faster. A blurred `box-shadow` computes a power per pixel, and lfm's power function now follows musl's current one, which is also more exact (off by one unit in the last place for one result in 1 600, against one in 16), on every platform alike. Listing images, slides and screenshots with shadows build in a fraction of the time.

- Every rule ID of Go lfm is accounted for. `lfm rules <old-id>` says which rules took it over, or why it was retired, and config that names one is told the same. `lfm migrate` moves a former rule's level to each of its successors. `Open:` questions in a book's concept.md and in any listing.md are now reported as `concept.open`, as they are in the page's concept.md.

- Books: the EPUB carries the print's typeface (the faces its text uses, with their licence) or the fonts `book.css` loads from the book's folder, and an NCX table of contents for older readers. Its description, and the one the store guides give to paste, is plain text instead of raw Markdown. Text copied or searched in the PDFs no longer holds soft hyphens between syllables, and the paperback is about a third smaller.

- Agent state now lives in each project's `.lfm/agent/`. Cross-site files are temporary. `lfm agent status` reports state write failures. The old `$XDG_STATE_HOME/lfm` folder can be deleted.

- `lfm check <url>`, URL inputs of `lfm tools` and `lfm paper cite` fetch through rustls in lfm's Rust engine. Trust roots and proxies are found as before (`SSL_CERT_FILE`, the macOS keychains or the distribution's bundle; `HTTPS_PROXY`, `HTTP_PROXY`, `NO_PROXY`), and the messages for bad certificates, timeouts and limits read the same. The macOS binary links only the system again (no GMP), and every command, each agent hook included, starts about 1.5 ms sooner.

- No credit: lfm writes no "crafted with lfm" line or maker credit on any page, and `lfm migrate` drops the two Go lfm locked into its built-in footer (a footer that held only those is gone). Pages that set `"footer": false` to avoid them need nothing now.

- `lfm migrate` merges copies of a partial that differ only in which link is marked current (`aria-current` on the link, or a marked `<span>` in its place), in relative links, or in up to four values: one component in `_shared/`, called with `current=page.path` and each page's values. A site footer copied into 21 pages by a sync script becomes one component. The proof now compares a relative link by the page it reaches.

- Feeds: `"feed": true` in a page's `lfm.json` writes an Atom feed of its child pages at `feed.xml` in its folder, newest `updated` first, and links it from the page's head. Each child needs `updated`. The compile report counts the feeds.

- Mixed sites: `mounts` in `lfm-root.json` names paths of the host lfm does not build. `{"/docs/": {"folder": "../docs/dist"}}` ships a folder there as it is, its pages valid link targets and in the sitemap; `{"/app/": {"sitemap": "/app/sitemap.xml"}}` is a route another server answers, so links under it pass and robots.txt lists its sitemap. `lfm check` of the output leaves the mounted pages out and says so.

- `lfm check --rules seo,a11y` reports only those rule families (or rule IDs); `--rules -design` reports all but one. The report lists the families it left out, and findings about reading the target always report. A flag's value may now start with a dash.

- `lfm check` reads sites of any number of pages: the 512-page limit is gone, and the 32 MiB total bounds a read (600 pages check in under 2 s). A sitemap URL checks every page it lists as one site, cross-page rules included, and a listed page that does not answer is reported at its URL. `--json` adds `verdicts`, each page's errors and warnings, and the headline counts the pages with errors.

- Byte-exact embeds: markup between elements inside `{% raw %}…{% endraw %}` ships exactly as written, untouched by compaction and lfm's automatic repairs, and is still checked. A third-party badge or widget that must match its provider's snippet no longer needs swapping in after the build.

- Link tagging: `linkParams` in `lfm.json` or `lfm-root.json` maps a URL prefix to query parameters, such as `{"https://buy.example/": {"src": "{{ page.path }}"}}`. lfm adds them to every matching link before checking the page, so the tagged links are the checked ones, and the compile report counts them. A parameter a link already has stays.

- Build profiles: `lfm compile --profile preview` builds a second, fully checked artifact from the same source into `_output-preview/`, with `lfm-root.preview.json` and each page's `lfm.preview.json` merged over the config beside them (a test checkout link, `noindex`, relaxed rules). `_output/` is never touched, `lfm check _output-preview/` pairs the folder with its profile, and `lfm config --profile` shows the merged values. Editing `lfm.json` for a deploy and restoring it afterwards is no longer needed.

- Language versions link themselves: pages that share a `translationKey` in their own `lfm.json` get `<link rel="alternate" hreflang>` for every version, and `x-default` for the one in the site's language, and `page.translations` lists the versions for a language switcher. `lfm check` reports hreflang links that break search engines' rules (`seo.hreflang`): a code that is not a language, one twice, no self link, or a version that does not link back.

- A page can say when its content last changed: `"updated": "2026-12-19"` in its own `lfm.json` becomes its sitemap `lastmod` and `page.updated`, for a visible date and `"dateModified": "{{ page.updated }}"` in `jsonld`. Only pages set it, so a shared footer edit moves no date. lfm reminds with `seo.updated` when a page's own words changed and its date did not, and `seo.lastmod` now also holds a compiled page's dateModified to its `updated`.

- `lfm compile --json` lists every file of the published output again, as Go lfm did: `files` with `output`, `name`, `bytes` and `sha256`, read from the folder after it is published, so a deploy can verify exactly what was checked. The human report and the dev loop do not compute it.

- `lfm compile <page>/deliverables/<id>` now checks and publishes just that product. Cold and live reports follow the requested targets.

- Incremental builds now track CSS imports, linked SVG images, image fonts and book assets read during rendering.

- Generated image URLs now follow the encoded bytes. An upgrade keeps identical images at the same URLs after the initial rename.

- Templates now handle Unicode case, whitespace, float display, typed JSON and numeric equality consistently. Ambiguous signed remainders, case-insensitive sort orders, non-text substring tests and `\U` escapes get a positioned fix.

- Pictures print and paint at their full size. A photo in a printable was stored in its PDF at most 480 px wide, and the pages shown in listing images were enlarged from that width: the reduced copies lfm's checks read had also reached what buyers see. Compile once more to refresh PDFs and listing images.

- On Linux, a file saved in the first milliseconds of a compile always counts as changed during it. The system stamps files a few milliseconds behind the clock lfm compared them with, so such a save could go unnoticed.
- An idle `lfm dev` ends its worker threads and starts them again with the next edit. Its cleanup after a change took up to 0.3 s of CPU on a machine with many cores; it now takes about 0.01 s.
- Compiles take less work everywhere. A stylesheet many pages import is parsed once, not once per page. Spreadsheets, documents and decks are checked against the Office schemas while they are read, without building each file in memory first: a spreadsheet compiles with about a tenth less work. Fonts and pictures reach the print engine as files, not as text inside each page, and a picture several PDFs show is compressed once.

- `lfm dev` synchronises unnamed checks with the watcher and rescans when events are unreliable. Its banner and `lfm agent status` show the site's watch mode.

## 0.2.12 (2026-12-15)

- Fixed `lfm check --project` reporting `build.stale` after `lfm compile --release` while the release cache entry exists. The comparison never starts a browser.

## 0.2.11 (2026-12-05)

- `lfm check` and `lfm compile` accept `--strict-warnings` to exit 1 on warnings. Compile still writes `output/` when only warnings remain.

## 0.2.10 (2026-12-02)

- `lfm check --origin https://example.org` judges loopback preview URLs on the supplied origin while fetching from the dev server.

## 0.2.9 (2026-11-24)

- Page checks flag duplicate JSON-LD identities, copied organization descriptions, date errors and inconsistent WebPage metadata when those entities are present. Folder checks compare Organization and WebSite identities across pages.
- Folder checks warn about missing, duplicate or mismatched sitemap entries and listed noindex pages.

## 0.2.8 (2026-11-18)

- Folder checks match sitemap modification dates by canonical URL when that canonical uniquely identifies one page, so a page staged as `index.html` can use the full site sitemap. If several pages share a canonical, the entry is matched by file path.

- Compile reports outdated skills once per lfm version and shared skills folder. `lfm check --project` and `lfm skills` always report outdated copies.

- Release reports now show when the build reused its cached page optimization, including on plain `--release` runs.

## 0.2.7 (2026-11-18)

- `links.registry` names the template field to use when a named URL duplicates the page URL or social image.

- FAQ parity checks tolerate Unicode typography and short inline code or link inserts in visible answers.

- Page checks now warn when FAQ markup differs from visible content, Organization identities or references disagree, or large X cards differ from the Open Graph preview. Folder checks also compare Organization identities across pages and sitemap modification dates with page metadata.

## 0.2.6 (2026-11-17)

### Fixed

- Critical CSS verification finishes responsive image decoding after resizing, waits for visible video posters and freezes media playback, so repeated releases agree on the first screen. Previously cached verdicts are refreshed.

## 0.2.5 (2026-11-17)

- New `build.validation.copyRequires` (rule `copy.required`): require a phrase, regex or raw HTML snippet on every page with an exact, minimum or maximum count, optionally only before `</body>` or `</head>`. Example: the Cloudflare Web Analytics beacon exactly once before `</body>`. Runs in compile and `check --project`; error entries block compile.
- `--release` says on stderr when it starts Chrome for each phase (e.g. "critical CSS: starting Chrome (profile …)") and every 30 s while it waits for a browser job slot, so a stalled run shows where it stopped. A reused Chrome profile has stale `Singleton*` entries removed (under its lock) before launch, and a failed launch names the phase, the profile and the fix.
- `links.declared` errors include the offending URL, including URLs inside JSON-LD scripts.

## 0.2.4 (2026-11-13)

- Critical CSS verification is deterministic with `font-display:optional` fonts and responsive images: the preview serves assets cacheable, warms every viewport before the reference, measures each state on a fresh page with fonts selected again, and captures pixels once two frames agree. Pages such as Agentpreneur home-de no longer lose the split to a sub-pixel text difference.
- `perf.budgets` no longer charges the CSS of lfm's built-in footer to the page's `cssKiB`; the warning names those bytes separately. Only rules that style nothing outside the built-in footer are excluded, and only when the page has it.

## 0.2.3 (2026-11-13)

- Critical CSS keeps rules whose `var()` shorthand the browser serializes as empty longhands (for example `background:` with `var()` plus later `background-size`), instead of failing verification and shipping the full CSS.
- Critical CSS extraction no longer hangs on lazy images that never intersect (hidden ancestor, closed `<details>`, clipped box).
- Added X sharing defaults are placed next to the authored sharing tags, ahead of the inlined critical CSS, so they stay within the crawler prefix (`sharing.discovery`).
- The shared-tab printer test compares tagged-PDF structure IDs by order of use; Chrome numbers them from renderer-wide counters, which made macOS CI flaky.

## 0.2.2 (2026-11-13)

- Absolute metadata and third-party scripts no longer disable critical CSS; unsafe splitting reports a warning consistently on cold and cached releases.
- Make the Lighthouse CLI drain test independent of browser startup and lock delays.
- `concept.fidelity` no longer reports the built-in footer's fixed colors as off-palette.

## 0.2.1 (2026-11-12)

- `--release` builds the shippable page: critical CSS and prints, using low-priority Chrome on cache misses, never Lighthouse. CSS extraction failures stop publishing.
- `--validate` adds Lighthouse, browser audits and layout checks for opt-in proof/QA runs, including checks on reused prints.

## 0.2.0 (2026-11-12)

- Fast releases reuse browser results and stamped prints; missing prints stop publishing.
- Add opt-in validation for browser optimization and audits.
- Serialize browser work box-wide and lower Linux child priority.
- A cached optimization now yields the same bytes as the run that cached it (built links no longer change attribute order), so repeated releases reuse audits.
- Migration: deploy scripts keep `--release`; release gates that relied on browser audits add `--validate`.

## 0.1.28 (2026-11-11)

- Site copy skips header/footer/nav landmarks and `data-lfm-shared` subtrees for both duplicate and triplet checks, with a triplet budget of ten times the checked HTML page count.
- Folder checks apply project copy bans to every HTML page and remove the 512-page cap while retaining the 8 MiB/page and 32 MiB HTML limits.
- Project copy bans accept an optional CSS `selector` to scope domain policies, keeping travel-only CTA bans off calculator/product copy.

## 0.1.27 (2026-11-10)

- Built-in footer CSS uses the live mono stack for labels and the craft badge, treats matching credit URLs in `urls` as used, and keeps footer chrome out of `design.mono`.

## 0.1.26 (2026-11-10)

- Render a built-in black footer by default, with configurable branding, link groups and badges, fixed craft and credit links, and `"footer": false` to opt out.

## 0.1.25 (2026-11-10)

- Discover Chrome and Lighthouse through environment overrides, PATH, standard installs and npm global
  bin; `lfm doctor` reports resolved paths, including JSON. Child-process temporary files stay in owned
  scratch directories under TMPDIR (the system temp directory by default) and are removed on failure too.

## 0.1.24 (2026-11-10)

- Lighthouse runs serialize across processes sharing the user cache, report the lock holder PID
  and cap lock waits at ten minutes. Measurement timeouts scale with Linux host load and support
  `LFM_LIGHTHOUSE_TIMEOUT`. Chrome startup checks the browser endpoint without waiting for a tab.

## 0.1.23 (2026-11-10)

- Projects can add literal or regex copy bans with error/warning severity and fix hints
  through `build.validation.copyBans`, checked by compile and check --project as `copy.banned`.

## 0.1.22 (2026-11-10)

- `check` folder targets report site-wide triplet endings above ten and normalized
  duplicate sentence/heading groups across pages, including every source location.

## 0.1.21 (2026-11-10)

- Published images share a content-addressed cache through hardlinks (copying
  across filesystems). Linked cache entries remain available until outputs are
  removed and are excluded from the cache eviction budget.

## 0.1.20 (2026-11-10)

- X sharing metadata defaults title and description to Open Graph values and
  selects a large image card when available, preserving project-provided tags.

- Every compile expires cache artifacts unused for two days and evicts the oldest
  artifacts above a shared 300 MiB limit. Active Chrome profiles stay locked.

- Chrome reuses locked profiles per purpose and disables background model downloads;
  concurrent runs clean up their temporary fallback profiles on exit. Release
  CSS capture tolerates requests canceled by viewport reloads.

## 0.1.19 (2026-11-05)

- Shared German and English copy rules now run for page HTML/URL checks and for
  standalone `.txt` / `.md` (`lfm check --lang`). New warning rules cover contrast
  reveals, negative lists, empty superlatives, food filler, trailing clauses,
  adjective triads, chained commas, unattributed claims, emoji, German em dashes,
  duplicate sentences and uniform rhythm; leaked generation instructions and
  workspace paths are errors. `copy.tells` keeps its stock phrases; direct reveals
  use `copy.reveal`. `build.validation.copyAllow` needs a reason; HTML
  `data-slop-skip` exempts verbatim text. See the copy rules in [docs/rules.md](docs/rules.md).
- Copy sentence checks exclude unterminated source labels and data rows, and
  preserve numbers when comparing repeated sentences.
- LibreOffice conversion uses Linux’s built-in Unicode locale so sheet names
  survive on systems without generated regional locales; conversion failures
  include the application’s output.

## 0.1.18 (2026-11-04)

- `lfm compile --release` is a bit faster on a shop one-pager with a bundle, documents and a
  spreadsheet: about 23.6 s instead of 24.2 s cold and 1.1 s instead of 1.3 s on an unchanged
  project, measured side by side on the same machine. Layout checks and listing captures share one
  browser tab, and the bundle's hero reuses the printable cover the release already rendered.
  Audits, scores and outputs are unchanged.


## 0.1.17 (2026-11-04)

- A cold `lfm compile --release` is about 16% faster (23 s instead of 28 s on a shop one-pager with a
  bundle, documents and a spreadsheet). Lighthouse no longer keeps lfm waiting about 3 s after its
  report is written, and the document showcase captures share one browser tab. Audits, scores and
  outputs are unchanged.

## 0.1.16 (2026-11-04)

- `lfm compile --release` on an unchanged project is about 14x faster: 1.2 s instead of 17 s on a
  shop one-pager with a bundle, documents and a spreadsheet. Delivery reuses every listing image
  it already made and renders only the images a bundle publishes. Page audits run once, after
  delivery, and the runtime checks share delivery's browser. A layout that did not finish is
  never cached, and the report now says why an audit was not reused.
- Listing images are captured in one tab as JPEG at their shipped size, still under 1 MiB.
- A ZIP is no longer mistaken for its own start guide, so later changes to an archive are no
  longer hidden.

## 0.1.15 (2026-11-03)

- Formula highlights (`"if": "=[.check]=\"prüfen\""`) keep their formula in the .xlsx. Every one was
  written as an empty rule (`<formula>=</formula>`), so Excel opened each workbook that had one with
  "We found a problem with some content" and offered to repair it; LibreOffice and Numbers read the
  files silently. Threshold highlights (`<0`, `>=100`) were never affected.

## 0.1.14 (2026-10-27)

- `design.ground` no longer fails elements nobody sees as a surface. The warm background-colour
  check skips elements that are hidden (`display:none`, `visibility:hidden`, `opacity:0`), clipped
  away (`clip:rect(...)` with no area, `clip-path:inset(50%)`), parked entirely off-screen (a skip
  link at `left:-999px`) or smaller than 256 px², and lines with one known side of 4 px or less.
  Sizes that cannot be resolved statically are never assumed small, and the page ground, `main` and
  full-width wrappers are always checked. 0.1.13 failed 11 Dev News pages on a hidden skip link, a
  2 px list marker and a 0.9em legend swatch; they pass again, and every cream card, panel and
  ground fixture still fails.

## 0.1.13 (2026-10-25)

- `design.ground` checks the background colour of every element, not only the page ground: a warm
  off-white card, panel or section on a white page now fails `lfm compile` and `lfm check`.
- `design.ground` fails torn, zigzag and perforated edges: gradient tiles of 32 px or less repeated
  along one axis, made of diagonal hard-stop teeth or radial dots, in a background, mask or
  `-webkit-mask`. Dashed rules, broad stripes and soft diagonals stay allowed.
- `design.palette` reports gradients with a violet stop whose coloured stops are all violet, blue or
  pink as an error instead of a warning. The stock accent colour warnings are unchanged.
- One table-driven CLI test makes compile and check fail on four fixtures: `--paper:#faf7f0` on the
  body, `--sand:#f1ebdd` on a card, the old lfm.cash receipt stylesheet and a violet gradient.
- lfm.cash is a till display on white instead of a receipt, with a release notes link directly under
  the install command; the case study uses the same frame.

## 0.1.12 (2026-10-25)

- Books render front and back matter, publish complete files without a listing, and publish private previews of written chapters while the rest are planned.
- Book SVG images stay vector in print and use cached PNG renditions in EPUB with Chrome; print images fit the content height. EPUB navigation passes epubcheck, now enforced on Linux CI.
- Shop-only projects with the starter page follow the deliverable pipeline and skip page release audits; fiction reports and next steps name the fiction skill.
- `deliverables.book.kind: fiction` with its own concept (premise, cast, world, arc, POV, tense) and the `lfm-fiction` skill; research minimums, value and readability checks stay nonfiction-only.
- Chapters take an optional Status column (planned, draft, done); planned chapters skip prose checks. A Matter table plans front and back matter.
- Quoted book titles ignore trailing notes; AI statements match tool names without model suffixes.
- Open imagery rows reserve covers and wait for the owner; a missing cover gets one store warning.
- Book reports say "1 chapter" for a one-chapter book.
- Style checks match `[attr!=value]` selectors, which also select elements without the attribute, against every element instead of only those carrying it.
- Release audit browsers wait up to 45 s for Chrome to start, like other browser steps, instead of chromedp's 20 s default.
- CI on every Linux push runs the race tests in four parallel groups and every fuzz target, at full fuzz time, in eight parallel shards; a push checks in about 5 minutes instead of 10, with the same tests, race checks, coverage uploads and fuzz targets. macOS tests run on release tags and manual runs.
- Release tags skip the release workflow's own test run only after a fully green CI run on the tagged commit.

## 0.1.11 (2026-10-24)

- Concepts support restrained, balanced and immersive motion intensity; existing concepts stay restrained.
- Design and implementation skills plan media per immersive section and describe video loops, scroll scenes and image sequences with reduced-motion fallbacks.
- compile, check and release no longer leave files in the temp directory. Working folders are removed on every exit, including errors and Ctrl-C, and lfm's own leftovers older than six hours are removed at start. Release screenshots, Lighthouse reports and LibreOffice verdicts move to the user cache (`lfm/` under `~/.cache` on Linux, `~/Library/Caches` on macOS), at most 128 per kind and 30 days.
- `design.media` warns about consecutive paragraphs over 300 words without a structural or visual break, and media-less immersive sections; `perf.video` warns about eager video and incomplete autoplay attributes.
- `perf.budgets` adds configurable image (3000 KiB), video (8000 KiB) and first-screen media (400 KiB) budgets; only autoplay or preload=auto video sources count toward the first screen.
- The reference example documentation includes an immersive variant.
- Every emitted stylesheet and script is named after its content (`bundle-<hash>.css`, `app-<hash>.js`). Before, a page with more than 20 KiB of CSS got an unhashed `bundle.css`, which hosts with long-lived caching kept serving after a redeploy.
- `perf.budgets` hints explain that `check --project <dir>` applies the page's own budgets, including with `--release`.

## 0.1.10 (2026-10-24)

- Reverted automatic skill updates during compile: compile, serve and check never write skill files. After an upgrade, run the printed `lfm skills install` command; untouched older copies update without `--force`.
- `socialImage.src` accepts an HTML card. Compile renders it through Chrome at 1200×630 and reuses the render while the card and its assets stay unchanged.
- Release builds remeasure timing only for reported findings, and reuse critical CSS and artifact audits when the built bytes and tool versions stay unchanged. Reports show when an audit was reused; live URL checks always run fresh audits.

## 0.1.9 (2026-10-24)

- Security: release archives now hold root-owned (0/0) entries instead of the build machine's uid 1001, and install.sh ignores the archive's owner, so a root install (sudo with `LFM_INSTALL_DIR`) writes a root-owned binary. CI checks both.
- install.sh warns when another lfm of a different version comes first on PATH, with both paths and versions.
- `lfm compile` updates untouched lfm skills written by an older release, including shared folders above the project, and names the folder it updated.
- New projects ignore `qa/` for review state such as screenshots and logs.
- copy.machine names the passages that drive its estimate, with location, excerpt and measured signals.
- Missing template key paths report the template file and line and the closest keys that exist.
- A call to an undefined partial names the missing file, where lfm looks for partials and the closest defined names.
- Add a `dict` template helper; data passed to partials through `dict`, `$` or variables is no longer reported unused, and keys guarded by `if` or `with` are optional. `lfm help template` lists every helper.
- Research minimums apply to every project's totals, whatever its first batch is called; a shortfall note waives voice and peer minimums alike and shows in the summary.
- Imported research items keep their original fetch dates through an `Imported:` line.
- Concept facts may cite an existing project file with a relative link.
- `lfm check` on a folder without index.html, or on a bare URL path, says what to pass instead.
- `lfm check` on a localhost preview judges canonical, og:url, og:image and link findings against the page's declared canonical origin.
- `design.palette` counts only colours the page uses, so unused framework variables (e.g. Bootstrap's `--bs-*`) no longer fire.
- `copy.machine` skips tables and role=table/grid content.
- New error rule `design.ground`: warm off-white page grounds (OKLCH L ≥ 0.88, C 0.004–0.045, hue 45–115°, e.g. cream, beige, ivory) and paper, parchment or notebook ground textures (SVG noise, ruled or squared lines, paper image files) fail the build in `lfm compile` and `lfm check`. `data-design-reason` does not exempt it. `concept.ground` rejects such colours in the concept palette; the cream-and-terracotta palette warning is replaced by these rules.
- The reference example, the research skill's example palette and the design skill no longer show or suggest warm off-white or paper grounds.
- Release Lighthouse re-measures timing audits up to three times and reports per-audit medians with the run range; scores are judged against Lighthouse's own "good" thresholds, and CLS findings name the shifting elements.
- Third-party audit results (e.g. legacy JavaScript in an analytics beacon) and informational diagnostics are reported apart from the page's own findings.
- `compile --release` and `check --release` say clearly when Chrome, Lighthouse or loopback sockets are unavailable.
- `lfm check --project <folder>` pairs a built page or live URL with its project, so project-only rules run with compile's facts and validation settings; without a target it checks `output/` and warns (`build.stale`) when output no longer matches the source. Project errors stay JSON under `--json`.
- `lfm check --project` judges design rules with the concept's declared faces like compile does; without a project, `design.mono` and `design.defaults` hints say which project context compile would use.
- `lfm check --json` prints the normal report, with the HTTP status and an error finding, when the page cannot be read (e.g. 404).
- A page whose HTML is an empty client-rendered shell gets one finding listing what is missing instead of separate title, description, h1, landmark and social findings.
- concept.fidelity matches simple inflections of Use phrases; on Avoid lines only the leading quoted phrases are banned, so a preferred wording quoted after them is allowed.
- `url` keys inside `build.browserData` are no longer checked as links, and copy.placeholder ignores text in code elements and file names such as TODO.md.
- Checks stay fast on deeply nested markup: template, hidden and inert ancestry is recorded once per page.

## 0.1.8 (2026-10-24)

- Add `lfm check` for built URLs, folders and HTML files, with optional browser checks and JSON reports.
- Include X-Robots-Tag response directives in the indexing and snippet checks.
- Resolve font preloads against stylesheet URLs when checking CSS font sources.
- Match styles faster on pages with large stylesheets.
- Report an unavailable local port during release checks instead of panicking.
- Identify placeholder checkout links and point to the real Stripe Payment Link.
- Release critical-CSS analysis bounds each browser step with a precise error, without a shared deadline that rejects progressing builds on loaded machines.

## 0.1.7 (2026-10-23)

- Generate sitemap.xml and root robots.txt, respecting noindex and public/ overrides.
- Copy public/ files verbatim at fixed URLs, including .well-known/ and verification keys.
- Publish a Homebrew cask through Anonyfox/homebrew-tap.
- Optional X handle fills twitter:site and twitter:creator.
- Include sha256 in compile --json files.
- FORCE_COLOR=0/false now disables color.
