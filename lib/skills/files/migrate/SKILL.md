---
name: lfm-migrate
description: Moves a project made with Go lfm (lfm.json beside index.html.tmpl, partials, data files, output/) to this lfm in one pass - lfm migrate plans, translates and proves every page against its old output, the agent fixes the few Go spots the plan names, lfm migrate --write applies it on a committed git tree, then the agent decides what the tool cannot. Use when lfm compile says a folder is a Go lfm project, when asked to migrate, upgrade or port an old lfm page, site or shop, or when lfm migrate reports findings. Not for building new pages or redesigning migrated ones; the research, design, implementation and site skills do that afterwards.
license: MIT
compatibility: Needs lfm and git. Works with any toolset.
---

# Migrating a Go lfm project

`lfm migrate` does the mechanical part completely: where each page goes, its config in the new
format, its templates translated, partials made components, deliverables in their new formats, and
proof that every page renders what its old `output/` shows. Your part is what needs judgment: a few
Go constructs lfm's templates cannot say, and decisions about what is left once it is written. Work
in this order and do not edit the migrated files by hand before `--write`.

## 1. Start from a commit

git is the undo of a migration. Run it where the project is a git repository with nothing
uncommitted: commit or stash first. Untracked Go build output (`output/`, `distribution/`, `.lfm/`) does not
count; lfm rebuilds it. Never migrate the only copy of a project that is not in git.

## 2. Plan

```sh
lfm migrate            # in the Go project, or in the folder that holds several
```

It writes nothing. Read the whole report:

- **pages**: each page's URL path and its folder before and after. Several projects become one site,
  placed by URL; a folder that holds other things too gets the site in `web/`, `site/` or `www/`.
- **shared components**: partials that read the same on several pages, now in `_shared/`. Copies
  that differ only in which link is marked current (`aria-current` on it, or a marked `<span>` in
  its place), in relative links, or in a few values
  become one component too: it takes `current` and those values as inputs, and each page passes
  `current=page.path` and its own values.
- **kept**: files that are not lfm's (notes, QA folders, scripts). They stay where they are.
- **rule levels dropped**: levels for rules lfm no longer has.
- **findings**, and how many pages were compared with their old output.

## 3. Fix what the plan names, in the Go sources

Every `migrate.*` error stops the write. Fix it in the Go project (the old templates and
`lfm.json`), commit, and run `lfm migrate` again until none remains.

lfm migrate reads the project as it is on disk, as Go lfm last built it. Do not port the project's
own build scripts: they worked around Go lfm, and this lfm does their jobs (step 5).

The fixes:

| Rule | What it means | Do |
| --- | --- | --- |
| `migrate.nested` | a Go project inside another, usually a copy under `qa/` | delete the copy |
| `migrate.duplicate` | two projects claim one URL, or projects on several hosts | delete the stale one, or correct its `url`; for several hosts, `git mv` each host's projects (the message lists them) into a folder of its own and migrate each folder |
| `migrate.collision` | the folder a page's URL names exists and is not that page | move that folder away |
| `migrate.config` | a config value with no place in the new format | change it as the message says |
| `migrate.template` | a Go construct lfm's templates cannot say | rewrite that spot, see below |
| `migrate.render` | the migrated page shows something else than its old output, or does not build | read the two snippets; fix the Go spot, or see below for stale output |

`migrate.template` cases and their rewrites, each saying the same in Go:

- **A loop inside a tag** (`class="{{range}}…{{end}}"`): put the finished value in the page's data
  and print it, or make the loop build whole elements.
- **A block that closes and reopens an element** (`{{if eq $i 5}}</tbody><tbody>{{end}}`): two
  ranges over `slice .data.x 0 5` and `slice .data.x 5`, with the element between them.
- **A variable changed inside a loop and read after it**: compute the value before the loop, or
  store it in the data.
- **JSON written by hand inside `<script>`** (`[{{range}}{"a":"{{.a}}"}{{end}}]`): print the data
  itself, `<script type="application/json">{{.data.x}}</script>`, with the data shaped as the
  script reads it; lfm writes a value in a script as JSON.
- **An element opened in a block and closed after it** (`{{with .x}}<div>…{{end}}</div>`): move
  the close, and what lies between, inside the block (`$` reads the page there).

A `migrate.render` difference can come from an old `output/` built from an older template. If the
Go template is right and the output is not, delete that page's `output/` (git keeps it): the page is
then listed as not compared, and nothing else changes.

## 4. Write

```sh
lfm migrate --write
```

It proves the plan again, writes it, and leaves nothing of its own behind. The old templates,
partials, data files, Go build output and Go lfm's skill copies are gone; folders it emptied are
removed. Look at `git status`, then commit this as one change.

## 5. Compile and decide what is left

```sh
lfm compile
```

The migration is done when this compiles every page. The findings it reports now are the new
lfm's checks of content Go never checked (copy, design, links, performance); they are ordinary
implementation work, done with the implementation and site skills. Before that, settle what
the migration handed you:

1. **Scripts that worked around Go lfm.** Retire them; do not port them. What they did is built in:

   | The script | Now |
   | --- | --- |
   | copies shared partials into every page | one component in `_shared/` |
   | merges sitewide defaults into each `lfm.json` | `lfm-root.json`, inherited by every page |
   | generates a header, footer or nav from a list of links | a component reading `site.pages`, `page.children`, `page.path` |
   | fills checkout links into templates | `offers.<name>.checkout` in the config |
   | resizes and encodes images | `lfm compile` encodes them |
   | compiles page by page and assembles a site | one build into `_output/`; deploy that |

   If a placeholder (`{{SOMETHING_URL}}`) or a generated file is all that stands in the way, put
   the real value in the config, or make the shared part once in `_shared/`.
2. **Kept files.** Each is the author's, not lfm's. Delete what is junk (old QA screenshots, review
   copies, Go-era notes about the build), keep what is still used, and update docs that name Go
   paths.
3. **`migrate.variant`.** A partial whose copies differ in their structure, or in more than four
   values, so migrate could not merge them. Make one component that takes what differs as inputs
   (`current=page.path` for the page's own link) and call it from every page.
4. **`migrate.deliverable`.** Decisions only the owner can make, such as a product Go sold both on
   the page and in shops. Make each one as the message says.
5. **Skills.** Run `lfm skills install` so agents read this lfm's guides.

## What moved where

- `data.<key>` and `data/<key>.json` are top-level keys of `lfm.json`; templates read `page.<key>`.
  A key named like one of lfm's own (`offers`, `title`) is renamed with `Data` (`offersData`).
- `data.commerce.offers` is `offers`, each with its `checkout` URL.
- External `urls` are under `externalLinks` and print from there; URLs on the site itself became
  paths in the templates.
- A map a template walks is written in sorted key order, as Go walked it.
- Go's built-in footer is the `fox_footer` component in a site, or written into a standalone page,
  with its `footer.css`, without the two credit lines Go locked into it. A footer that held nothing
  else is gone. lfm writes no credit; a site that wants one writes it into its own footer.
- `build.browserData` is a `<script type="application/json" id="product-data">` before `</body>`.
- `build.validation` rule levels and budgets are top-level `rules` and `budgets`; a site's root
  allows the most any page did, so each page only tightens.
