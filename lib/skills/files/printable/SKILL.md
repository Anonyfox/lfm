---
name: lfm-printable
description: Plans, builds and ships a printable as the deliverable of an lfm page - planners, trackers, binders of forms and checklists, party games, bingo, puzzle packs and worksheets written as one HTML template of fixed-size pages, laid out for every paper size and variant, checked page by page, printed to tagged PDFs on every compile, sold behind a download page or packaged with listing images and guides for Etsy, Gumroad, Payhip and Ko-fi. Use when the product sold is a printable or a PDF for note apps, when asked to design, build, fix or extend one, or to list it in a shop. Not for the sales page itself, nor for ebooks, documents buyers edit, spreadsheets or decks; those have their own skills.
license: MIT
compatibility: Needs lfm, nothing else - layout, PDFs and their proof are built in. Uses web search and a browser when available, and asks the owner for what it cannot source.
---

# Build and ship a printable with lfm

Buyers of printables judge two things: does it work the moment it prints or opens, and is it more
complete and more useful than the ten listings beside it. Clipped edges, faint lines, wrong paper
sizes, dead links and missing answer keys are what one-star reviews name. lfm lays out every page of
every edition, checks each one as printed, writes the PDFs and proves them by rendering them back, on
every compile. Your work goes into the content and the design, and a printable designed from no research
is the typical printable: the plan comes from what buyers wrote, like the page's.

## Rules that always hold

1. **Plan it in the page's concept first.** concept.md's `Deliverables` section (lfm-design) holds the
   printable's Spark (the idea that organizes it, from a detail of the buyer's world), its Device (the
   mark from the Spark on every page), what it does Better than what buyers have, and the obvious
   versions struck. lfm refuses a printable the concept
   does not plan, and reads the parts and page counts from the pages themselves.
2. **Compute, never type.** Dates come from `calendar`, puzzles from the generators, page numbers from
   `page-number` and `page-ref`, counts from `page-count` and `part-count`. Answer keys render from the
   same call as their puzzle.
3. **Every top-level `<section>` is one page.** Nothing outside a section prints; lfm writes the
   document around the template.
4. **Own or licensed only.** Your own art and SVG, fonts under the OFL in the printable's folder, no
   characters, brands or franchise names (describe the game instead). Licensed art keeps its licence
   text beside it in `licenses/`.
5. **Promise only what the files hold.** Page counts, papers and parts in the listing and on the sales
   page come from the build; lfm writes them into every store guide.
6. **Ask the owner** for the price, the shop name and anything only they can decide. Never invent
   reviews, sales counts or testimonials.

## Before you start

- Read the page's research (lfm-research): what buyers complain about in the printables they bought.
  Search Etsy for the product and open the top five listings: what they include, their papers, their
  photos, what reviews praise and blame. What buyers expect comes from there, recorded in `Better:`;
  the Spark decides how yours is organized, so it is not one more of them.
- Create `deliverables/printable/[[.Printable.File]]` in the page folder. The compile picks it up; the
  config is optional until you sell:

```json
"deliverables": {"printable": {"papers": ["a4", "letter"], "variants": {"ink": ["color", "ink-saver"]}, "version": "2027.1"}}
```

```text
deliverables/printable/
  [[.Printable.File]]   every page, one template for every edition
  printable.css     the look, with @font-face for the fonts beside it
  data/*.json       word lists, items, questions: data.<name>
  images/ fonts/    anywhere inside the folder, linked relative to the file
  [[.Listing.File]]        the shop listing, when it sells in shops
```

- Papers: [[.Printable.Papers]]. Ship A4 and Letter for paper (Europe prints A4, North America
  Letter); the default is the page's region. `tablet` is the 3:4 page of e-ink tablets and iPads,
  for linked planners.
- `variants` are named axes: `{"ink": ["color", "ink-saver"]}`, `{"start": ["monday", "sunday"]}`. Each
  paper times each variant value is one edition and one PDF.
- The name is the page's `title` unless `name` is set; the language is the page's; `seller.name` in the
  page or site config is printed as the author.

## Art

The plan's `Art:` line decides the pictures; lfm holds the printable to it (`printable.art`) and a
shop listing to declaring AI-made pictures. Draw from the Spark: the objects of the buyer's world, the
ones the voices name, never generic icons. One hand throughout: one stroke weight, the Palette's ink,
the same level of detail, so the art reads as one product with the Device. Drawn as SVG, keep shapes
few and deliberate and look at them at print size on the sheets; generated or raster art needs 300
dpi as printed. The ink-saving edition keeps line art and drops large fills.

## The template

