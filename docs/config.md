# lfm.json reference

Written from the schema (`lib/site/schema.ml`) by `LFM_UPDATE_DOCS=1 dune test lib/cli`; edit the schema, not this file. `lfm config <page> <key>` prints one key's line with the page's value.

A page's `lfm.json` and the site's `lfm-root.json` take the same keys; a page's value wins, maps merge key by key, and `null` removes an inherited value. "Where" says which file may set a key in a site. Any other key is the page's own data, read in templates as `{{ page.<key> }}`. A profile's overlay, `lfm.<name>.json` beside a config, changes keys for `--profile <name>` builds.

| Key | Takes | Where | Default | Meaning |
| --- | --- | --- | --- | --- |
| `title` | text | either |  | The page title: browser tab, search results, share previews. |
| `description` | text | either |  | One sentence for search results and share previews. |
| `url` | the site's https base URL | lfm-root.json |  | The site's base URL (https, absolute); a page's URL is the base plus its path. |
| `language` | text | either |  | The page's language as a BCP 47 tag, such as en or de-AT. |
| `updated` | a date, YYYY-MM-DD | a page's lfm.json |  | The day the page's content last changed for its readers (YYYY-MM-DD): its sitemap lastmod and page.updated. Only a page's own lfm.json sets it. |
| `feed` | true or false | a page's lfm.json |  | true writes an Atom feed of this page's child pages, newest updated first, at feed.xml beside it, and links it from the page's head. Every child needs updated. |
| `translationKey` | text | a page's lfm.json |  | The same name on each language version of one page: lfm links them for search engines (hreflang) and lists them in page.translations. Only a page's own lfm.json sets it. |
| `trailingSlash` | true or false | lfm-root.json | `true` | The site's URL style: true for /pricing/ (default), false for /pricing. |
| `assets` | dynamic \| compact \| efficient | lfm-root.json | `"dynamic"` | Bundling: dynamic (default), compact (one file per page) or efficient (no inlining). |
| `intensity` | restrained \| balanced \| immersive | either | `"restrained"` | How rich every section of the page must be: restrained, balanced or immersive; pages only raise it. |
| `offers` | names to { sku, name, checkout, price, stripe } | either |  | Named offers: sku, name, checkout URL, price {amountMinor, currency}, Stripe snapshot. |
| `social` | { x } | either |  | Social accounts, such as the X handle. |
| `socialImage` | { src, alt } | either |  | The share image: a 1200×630 image or an SVG template, and its description. |
| `seller` | { name, imprint } | either |  | Who sells: printed in deliverables and download pages. |
| `jsonld` | any JSON | either |  | Structured data emitted into <head>; its strings are templates, so a value can read page and site. |
| `mounts` | folder paths such as /docs/ to { folder, sitemap } | lfm-root.json |  | Paths of the host lfm does not build: {"/docs/": {"folder": "../docs/dist"}} ships a folder there as it is, its pages linked and in the sitemap; {"/app/": {"sitemap": "/app/sitemap.xml"}} is a route another server answers, its sitemap in robots.txt. |
| `linkParams` | https URL prefixes to names to text | either |  | Query parameters added to every link that starts with a URL prefix, before the checks: {"https://shop.example/": {"src": "{{ page.path }}"}}; values are templates, and a parameter the link already has stays. |
| `budgets` | names to a whole number | either |  | Size limits in KiB and counts (imageKiB, cssKiB, jsKiB, …); the byte budgets' defaults follow intensity; pages only lower them. |
| `rules` | rule IDs to off, warn or error | either |  | Rule levels by ID: off, warn or error; pages only raise them. |
| `copyBans` | a list of any JSON | either |  | Banned phrases or patterns, each with a severity. |
| `copyRequires` | a list of any JSON | either |  | Required phrases or snippets with counts. |
| `copyAllow` | a list of any JSON | either |  | Justified exceptions to copy rules, each with a reason. |
| `deliverables` | { printable, book, spreadsheet, document, deck, paper, bundle } | either |  | What the page sells besides itself: book, printable, spreadsheet, document, deck, paper, bundle. |

## Nested keys

| Key | Meaning |
| --- | --- |
| `deliverables.bundle` | Two or more deliverables sold together under one name, from this page or others of the site: its name, units, sell, path and offer. |
| `deliverables.bundle.units` | The deliverables it holds, in the order buyers see them: a kind of this page ("deck") or of another page ("/guides/sourdough/book"); every deliverable of the page without it. |
| `deliverables.bundle.name` | Its name as buyers see it: what it is and what it holds. |
| `deliverables.bundle.sell` | page (an unlisted download page behind the checkout, the default), shops (one package with every unit's files, listed in deliverables/bundle/listing.md) or free (a public page). |
| `deliverables.*.sell` | How buyers get it: page (an unlisted download page behind the checkout; the default, except a book's, which is shops), shops (a package for each shop), free (a public, indexed page anyone downloads from, linked from the page) or bundle (only inside deliverables.bundle); a paper has no shops. |
| `deliverables.*.path` | Its folder in the site: at least 16 lowercase letters, digits and single hyphens, unguessable, when it sells on the page; a short readable name such as "sourdough-checklist" when it is free. |
| `deliverables.*.offer` | The offer in offers that sells it, whose price its listing states; a free product has none. |
| `deliverables.*.language` | Its language, when it is not the page's. |
| `deliverables.*.name` | Only a printable and a bundle are named here; every other product takes its name from its own source: a spreadsheet's and a document set's or deck's concept.md, a book's concept, a paper's title in paper.md. |
| `deliverables.*.description` | One or two sentences on what a free product holds and who it helps: its public page's description in search results and shares. |

## Set by lfm

No config may set these; templates read them as `page.<field>`: `path`, `parent`, `children`, `ancestors`, `translations`.
