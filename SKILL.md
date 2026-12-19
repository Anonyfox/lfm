---
name: lfm
description: Makes landing pages, sales pages and small sites with lfm, a compiler that turns agent-written templates into fast, checked, static pages - from buyer research through design to pages with copy, imagery, motion and optional Stripe checkout. Use when asked to generate, create, build, design or redo a landing page, sales page, product page, launch page, waitlist page, one-pager or a small site of such pages, or when a folder holds lfm.json or lfm-root.json. Not for web apps, dashboards or documentation sites.
license: MIT
compatibility: Needs macOS or Linux, a shell and internet access to install lfm; uses web search, a browser and image generation when available.
---

# lfm: landing pages and sites

lfm turns a page's template, config and files into a static output folder, and refuses to ship pages
that are broken, slow, inaccessible, invisible to search or full of generated defaults. Its own skills
carry the process; this one gets you there.

## 1. Have the binary

Run `lfm version`. If the command is missing, install it and run `lfm version` again:

```sh
curl -fsSL https://lfm.cash/install.sh | sh
```

The installer puts the binary in `~/.local/bin`; if that folder is not on `PATH`, call it as
`~/.local/bin/lfm`. When nothing works, tell the user what failed and
stop: a page made without lfm is not this skill.

## 2. Have a project

- A folder with `lfm.json` is a page; a folder with `lfm-root.json` is a site of several pages. Work
  there.
- A folder with `lfm.json` beside `index.html.tmpl` was made with the older Go lfm: move it first by
  following `lfm skills migrate` (the `lfm-migrate` guide, printed rather than installed).
- Otherwise create one in a new folder named after the offer: `lfm init <offer-name>` for one page,
  `lfm init <name> --site` for a site, then `cd` into it. Inside an unrelated repository, ask where it
  should live; without anyone to ask, use a new subfolder. Never initialize into a folder holding other
  work.
- Set `language` and `url` in the config: `language` is the language the buyers speak.

## 3. Install the process skills

Run `lfm skills install` in the project. It installs `lfm-research`, `lfm-design`, `lfm-implementation`
and `lfm-site`, and `lfm-printable`, `lfm-book`, `lfm-spreadsheet`, `lfm-document`, `lfm-deck` and `lfm-paper` for a page that sells one, where your agent
loads skills, says where, and hooks the agent you run in. If they do not appear in this session, read each one when
its phase starts with `lfm skills research`, `lfm skills design`, `lfm skills implementation`,
`lfm skills site`, `lfm skills printable`, `lfm skills book`, `lfm skills spreadsheet`, `lfm skills document`, `lfm skills deck` and `lfm skills paper`: they match the installed
binary exactly. After upgrading
lfm, run `lfm skills install` again.

## 4. Follow lfm

With its hooks attached, every edit you make answers with what changed: the first error with its fix,
new warnings, and the next step whenever it changes. Without hooks, run `lfm compile` after each change;
its report ends with the same `next` line. Do that step, and repeat until it says deploy. When the
job is a deliverable on its own (a paper, a book for its stores, a product for the shops), create its
folder under `deliverables/` and follow its skill first: lfm then knows the page is optional, and the
page's research waits until there is a page to make. The steps, in order:

1. **research**: real buyer voices and competitor pages, verbatim, into `research/` (`lfm-research`).
2. **design**: `concept.md`, every decision cited to the research (`lfm-design`).
3. **implementation**: the page from `concept.md`, until it reports 0 errors and 0 warnings
   (`lfm-implementation`).
   A page that sells a printable builds it beside the page in `deliverables/printable/`
   (`lfm-printable`); the same compile checks and prints it. A book, fiction or nonfiction, is planned
   and written in `deliverables/book/` (`lfm-book`), one chapter at a time from `lfm book next`; the
   same compile checks it and builds the ebook and its store guides. A book sold only in stores
   needs no page. A spreadsheet template is described in `deliverables/spreadsheet/workbook.json`
   (`lfm-spreadsheet`); the same compile computes every formula and builds the Excel files, the
   start guide and the shop packages. Editable documents (letters, invoices, minutes, contracts,
   kits) are written in Markdown in `deliverables/document/` (`lfm-document`); the same compile
   writes the Word files, prints and checks them, and builds one ZIP per edition. Slide decks
   (trainings, workshops, quizzes) are written in Markdown in `deliverables/deck/` (`lfm-deck`); the
   same compile writes the PowerPoint files, fits and prints every slide and its notes, and builds one
   ZIP per language. A scientific paper or research whitepaper is written in
   `deliverables/paper/` (`lfm-paper`), every reference fetched with `lfm paper cite`; the same
   compile verifies the references, draws the charts from the data and prints the PDF and the HTML
   version. Every deliverable sells on its page, in shops, free on a public page of its own (a
   freebie that brings readers back to what is sold), or with others in a bundle: `sell` in its
   skill.
4. **deploy**: upload `output/` (a site's `_output/`) as it is. lfm does not host pages; ask the user
   where it goes.

- `lfm dev --open` serves the pages and reloads on every save, with lfm's findings over the page.
- `lfm compile --json` gives the same report as one JSON object, its `step` naming phase and skill.
- `lfm compile --strict-warnings` exits non-zero while any warning remains or a page has not been
  through research, design and implementation: the release gate.
- `lfm check <url>` checks any page, built with lfm or not, with the same rules; `--source <folder>`
  pairs a URL with its project. A sitemap URL checks every page it lists as one site, and `--json`
  gives each page's verdict. `--rules seo,a11y` reports only those families, `--rules -design` all
  but one; the report names what it left out. For a dev server that serves loopback URLs,
  `--origin https://example.org` judges them on the intended origin.

## Rules

- Do not skip research or design to save time: the page without them is the generic page lfm warns about.
  A page is done when the next step says deploy; 0 errors and 0 warnings on an earlier phase is not done.
- Research and concept rules cannot be switched off in the config; resolve what they report.
- Ask the user only what they decide: product, price, delivery, the pages' language, legal pages and the
  payment link. Start research while waiting; the design skill records what is still open.
- Edit `page.html`, `page.css`, `page.js`, the config and your own files; never edit the output folder.
- Each finding says how to fix it; `lfm rules <id>` explains one.
