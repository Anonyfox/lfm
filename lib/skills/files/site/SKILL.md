---
name: lfm-site
description: Grows an lfm page into a site of several pages - lfm-root.json, page folders and groups, config every page inherits, shared components in _shared, links checked against the page graph, listings from site.pages, and the research and concept the pages share. Use when a project needs more than one page, shared parts such as a header, footer or brand, a blog, an index or hub of pages, or when asked to add, move, link or restructure pages of an lfm site. Not for designing or building one page's content; the research, design and implementation skills do that per page.
license: MIT
compatibility: Needs lfm. Works with any toolset.
---

# Sites with lfm

A standalone page is a folder with `lfm.json` and `page.html`. Several pages make a site: page folders
under a root that `lfm-root.json` marks. Every page keeps the same shape, research and concept of its
own; the site adds what they share. Each page still goes through research, design and implementation.

## The shape

```
site/
  lfm-root.json      the site's config, merged under every page's lfm.json
  AGENTS.md          once per site
  concept.md         optional: the sections every page shares
  _research/         optional: research every page shares (SV, SP IDs)
  _shared/           components: _shared/<name>/<name>.html, .css, .js and their files
  _public/           optional: files copied verbatim to the site root
  index/             the page at /
  pricing/           the page at /pricing/
  blog/              a group: no lfm.json, it only adds /blog/
    index/           the page at /blog/
    first-post/      the page at /blog/first-post/
  _output/           the built site, the one folder to deploy
```

- A folder with `lfm.json` is a page; its path from the root is its URL. A page named `index` serves its
  parent's path. Pages never contain pages.
- A folder without `lfm.json` is a group: it adds one URL segment and holds nothing else.
- Page and group names are slugs (`a-z`, `0-9`, `-`). lfm's own names at the root start with `_`, so no
  URL is ever taken; lfm names the fix for a misspelt one.
- Make a site with `lfm init <folder> --site`, add pages with `lfm init <site>/<path>`. A standalone page
  that needs shared parts becomes a site of one: an `lfm-root.json`, `_shared/` and the page folder.
- Run lfm anywhere: in the root it handles every page, in a group the pages under it, in a page that page
  with the site's config and components. `lfm dev` serves the whole site.

## Config every page inherits

- A page's effective config is `lfm-root.json` merged with its `lfm.json`: objects merge key by key,
  every other value (arrays included) replaces, and `null` removes an inherited key.
- `url` (the base URL), `trailingSlash` and `assets` are set in the root only.
- Limits only tighten: `budgets` go lower, `rules` levels go up (`off`, `warn`, `error`), `intensity`
  goes up. Research and concept rules have no level to set anywhere. Loosening for every page happens in the root.
- An offer is replaced whole, never one field: a page that changes a price writes the whole offer.
- `lfm config <page> [key]` prints the effective config with the file and line each value comes from.
  Read it instead of guessing what a page sees.

## Components

A component is a folder in `_shared/` named in snake_case, its files named after it:
`_shared/price_card/price_card.html`, `price_card.css`, `price_card.js`, plus the images and fonts it
references. Every component is in scope in every template:

```jinja
{{ price_card(title=page.offers.plan.name, price=page.offers.plan.price.decimal, note=none) }}

{% call section_frame(heading="Pricing") %}
  <p>Everything included.</p>
{% endcall %}
```

- Arguments are named. A component's inputs are the names it reads; every call passes every input, and
  an argument it never reads is an error too. Optional means passing `none` and guarding with
  `{% if note is not none %}`.
- One slot: a component that places `{{ caller() }}` is called with `{% call %}`, and only then.
- A component sees its inputs and `site`, never `page`; pass what it needs. Its CSS and JS see `site`
  only, so per-call variation goes through the HTML, typically a custom property set in `style`.
- Selectors in a component's CSS start from the component's own class.
- A component's CSS and JS ship only on pages where it rendered. Components may call components; an
  unused one is reported. There is no `include`, `macro` or `extends`: anything reusable is a component.
- A site's header, footer, brand fonts and tokens are components too.

## Links

- A link to a page is its root path in the site's slash form: `/pricing/` with the default
  `trailingSlash: true`, `/pricing` with `false`. Fragments are checked against the target page.