Jinja, as every lfm template. Markup repeated across pages goes in a loop over a list, or, in a
site, in a component from `_shared/`; there are no macros. A block holds whole elements or whole
attributes: inside a value, write `{{ 'a' if cond else 'b' }}`. What it sees:

- `edition`: `key` (`a4-color`), `label`, `paper` (`key`, `width` and `height` in mm, `digital`) and each
  axis by name (`edition.ink`). `<html>` carries the paper and every variant value as classes, so most
  variants are CSS: `.ink-saver { --band: transparent }`. Test an axis in the template only when the
  content differs: `{% if edition.start == "sunday" %}`.
- `printable` (`name`, `version`, `seller`), `data` (each `data/*.json` by name), `page`, `site`.
- Functions, positional arguments first, then named ones:
  - `range(stop)`, `range(start, stop, step)`, and `items | batch(3)` for rows of three.
  - `calendar("2027", months=12, start="monday")` or `calendar("2027-08", months=6)`: `weekdays`,
    `months` (`id`, `name`, `short`, `number`, `year`, `rows` of weeks, `days`), `weeks` (`id`, `number`
    as the ISO week, `days`), `days` (`id`, `date` as 2027-08-01, `day`, `month`, `year`, `weekday`
    with `name` and `short`, `week`, `in_range`). Ids to link: `m2027-08`, `w2027-31`, `d2027-08-01`.
    Names in the page's language. Write dates as buyers read them, not ISO:
    `{{ day.weekday.short }} {{ day.day }}`, and the order your buyer's country uses.
  - `bingo(items, count, size=5, free=true, seed=1)`: `cards` (`number`, `rows`, the free centre `""`),
    `calls`, `first_win` (the call a first line typically completes on: print it as the host's tip).
  - `wordsearch(words, size=15, difficulty="medium", seed=1)`: `rows` of cells (`letter`, `hit` for the
    key), `words`, `found`. Easy reads right and down, medium adds diagonals, hard every direction.
  - `sudoku(difficulty="medium", seed=1)`: `puzzle`, `solution` (rows, `0` empty), `clues`.
  - `maze(width, height, seed=1)`: `svg` and `solved`, markup to print with `safe`.
  - Same arguments, same result everywhere; change the seed for a new puzzle. Every result is proven
    (one sudoku solution, every word once, a perfect maze) or the build fails.
- Computed numbers, filled per edition: `<span class="page-number"></span>`,
  `<span class="page-count"></span>`, `<span class="part-count"></span>`, and
  `<span class="page-ref" data-ref="temps"></span>` (or `<a class="page-ref" href="#temps">`) for the page
  an id is on. Every `href="#id"` becomes a link in the PDF.
- `data-part="Temperatures"` on a section starts a part; following pages belong to it until the next
  name, and repeating the name continues it, so a loop may mark every page. Parts become the PDF's
  bookmarks, the listing images and the facts. Pages before the first part are front matter.
- `data-cut` on a page buyers cut out (cards, signs, labels): keep them few and draw dashed cut lines.
  `data-bleed` on an element whose background runs to the paper's edge.

A part of one page per month, each page numbered, linked from the contents by its id:

```html
{% for month in calendar("2027").months %}
<section data-part="Temperatures" id="{{ month.id }}">
  <h2>{{ month.name }} {{ month.year }}</h2>
  <table class="log">{% for day in month.days %}<tr><td>{{ day.day }}</td><td></td><td></td></tr>{% endfor %}</table>
  <footer>{{ printable.name }} · <span class="page-number"></span> / <span class="page-count"></span></footer>
</section>
{% endfor %}
```

## The page box

lfm makes every section exactly one page of the edition's paper, with the [[.Printable.Safe]] mm safe
margin that printers cut or skip as padding (`var(--safe)`), `overflow: hidden` and
`position: relative`; `display` is yours (grid and flex both work). Keep content in the padding; a
frame goes on an inner element. Sizes in mm: A4 210 × 297, Letter 215.9 × 279.4, A5 148 × 210,
half-letter 139.7 × 215.9, tablet 157.5 × 210. Tablet pages hold less: reduce, never shrink. Set it
in the concept's Palette and Type (greys are ink and always pass); lfm holds it to them.

What the checks hold every page to:

- Text at least [[.Printable.PaperText]] pt on paper and [[.Printable.TabletText]] pt on the tablet,
  labels, table headers and footers included. Size the type scale from that floor, not from screens.
- Lines at least [[.Printable.Line]] pt and darker than 35 % grey on what they are printed on.
  Writing lines, dot grids and checkboxes are real borders or SVG; CSS gradients print uneven.
- Contrast on the painted ground, bands and covers included. Ink-saving editions drop flood fills and
  tints and keep the structure.
- Images at 300 dpi for their printed size (150 is the floor); every glyph from a font of the
  printable; every link and `page-ref` to an id that exists, each id once.
- Words break at a hyphen or not at all. Narrow columns and long words (German) want
  `hyphens: auto`: lfm hyphenates in the page's language and prints the hyphen, as browsers do.
- Every page after the cover uses its paper: one that leaves over a third of its height empty is
  reported. Give its job the room, or join it with another thin page.
- The sales page's rules wherever they hold on paper: its copy rules on every line, and its design
  checks for generator defaults (eyebrow labels over headings, stock accents, gradient text, emoji
  as bullets, `A · B · C` strings). A deliberate choice, the Device included, carries
  `data-reason="…"` as on the page.

## The loop

1. `lfm compile` (or keep `lfm dev` running). Every compile renders every edition, lays it out,
   checks each page, writes the PDFs and proves them. A printable of 70 pages takes about a second;
   an unchanged one is answered from memory.
2. Fix every finding. Findings are grouped by the template line with the pages they are on;
   `lfm rules printable.overflow` explains a rule. Overflow means the content needs another page, a
   smaller block or fewer rows, not smaller text.
3. **Look at every page.** The compile line names the folder the PDFs are in;
   `lfm tools shot <file>.pdf -o pages/` paints every page as a viewer shows it, and contact sheets of
   twelve pages each (`--scale 2` to read small type). Read the sheets first, then single pages. Does
   each page do its job at a glance, with room to write by hand (rows of 7 mm or more)? Does every key
   match its puzzle? Solve one of each kind yourself.
4. **Judge the craft, not only the defects,** with a second agent, if you have one, that sees only
   concept.md, the research and the sheets, so it judges what is there and not what you meant.
   Without one, review it yourself in a new context that reads only those three, as if someone else
   had built it:
   - Where does the Spark show, and is the Device on every page? A page they do not shape is a page
     any seller could make.
   - Which page could sit unchanged in a competitor's product? Which would a buyer photograph for a
     review, and which skip? Rework the weakest page and the strongest each round.
   - Is it one system with the page that sold it, and with itself?
   - Does the art show the buyer's world, part by part, or one mark stamped on every page? The
     Device recurs; the pictures are what each part is about.
5. Repeat until no finding remains and the review finds nothing it would rework.

Every product has a cover first, a guide page (print at 100 %, which pages want colour or card, the
licence), contents, keys at the back, and a footer with the name and page number.

## Selling

`sell` decides how buyers get the files:

- `page` (the default): the PDFs and a download page land in the output at `path`, a folder of at
  least [[.Deliver.MinPath]] lowercase letters and digits; the compile's fix prints a new one. The
  checkout's success URL points there; no page, sitemap or link may show it.
- `shops`: the distribution folder (never deployed) gets the PDFs, the listing images, a guide per
  store in `stores/`, a README, and a ZIP per paper when Etsy's [[.Shops.EtsyFiles]] files do not hold
  them. Once a listing is live, the page's offer links to it.
- `bundle`: the files and facts go to the page's bundle.
- `offer` names the page's offer whose price the listing states.

For shops, write [[.Listing.File]] beside the template, exactly in this format:

```markdown
# Listing: <product name>
## Title
<what it is, for whom, the papers; the words buyers search first; up to [[.Listing.MaxTitle]] characters>
## Description
<the buyer's situation in their words, then the contents as a list, papers, that nothing is shipped, the licence; at least [[.Listing.MinDescription]] characters, no links or emails>
## Tags
- <up to [[.Listing.MaxTags]] phrases buyers type, each at most [[.Listing.MaxTag]] characters>
## Price
<12.00 EUR, the same as the page's offer>
## AI
- Text: <none | assisted | generated>
- Images: <none | assisted | generated>
- Tools: <the AI tools used>
```

Title, description and pages sell the product: no word about AI or how it was made, and no
disclaimers, outside the AI section; `deliver.meta` errs on either. The AI section answers the
shops' own questions, and lfm writes the one line Etsy asks in the description.

- lfm paints up to [[.Printable.MaxImages]] listing images from the printed pages: the cover alone
  first, everything included, one per part, each paper at true scale. Part names caption them, so
  name parts for buyers. Look at every image in the package's `images/`.
- Hand the owner the README: accounts, prices, tax and uploads are theirs. With a browser and their
  permission you may fill a shop's form from its guide.
- A seasonal product sells from six to eight weeks before its date; a German edition of a proven
  product is its own listing at a German price.
