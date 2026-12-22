# What `lfm compile` does

`lfm compile [target…]` checks and builds everything under its targets: the whole project by default,
or a site, group, page or one deliverable (`lfm compile my-site/pricing/deliverables/deck`). There is no
release mode: every compile runs every check and builds every artifact, and an ordinary compile takes
milliseconds because each stage reuses what has not changed.

## The stages

| Stage | Work |
| --- | --- |
| discover | Classify every folder: site root, group, page, component, deliverable. |
| load | Read config, templates, styles, scripts and components; every config mistake names its JSON key. |
| analyse | Static checks before anything renders: every template value exists and has the right shape, links resolve against the page graph, offers are complete, research and concept are in order. A page with errors here is not rendered. |
| render | Each page's HTML, CSS and JS once; each component once per site. |
| bundle | CSS through Lightning CSS, scripts through esbuild, so pages share chunks. |
| assemble | File references, responsive images, favicons, resource hints, critical CSS, structured data, feeds. Every automatic repair is listed in the report. |
| check | The rule catalogue on each page exactly as it will ship, then the site rules once. Each page is laid out, painted and scored at phone, tablet and desktop sizes, and its scripts run. |
| deliver | Each deliverable is built and checked: its files, its download page and its store packages. |
| publish | Only when nothing above found an error. |

Nothing is written while an error remains: the output is built aside and takes the place of the
previous one in one exchange, so a failed compile leaves the last good output live. A warning-only
compile writes its output; `--strict-warnings` then exits 1, as it does while a page is short of
built.

## The report

Each finding carries its rule ID, where it is, what is wrong and how to fix it; `lfm rules <id>`
explains a rule. The summary line counts pages, errors and warnings and what was built; Lighthouse's
four scores follow. The last line is the next step and the skill for it: research while `research/` is
empty, design while `concept.md` is missing, implementation until the page is clean, then deploy.

`--json` prints the same report as one object: `schemaVersion` (raised when a field changes its
meaning or goes), `errors`, `warnings`, `findings`, the build details
(`deliverables`, `hinted`, `sized`, `critical`, `tagged`, `feeds`, `lighthouse`, `files` with each
published file's size and sha256), `skills` and `next`. Exit codes: 0 clean, 1 errors (or warnings with
`--strict-warnings`), 2 a command-line mistake, 3 lfm itself failed.

## The output

A standalone page compiles to `output/`, a site to `_output/`. Upload that one folder.

```
_output/
  index.html            the home page
  pricing/index.html    every page at its path (pricing.html with "trailingSlash": false)
  _assets/              styles, scripts, images, fonts and icons, named by their content
  favicon.ico
  sitemap.xml           every page, dated by its own "updated"
  robots.txt
  blog/feed.xml         where a page sets "feed": true
```

- HTML is compacted without touching text; CSS and JS are minified, the first screen's CSS inlined.
- Images are encoded as responsive WebP and sized against layout shift. Encoded files are cached in
  `.lfm/`, so a compile re-encodes only what changed.
- Each page's checked result is kept in `.lfm/pages` with everything it read, so a compile checks
  again only the pages whose bytes, config or read files changed. Deleting `.lfm/` is always safe.
- `public/` (`_public/` in a site) is copied to the root as it is.
- `mounts` in `lfm-root.json` ship a folder built elsewhere at a path (`/docs/`) or declare a path
  another server answers; their pages count as link targets and join the sitemap.

## Profiles

`lfm compile --profile preview` merges each config's `preview` overlay (`lfm.preview.json`,
`lfm-root.preview.json`) over it and writes `output-preview/` (`_output-preview/` in a site), checked as
fully as the main output, which it never touches. Use it for a staging build with a test checkout and
`noindex`, never by editing `lfm.json` for a deploy. `lfm config <page> --profile preview` shows the
merged values.

## Deliverables

A page's `deliverables/<kind>/` folders build with the page. Sold through the page, each gets an
unlisted download page at its configured path behind the checkout; given away (`"sell": "free"`), a
public one. Sold in shops, `distribution/<kind>/` (`_distribution/` in a site) holds a package per
shop, its listing images and a guide with every field the shop asks for. Books, printables,
spreadsheets, documents, decks and papers are printed to PDF by lfm itself, and every print is checked
page by page. What lfm builds is what ships: never repack or edit those files by hand.

## Budgets

Budgets hold each page's CSS, JS, images, video and first screen to a size in KiB, and its markup to
a number of elements and a nesting depth (`cssKiB`, `jsKiB`, `imageKiB`, `videoKiB`, `firstScreenKiB`,
`elements`, `depth`); the size defaults follow the page's `intensity`. A page with a reason to be
larger raises its own in `budgets`; in a site, only up to what `lfm-root.json` allows.

## Live preview

`lfm dev --open` serves every page on 127.0.0.1, rebuilds and checks on every save, and reloads the
browser. Findings appear over the page; `/_dev/` lists every page with its findings and scores, and
`/_dev/frames/` shows the phone, tablet and desktop frames. `lfm dev --stop` stops it.

With a coding agent attached (`lfm agent attach`), each edit is answered with what changed, the
findings it caused or fixed, the frames to look at, and the next step.
