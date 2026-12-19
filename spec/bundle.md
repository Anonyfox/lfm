# Bundles and freebies: spec

Status: designed and built 2026-12-14. The last deliverable of step 7. The owner's brief: port the
bundle end to end, leaner and harder to get wrong than Go's if a better shape exists, and add
freebies: deliverables given away on a public, indexed page, because a free paper, sample or
checklist is often what brings a buyer back for the paid product.

## 1. One idea: goods, placed by how they sell

Every kind already builds what a buyer receives (files, copy links, what they hold) and then, in
its own code, writes a download page or a shop package. Go and the rewrite until now repeated the
download page in five kinds. The spine changes so that:

- every kind hands compile its **goods**: the files a buyer gets with their labels and notes, the
  copy links, its name, version and authors, the facts that describe it, its cover and its listing
  images. Goods do not depend on how it sells;
- **where goods go** is decided once, in `Lfm_deliver`, from `sell`:

| `sell` | Goods go to | Path |
| --- | --- | --- |
| `page` (default; the book's is `shops`) | an unlisted download page behind the checkout | unguessable, 16+ characters (`deliver.path`), never named by a page (`deliver.leak`) |
| `shops` | the kind's shop or store packages in the distribution | none |
| `bundle` | only the page's bundle | none |
| `free` | a public download page: indexed, in the sitemap, linked from the site | readable (`deliver.path`), linked by some page (`links.orphan`) |

A kind keeps only its shop packaging, which genuinely differs (per-language listings, a book's
store channels). Every kind sells every way: the book gains `page`, `free` and `bundle`; the paper
gains `free` and `bundle`.

## 2. Freebies

`"sell": "free"` with a readable `path` such as `"four-day-week-paper"`:

- The page at `/<path>/` is public: `index, follow`, a canonical URL and Open Graph tags when the
  site has a `url`, a description (the goods' summary), JSON-LD for the work (`ScholarlyArticle`,
  `Book`, `CreativeWork`), and for a paper Google Scholar's `citation_*` tags. It names the product,
  its authors or seller, version, what it holds, each file with its size, and links back to the
  page that sells: the hook.
- It joins the site's page graph: in the sitemap, its links checked, links to it resolve, and it is
  an orphan (`links.orphan`) while no page links to it. No checkout, no email gate, no `offer`
  (`<kind>.config` errs on an offer for a free product).
- A free product may also sit in a paid bundle.
- A page may hold several products of one kind: `deliverables/<kind>-<name>/` beside
  `deliverables/<kind>/`, set under that key (`"printable-sample": {"sell": "free", …}`), so the
  free sample sits on the page of the paid product. Bundles too: `bundle`, `bundle-<name>`.

## 3. The bundle

`deliverables.bundle` in a page's lfm.json, one per page:

```json
"bundle": { "name": "Starter Kit: deck and handouts", "sell": "page", "path": "…", "offer": "kit",
            "units": ["deck", "document"] }
```

- `units`: the deliverables it holds, in the order buyers see them; every deliverable of the page
  when left out. A unit is a kind of this page (`"deck"`) or of another page of the site
  (`"/guides/sourdough/book"`), so a site can sell a complete collection from its own page.
- `name` (required), `sell` (`page`, `shops`, `free`), `path`, `offer`, `language`: as every kind.
- `deliverables/bundle/listing.md` (and `listing.<lang>.md`) when it sells in shops.
- A unit whose own `sell` is `bundle` sells only here; one that sells on its own as well is fine.

Outputs: the download page lists every unit's files under the unit's name, copy links first. The
shop package holds every file (one ZIP per unit for Etsy once the files are more than five), the
facts of every unit, and the listing images: every unit's cover side by side first, then the
units' own images in turn, first ones first.

Rules: `bundle.config` (errors): fewer than two units, a unit the page or site does not have, no
name, a sell it does not have, an offer on a free bundle, a deliverable whose `sell` is `bundle`
with no bundle holding it. Shared: `deliver.path`, `deliver.leak`, `deliver.listing`,
`deliver.shops`, `deliver.seller`.

## 4. Order of work

1. `Lfm_deliver`: `Goods`, `sell: free`, readable free paths, placement in `Product`, the public
   download page.
2. Every kind hands goods and drops its own download page; book and paper sell every way.
3. `lib/bundle`; compile: bundles after products, free pages in the page graph and sitemap.
4. Schema, docs, skills; unsupervised Codex trials of a bundle and a freebie from `lfm init`.

## 5. Built (2026-12-14)

`Lfm_deliver.Goods` and placement in `Product` (sold, free, bundled); every kind hands goods and
keeps only its shop packaging; `lib/bundle`; free pages in the link graph and sitemap; folder
collisions between products are `deliver.path`; `lfm config` explains each selling key. A page with
a free paper and a bundle of it with a document set in shops compiles in 0.9 s.

Found on the way: every download page and printable page began `<!html>`, so browsers laid them out
in quirks mode; the spreadsheet's download title was English in every language.

## 6. The trial (2026-12-14, Codex, unsupervised, from `lfm init`)

Brief: a fire safety briefing kit for small UK offices, the deck and its forms (attendance record,
drill log, evacuation plan) bundled for £39, and a free one-page checklist linked from the sales
page. Result: 0 errors; the deck and the documents `sell: bundle`, the bundle on its page, the
printable `sell: free` at `fire-safety-checklist`, linked twice from the page; config right first
time. It read seven skills to piece the selling keys together, so `lfm config` now documents a
kind's `sell`, `path`, `offer`, `description` and the bundle's keys. Found and fixed: both units
named like the bundle gave two identical headings (a unit now goes by what it is, in the bundle's
language, when its name is taken); "1 pages per file"; a freebie's page named no seller; its link
back repeated the seller from the page title.

## 7. The second trial (2026-12-14, Codex, unsupervised, from `lfm init --site`)

Brief: a gardening shop site, a printable planner and a budget spreadsheet on their own pages, a
kit page selling both, a free cheat sheet on the planner's page. Result: 0 errors; the kit's bundle
names `/planner/printable` and `/budget/spreadsheet` from the other pages, right first time. Found:
one printable per page put the free sheet on the kit page instead of the planner's. Fixed: several
products of a kind per page (`<kind>-<name>` folders and keys; `Context.ids`; every kind's `product`
takes its id; the schema's `Products` maps), and several bundles per page.

## 8. The third trial (2026-12-14, the same site brief)

0 errors. The free cheat sheet sits beside the paid planner as `planner/deliverables/printable-frost`
(`sell: free`, a description, planned as `### Printable: frost`), linked from the planner and in
the sitemap, its page linking back to the planner; the kit's bundle names `/planner/printable` and
`/budget/spreadsheet`. The agent named no friction in selling, bundling or giving away; what stays
open is the owner's (checkouts, domain, Google Sheets masters), which lfm rightly keeps as warnings.
