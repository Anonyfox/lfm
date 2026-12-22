# Checking any built page

`lfm check <target>` runs the rule catalogue on pages lfm did not build, or on lfm's output after it
was deployed: a URL, a sitemap URL, a folder, an `.html` file, or a `.txt` or `.md` file of prose. It
needs no lfm project and writes nothing.

```sh
lfm check https://example.com/
lfm check https://example.com/sitemap.xml   # every page it lists, as one site
lfm check dist/                             # every .html file under a folder
lfm check draft.md --lang de                # the copy rules on prose
```

## How pages are read

Pages are read as a browser reads them: bytes decoded by their charset, parsed by html5ever, styled by
the same cascade the compiler uses, laid out and painted at phone, tablet and desktop sizes, their
scripts run, and Lighthouse's four scores computed. Nothing needs Chrome.

- **A URL** is fetched with what it loads (stylesheets, scripts, fonts, images) through lfm's own TLS
  stack, which trusts `SSL_CERT_FILE`, else the macOS keychains or the system's bundle, and honours
  the usual proxy variables. At most five redirects and eight files at a time. A URL that answers
  with a sitemap or a sitemap index checks every page listed, and a listed page that does not answer
  is a finding. How the page and its files were served counts too, as Lighthouse counts it: their
  headers (Content Security Policy, the cross-origin policies, `X-Robots-Tag`), the cookies they set,
  the origin's `robots.txt`, and whether a URL asked for over HTTP redirects to HTTPS.
- **A folder** serves every `.html` file at its path (`a/index.html` at `a/`) and every other file
  beside it, at the origin of the home page's canonical URL. Folders never touch the network.
- **A text file** is read as prose in the language `--lang` names, for the copy rules that need no
  config.

Limits: 8 MiB a file, 32 MiB of pages in all, 512 files loaded by one page. The number of pages is no
limit; the bytes bound a read.

## Pairing with a source

A folder inside an lfm project's output (`output/`, `_output/` or a profile's `output-NAME/`) is paired
with its source automatically, and a URL with `--source <site or page>`. Paired, the pages are checked
with their source's config (rule levels, budgets, intensity, copy rules) and compared with what the
source compiles to now, so a deploy of stale output is reported. Without a source, rules that need
one (research, concept, links declared in config) are listed as skipped, with why.

## Options

| Flag | Effect |
| --- | --- |
| `--rules seo,a11y` | Report only these rule families or IDs; `-design` reports all but one. The report lists what it left out. |
| `--origin https://example.com` | Judge a page served from a loopback address (a dev server) as if served from this origin, for canonical, host and mixed-content rules. |
| `--source DIR` | Pair a URL with the site or page that built it. |
| `--lang TAG` | The language of a text file, as a BCP 47 tag. |
| `--intensity LEVEL` | Judge pages at restrained, balanced or immersive; by default their source's, else none. |
| `--strict-warnings` | Exit 1 while any warning remains. |
| `--json` | The report as one object: `schemaVersion`, `findings` (each file named from the site's root), each page's errors and warnings under `verdicts`, the `source` it was paired with, `lighthouse`, `skipped` (rules that could not run, and why) and `next`. |

Exit codes: 0 no errors, 1 errors (or warnings with `--strict-warnings`), 2 a command-line mistake,
3 lfm itself failed.

## After a deploy

`lfm check https://<site>/sitemap.xml` checks every live page as one site, the cross-page rules
(duplicate titles, orphaned pages, language versions) included. It is the step after a deploy that
the compile report names. The [rule reference](rules.md) explains every finding; `lfm rules <id>` prints
one.
