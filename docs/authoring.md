# Authoring pages and sites

What a project holds and how its files fit together. The process an agent follows (research, design,
implementation, and one skill per product) is in the skills: `lfm skills` lists them, and
`lfm skills <topic>` prints one. Every key of `lfm.json` is in the [config reference](config.md);
every finding is in the [rule reference](rules.md).

## A page

`lfm init sourdough-course` writes a page that compiles cleanly:

```
sourdough-course/
  lfm.json        the page's config and its data
  page.html       the template
  page.css        the style entry (a comment until you write it; an empty entry ships nothing)
  page.js         the script entry (page.ts, page.jsx and page.tsx work too)
  share.svg       the share image, a template rendered to 1200×630
  research/       buyer voices and competitor pages, cited by ID
  AGENTS.md       how an agent works here; CLAUDE.md points at it
  .agents/skills/ the process skills, installed for the project's agent
```

`concept.md`, the design brief, joins them in the design phase. `lfm compile` writes `output/`;
`.lfm/` holds lfm's own state (caches, the agent's verdicts). Both are in `.gitignore`.

## A site

Several pages make a site. `lfm init my-site --site` writes `lfm-root.json`, `_shared/` and the home
page at `index/`; `lfm init my-site/pricing` adds a page.

```
my-site/
  lfm-root.json   the site's config, merged under every page's lfm.json
  concept.md      optional: the sections every page shares
  _research/      optional: research every page shares
  _shared/        components every template can call
  _public/        optional: files copied to the site root as they are
  index/          the page at /
  pricing/        the page at /pricing/
  blog/           a group (no lfm.json): it only adds /blog/
    first-post/   the page at /blog/first-post/
```

A folder with `lfm.json` is a page and its path is its URL; a folder without one is a group. Names are
slugs (`a-z`, `0-9`, `-`); lfm's own names start with `_`. lfm runs anywhere in the tree: in the root it
handles every page, in a group the pages under it, in a page that page with the site's config. A site
builds into `_output/`. `lfm skills site` covers links, listings, languages and shared research.

## Config

`lfm.json` holds lfm's own keys (title, description, language, offers, deliverables, budgets, rule
levels and the rest; see the [config reference](config.md)) and any key of your own, which templates
read as `page.<key>`. A key nothing reads is reported with the nearest real name, and every config
mistake names its JSON key.

In a site, a page's config is `lfm-root.json` merged with its `lfm.json`: objects merge key by key,
other values replace, `null` removes an inherited key. Limits only tighten on a page: budgets go
lower, rule levels go up. `lfm config <page> [key]` prints the effective value and the file and line it
comes from.

A **profile** is a second build of the same source, such as a preview with a test checkout and
`noindex`: `lfm.preview.json` beside `lfm.json` (and `lfm-root.preview.json` beside the root) holds
only what differs, and `lfm compile --profile preview` builds it into `output-preview/`.

## Templates

`page.html` is a template in a strict subset of Jinja:

```jinja
<h1>{{ page.headline }}</h1>
{% if page.note is defined %}<p>{{ page.note }}</p>{% endif %}
<ul>{% for item in page.items %}<li>{{ item.name }}</li>{% endfor %}</ul>
<a href="{{ page.offers.course.checkout }}">Buy for {{ page.offers.course.price.decimal }} €</a>
```

- Output is always escaped and prints strings and numbers only; there is no `safe`.
- `is defined` guards an absent key. Blocks wrap whole elements or whole attributes, and every element
  is closed explicitly.
- Fifteen filters (`lower upper trim replace length first last join reverse sort selectattr
  rejectattr map items tojson`); arithmetic is `+ - * %`, and `~` joins text.
- `page.css` and `page.js` are templates too: in a script, `{{ page.plans }}` prints a JSON literal.
  A script's `import hero from "./hero.webp"` is the shipped file's URL (images, fonts, media, PDF).
- `{% raw %}…{% endraw %}` keeps literal braces; between elements it ships its markup byte for byte,
  for a third-party embed that must stay exact. lfm still checks it and repairs nothing in it.
- `site` holds the site's config and `site.pages` every page; `page.path`, `page.parent`,
  `page.children`, `page.ancestors` and `page.translations` are set by lfm.

`lfm fmt` formats templates, components and config; compile reports a file that is not formatted.

## Components

In a site, anything reusable is a component: a folder in `_shared/` named in snake_case, with files
named after it (`_shared/price_card/price_card.html`, `.css`, `.js` and the files it references). Every
template can call it:

```jinja
{{ price_card(title=page.offers.plan.name, price=page.offers.plan.price.decimal, note=none) }}

{% call section_frame(heading="Pricing") %}<p>Everything included.</p>{% endcall %}
```

Arguments are named and every input is passed (`none` for an optional one). A component sees its
inputs and `site`, never `page`. Its CSS and JS ship only on pages where it rendered. There is no
`include`, `macro` or `extends`.

## Styles, scripts and files

- CSS is bundled and minified by Lightning CSS, scripts by esbuild; npm imports resolve through a
  `package.json` at the root. lfm inlines what the first screen needs and loads the rest.
- Images, fonts, video and other files ship when a file references them by a relative path
  (`./hero.jpg`, `url(./face.woff2)`). lfm names them by content under `/_assets/`, encodes images as
  responsive WebP with the right `srcset` and sizes, and writes favicons from one icon.
- `public/` (`_public/` in a site) ships at the root as it is, for files such as `.well-known/`.
- A link to a page is its root path (`/pricing/`); an external URL must appear in the config before a
  template links it, so links are never invented.

## Research and concept

The skills keep the page grounded in evidence, and the compiler checks each handover:

- `research/human-voices.md` and `research/competitor-analysis.md` hold verbatim, dated sources with
  IDs. `lfm skills research` describes their format.
- `concept.md` decides buyer, mechanism, direction, palette, type, form, imagery, motion and copy,
  each decision citing research IDs. `lfm skills design` describes it.
- The built page is held to the concept: typefaces, colours, imagery and phrases that drift from it are
  reported (`concept.fidelity`), and questions only the owner can answer stay listed (`concept.open`).

## Selling

`offers` names what a page sells: a SKU, a name, the checkout URL (a Stripe Payment Link or Checkout)
and the price, which templates print from config. A page that sells links the legal pages a purchase
needs. `lfm skills implementation` covers checkout and the legal notes.

## Deliverables

A page can sell products lfm builds, checks and delivers, each in its own folder under
`deliverables/<kind>/` with its own concept and skill:

| Kind | What the buyer gets | Skill |
| --- | --- | --- |
| book | an EPUB and a print PDF, paperback files and store packages, fiction or nonfiction | `lfm skills book` |
| printable | fixed-size PDF pages for every paper size and variant, from one HTML template | `lfm skills printable` |
| spreadsheet | Excel workbooks per language and currency from `workbook.json`, every formula computed | `lfm skills spreadsheet` |
| document | editable `.docx` templates from Markdown, their look in real Word styles | `lfm skills document` |
| deck | `.pptx` decks from Markdown with a master, six layouts and speaker notes | `lfm skills deck` |
| paper | a scientific paper or whitepaper whose references are verified against their registries | `lfm skills paper` |

`deliverables.<kind>.sell` says how buyers get it: `page` (an unlisted download page behind the
checkout), `shops` (a package and listing guide per store in `distribution/`) or `free` (a public
page). A `bundle` sells several products, from this page or others of the site, under one offer.
