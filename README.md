# lfm

[![CI](https://github.com/Anonyfox/lfm/actions/workflows/ci.yml/badge.svg)](https://github.com/Anonyfox/lfm/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/Anonyfox/lfm)](https://github.com/Anonyfox/lfm/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

`lfm` is an agent-first compiler for landing pages, sites and the digital products they sell, for
people who use coding agents to research buyers and build a page for one offer. Its own site,
[lfm.cash](https://lfm.cash), came out of the same research, design and implementation process.

```sh
curl -fsSL https://lfm.cash/install.sh | sh
```

If `lfm` is not found after installing, add `~/.local/bin` to your `PATH` (`export PATH="$HOME/.local/bin:$PATH"`).

[Get release notes by email](https://news.lfm.cash/?source=readme) (double opt-in): click the confirmation link we email you to subscribe, and unsubscribe with one click in every email.

![lfm check on a generated page: errors for its violet gradient, cream background and system font, warnings for its stock phrases, each with a fix](docs/media/demo.webp)

Your agent writes each page as an HTML template with its config, styles and scripts; lfm compiles
them into a static folder. Before anything is written it checks correctness, speed, accessibility,
search metadata, how every screen of the page looks at phone and desktop sizes, and the defaults of
generated design and copy. Every finding names its rule and how to fix it.

One binary for macOS and Linux, no browser, runtime or network needed to build; one folder you can
upload anywhere. The agent interface is a CLI with `--json` everywhere and [SKILL.md](SKILL.md).

## How it compares

The [landing page tool comparison](https://lfm.cash/compare/) describes these workflow fits:

- Code / agent: lfm, checked static pages and sites; Astro, multi-page components; Hugo, large content sites.
- Visual editor: Carrd, simple one-page sites; Framer, design, interactions and CMS.
- Agents read copy, metadata and accessibility findings together.
- lfm lacks managed hosting and visual editing.

## Ask your agent

Give any coding agent (Claude Code, Codex, Cursor, OpenCode, Gemini CLI and others) this request:

> Make a landing page for my sourdough course with lfm: https://lfm.cash/SKILL.md

[SKILL.md](SKILL.md) tells the agent how to install `lfm`, set up a project and follow the process.
To have every agent session pick it up by itself for requests like "generate me a landing page", install
it once as a user skill:

```sh
for d in ~/.agents/skills/lfm ~/.claude/skills/lfm; do mkdir -p "$d" && curl -fsSL https://lfm.cash/SKILL.md -o "$d/SKILL.md"; done
```

`~/.agents/skills` is read by Codex, Cursor, OpenCode, Gemini CLI and GitHub Copilot; `~/.claude/skills`
by Claude Code. Keep only the one your agents need.

On Grok Bot, add the [lfm.cash bot](https://x.ai/bot/HgpgiMSirsCBrsQpdLeDf): it installs lfm on its own computer and runs the same
process, asking you only what you decide. Its setup is in [docs/grok-bot.md](docs/grok-bot.md).

## Install

The script at the top downloads the [release](https://github.com/Anonyfox/lfm/releases) for macOS
(13 or newer) or Linux (amd64 or arm64), checks it against the release's `checksums.txt` and puts
`lfm` in `~/.local/bin`, without sudo. It then runs `lfm agent attach`, which hooks the coding agents
on the machine so every edit they make is checked (`LFM_NO_ATTACH=1` skips it, for `lfm init` too).
`LFM_VERSION=v0.3.0` pins a release and `LFM_INSTALL_DIR` changes the folder. With Homebrew:

```sh
brew install anonyfox/tap/lfm
```

Each archive is built by this repository's release workflow and carries its attestation, which
`gh attestation verify lfm_linux_amd64.tar.gz -R Anonyfox/lfm` checks.

The Linux binary is static and the macOS one links only the system: nothing else to install. Lighthouse
scores, layout, screenshots, prints and every check run inside lfm, with no Chrome.

## Start a page

```sh
lfm init sourdough-course   # a page that compiles cleanly, with the process skills for your agent
cd sourdough-course
lfm dev --open              # a live preview, rebuilt and checked on every save
```

Then ask your agent for the page. It works in three phases, each with its own skill:

1. **research**: real buyer voices and competitor pages, verbatim and dated, into `research/`.
2. **design**: `concept.md` from the research: buyer, mechanism, direction, palette, type, imagery,
   motion and copy, every decision cited to a source.
3. **implementation**: the page from `concept.md`, until `lfm compile` is clean and every screen holds
   up on phone and desktop.

The compiler checks each handover: missing research, an uncited concept or a page that ignores the
concept's palette, type and imagery show up as findings. Every report ends with the next step and the
skill for it, so an agent working unattended stays on the path. When it says deploy, upload `output/`
to the URL in `lfm.json`.

Several pages make a site: `lfm init my-site --site`, then `lfm init my-site/pricing` for each page. A
site shares config (`lfm-root.json`), components (`_shared/`), research and concept, links between
pages are checked, and the whole site builds into `_output/` with its sitemap. A page can also sell a
**book**, **printable**, **spreadsheet**, **document** template set, **deck**, **paper** or a
**bundle** of them: lfm builds the files buyers download, the download page and the shop listings, and
checks them like the page.

## For agents

| Command | Use |
| --- | --- |
| `lfm` | What lfm is, how to start, every command |
| `lfm <command> --help` | Usage, flags and behaviour of one command |
| `lfm init [path] [--site]` | A page or site that compiles cleanly |
| `lfm compile [target…] [--profile NAME] [--strict-warnings]` | Check and build; the last line is the next step |
| `lfm dev [--open]` | Live preview of every page, rebuilt on every save |
| `lfm check <url\|folder\|file> [--rules …] [--origin <https://host>]` | Check any built page or site, however it was made |
| `lfm skills [topic]` / `lfm skills install` | The process skills, printed or installed where your agent loads them |
| `lfm rules [id]` | Every check, or what one means and how to fix it |
| `lfm config <page> [key]` | A page's effective config and where each value comes from |
| `lfm tools <tool>` | Single jobs: Lighthouse scores, critical CSS, screenshots, AI-text, images, icons, inspect |
| `lfm migrate` | Move a project of the Go lfm (0.2) to this one, proven against its old output |

Every command takes `--json`, which mirrors the human report: `schemaVersion`, `errors`, `warnings`, `findings` (each
with rule, message, location and fix) and `next`. Exit codes: 0 clean, 1 errors (or warnings with
`--strict-warnings`), 2 a command-line mistake, 3 lfm itself failed. `lfm compile` writes its output
when only warnings remain; nothing is written while an error does.

`lfm skills install` puts the skills where the project's agent loads them (`.agents/skills` or
`.claude/skills`; `--agents`, `--claude` and `--global` choose explicitly). Each installed `SKILL.md`
records the lfm version and a digest of its text, so running it again after an upgrade replaces
untouched copies and keeps copies the project changed (`--force` replaces them too).

## What a compile guarantees

- **Correct:** every template value exists and has the right shape; config mistakes point at their JSON
  key; links between pages, fragments and external URLs are checked against the site; HTML parses
  without browser repairs; scripts run without errors.
- **Fast:** CSS and JS are bundled and minified, critical CSS inlined, images encoded as responsive WebP
  and sized against layout shift, HTML compacted without touching text, size budgets held; Lighthouse's
  four scores are computed on every build.
- **Findable and shareable:** canonical URL, metadata, headings, structured data, language versions and
  social previews are checked; sitemap, robots.txt, favicons and feeds are generated.
- **Usable:** controls have names, labels and focus order work, forms and disclosures behave, text keeps
  its contrast, motion respects reduced-motion settings.
- **Seen whole:** every page is laid out and painted at phone, tablet and desktop sizes on every build;
  empty stretches, sideways scrolling, covered or unreadable text and missing glyphs are reported. The
  agent sees the frames themselves through its hook, `lfm dev` or `lfm tools shot`.
- **Distinct:** typical generated-design defaults (stock palettes, eyebrow labels, emoji bullets,
  icon-card grids and more) and the phrases and rhythm of generated copy are reported, with an explicit
  way to keep one deliberately; the page is held to the palette, typefaces, imagery and phrases its
  `concept.md` decided.
- **Sellable:** a Stripe Payment Link or Checkout offer shows its price, the page links the legal pages
  a purchase needs, and every deliverable it sells is built, checked and placed behind its checkout.
- **Safe to ship:** nothing is written until every check passes, and a failed compile keeps the last
  good output.

## FAQ

### What is an agent-first landing page compiler?

lfm gives coding agents a CLI and skills for research, design and implementation, then checks and
compiles their templates into static files. Reports include findings, fixes and the next step;
`--json` gives an agent the same information.

### Can I use lfm with Claude Code, Codex or Cursor?

Yes, as well as OpenCode, Gemini CLI and other coding agents. Give the agent the request under
[Ask your agent](#ask-your-agent), or install the entry skill for future sessions. `lfm agent attach`
hooks the agents it finds, so each edit is answered with what changed and the next step.

### Where can I host an lfm landing page?

Upload `output/` (`_output/` for a site) to a static host at the URL declared in the config. The
compiled pages need no framework or server runtime; see [compiling](docs/compiling.md) for the output.

### Can lfm check an existing website?

`lfm check` accepts a URL, a sitemap URL, a folder or a file without an lfm project. See
[checking any built page](docs/check.md) for targets, limits and reports.

### Do I need Chrome or Lighthouse to use lfm?

No. Layout, painting, scripts, screenshots, prints and Lighthouse's scoring model run inside lfm, so
every build checks what a browser would show, in milliseconds and the same on every machine.

### I used lfm 0.2. What changes?

The Go lfm compiled one page from `index.html.tmpl`; this one builds pages and sites from `page.html`
(Jinja templates), with shared components, and has no release mode: one compile does everything. Run
`lfm migrate` in an old project: it translates templates and config, proves every page against its old
output and writes the new layout. `lfm rules <old-id>` says where a rule of the Go lfm went.

## Docs

- [Authoring](docs/authoring.md): pages, sites, templates, components, config, assets and deliverables.
- [What `lfm compile` does](docs/compiling.md): the stages, the output, profiles, mounts and feeds.
- [Checking any built page](docs/check.md): targets, pairing with a source, rule groups and limits.
- [lfm.json reference](docs/config.md) and [rule reference](docs/rules.md), written from the binary.
- [The lfm.cash Grok Bot](docs/grok-bot.md): the handoff a Grok Bot follows to set up and share it.
- [Architecture](docs/architecture.md) and [contributing](CONTRIBUTING.md): building, testing, the code map.

## License

[MIT](LICENSE). The binary also contains software and data under their own licences:
[THIRD_PARTY_NOTICES.txt](THIRD_PARTY_NOTICES.txt), printed by `lfm version --licenses`.

[lfm.cash](https://lfm.cash)