- `./` and `../` reference files, never pages.
- An external URL must appear as a value in the config before a link uses it, so links are never
  invented.
- A page no other page links to is reported (the home page is exempt), as are duplicate titles,
  descriptions and canonicals across pages.
- Templates read `page.path` for links and `page.url` for canonical and sharing. Redirects belong to the
  host, not to lfm.

## Listings and hubs

`site.pages` lists every page with the same shape as `page`, in path order. Filter it, never hard-code:

```jinja
{% for post in site.pages | selectattr("category", "eq", "essays") | sort(attribute="date") | reverse %}
  <a href="{{ post.path }}">{{ post.title }}</a>
{% endfor %}
```

`page.parent`, `page.children` and `page.ancestors` give the tree for navigation and breadcrumbs. A hub
that sells nothing links its pages and carries ItemList JSON-LD in `jsonld`; offers stay on the pages
that sell.

## Languages

Each language version of a page is a page of its own, usually under a language folder (`/de/preise/`,
`/en/pricing/`), with its own `language`, copy and research. Give every version the same
`translationKey` in its own `lfm.json` (`"translationKey": "pricing"`): lfm links them for search
engines (`hreflang`, plus `x-default` for the version in the root's `language`), and
`page.translations` lists them, the page itself included, for a language switcher:

```jinja
{% for t in page.translations %}<a href="{{ t.path }}" hreflang="{{ t.language }}">{{ t.title }}</a>{% endfor %}
```

Never write `<link rel="alternate" hreflang>` yourself on such a page. A key only one page holds, or
two versions in one language, is reported. Shared structure belongs in components, so versions differ
only in what their config and copy say.

## What pages share: research and concept

- Research every page's buyers share goes once into `_research/` with `SV` and `SP` IDs; each page's
  `research/` holds only what is specific to it. A page's minimums count both layers.
- A root `concept.md` holds the sections every page shares (usually Palette, Type, Form, Imagery and
  Copy) and cites site research only. A page's concept inherits each section it omits; a section it
  writes replaces the site's whole.
- `lfm skills research` and `lfm skills design` describe both layers.

## Output and deploy

The whole site builds into `_output/`: every page at its path, shared files under `_assets/`, the
sitemap and robots.txt generated from the page graph, each page dated by its own `updated` (only a
page's `lfm.json` sets it, so a shared footer edit dates nothing). Deploy `_output/` as it is, once
lfm reports 0 errors and 0 warnings and its next step says deploy. After deploying,
`lfm check https://<site>/sitemap.xml` checks every live page it lists as one site; its `--json`
gives each page's errors and warnings under `verdicts`.

Parts of the host lfm does not build are `mounts` in `lfm-root.json`, keyed by their path:
`{"/docs/": {"folder": "../docs/dist"}}` ships that folder at `/docs/` as it is (never checked or
rewritten), its pages valid link targets and in the sitemap; `{"/app/": {"sitemap":
"/app/sitemap.xml"}}` is a route another server answers, links under it pass and its sitemap joins
robots.txt. A page lfm builds inside a mount is an error. Build the mounted folder before compiling.

A section's index page lists its pages from `page.children` (`sort(attribute="updated",
reverse=true)` for newest first). `"feed": true` in that page's `lfm.json` also writes an Atom feed of
them at `feed.xml` in its folder, from each child's title, description, URL and `updated`, and links
it from the page's head. Every child then needs `updated`.

A second build of the same source, such as a preview with a test checkout and `noindex`, is a
profile: `lfm compile --profile preview` merges `lfm-root.preview.json` and each page's
`lfm.preview.json` over the config beside them (keys replace, `null` removes) and writes
`_output-preview/`, checked as fully as `_output/`, which it never touches. Put only what differs in
the overlay, and let templates read it (`{% if site.indexing is defined %}…{% endif %}`). Never edit
`lfm.json` for a deploy and restore it afterwards. `lfm config <page> --profile preview` shows the
merged values, and `lfm check _output-preview/` pairs that folder with the profile.

## Gotchas

- Moving a page folder changes its URL; update the links lfm reports, nothing inside the page changes.
- A key set in `lfm-root.json` reaches every page; check `lfm config <page>` before adding the same key
  to a page.
- Blog posts are HTML in `page.html` like any page; there is no Markdown for pages.
