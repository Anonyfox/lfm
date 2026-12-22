(* The rules a compile reports (sections 4–6). *)
open Lfm_base

let warn = Severity.Warning

(* Pages and components *)
let page_missing =
  Rule.define "page.missing" "Every page has a readable page.html."
    ~help:
      "Errors when a page folder has no page.html, or one lfm cannot read. Without its template \
       the page cannot be built, so nothing of it ships. Add page.html beside the page's lfm.json, \
       or check the file's permissions."

let component_missing =
  Rule.define "component.missing" "Every component folder holds its template."
    ~help:
      "Errors when a folder in _shared/ has no template of its own name (_shared/card/ without \
       card.html). Pages calling the component would fail to render. Add the template, or remove \
       the folder."

let component_name =
  Rule.define "component.name" "Every component's folder name can be called from a template."
    ~help:
      "Errors when a folder in _shared/ has a name a template cannot call: names are lowercase \
       identifiers (lowercase letters, digits and underscores), and none may clash with a name \
       templates already use. Rename the folder and its files as the message suggests, and the \
       calls to it."

let site_empty =
  Rule.define "site.empty" "A site has at least one page."
    ~help:
      "Errors when a folder with lfm-root.json holds no page: nothing would be built or published. \
       Create a page inside the site with lfm init <name>."

let init =
  Rule.define "lfm.init" "lfm init creates the page or site it is asked for."
    ~help:
      "Errors when lfm init cannot create what it was asked for: the folder already holds a page \
       or site, it is inside another page, or the files cannot be written. Nothing was changed. \
       Choose another folder, or fix the permissions the message names."

let leftover =
  Rule.define "build.leftover" ~severity:warn
    "The previous output is removed completely after a publish."
    ~help:
      "Warns when the new output is live but lfm could not remove all of the output it replaced, \
       usually because something holds a file open or a permission forbids it. The site is \
       published correctly; only disk space is lost. Remove the folder the message names by hand; \
       the next compile also tries again."

let failed =
  Rule.define "build.failed" "The output is written whole, and one compile runs at a time."
    ~help:
      "Errors when lfm cannot write the output, or another compile of the same site holds its \
       lock. Nothing was published: the last good output stays live. Check that the output folder \
       is writable and has space, or wait for the other compile to finish."

let unformatted =
  Rule.define "fmt.unformatted" ~severity:warn
    "Templates and config are in the canonical form lfm fmt writes."
    ~help:
      "Warns for a template or config file that lfm fmt would change: tags not written one way \
       (spaces inside {{ }} and {% %}, operators and filters spaced, double quotes, lowercase \
       true, false and none), or JSON not indented two spaces a level. Files every author and \
       agent writes the same way read and compare the same way. Run lfm fmt on the site or page; \
       it changes only how tags and config are written, never text, HTML or white space."

(* The oracle *)
let html_syntax =
  Rule.define "html.syntax" "The page parses as written, without the browser repairing it."
    ~help:
      "Errors when the HTML a page ships is malformed, so browsers repair it into another tree \
       than the one lfm built and checked: unclosed or misnested elements, stray end tags, \
       elements where they cannot be. Visitors would get a page nobody checked. Fix the markup at \
       the line given."

let compaction =
  Rule.define "html.compaction" ~severity:Severity.Warning
    "The page ships compact: comments out, attribute quotes only where needed."
    ~help:
      "Warns when lfm's compact form of a page would have been read differently by a browser, so \
       the page ships uncompacted instead: still correct and fully checked, only slightly larger. \
       Compaction never touches text or white space and is proven on every page by parsing what \
       ships, so this points at an lfm bug. Report the page to lfm."

let updated =
  Rule.define "seo.updated" ~severity:warn "A page's updated date moves when its own content does."
    ~help:
      "Warns when a page's own words changed (its page.html or the content keys of its lfm.json, \
       read in canonical form) since lfm last saw its updated date, and that date is before today. \
       The date is the page's sitemap lastmod, which search engines trust only while it moves with \
       real changes; edits to _shared/ components and lfm-root.json do not count. Set updated to \
       today when readers would call the change significant. lfm keeps what it saw in \
       .lfm/updated: without that record, as in a fresh clone, there is nothing to remind of."

let stale =
  Rule.define "build.stale" ~severity:Severity.Warning
    "The checked output is what its source builds now."
    ~help:
      "Warns when lfm check reads a site's output folder whose files differ from what its source \
       compiles to now: changed, added or removed files. The checks then judged an older site than \
       the one in the source. Run lfm compile, then check again."

let check_read =
  Rule.define "check.read" "lfm check reads the target within its limits."
    ~help:
      "Errors when lfm check cannot read its target: a folder or file that does not exist or \
       cannot be opened, a URL that does not answer, or more than its limits (8 MiB a file, 32 MiB \
       of pages in all). Nothing else was checked. Point lfm check at the built page or the site's \
       output folder."

let engine =
  Rule.define "build.engine" "lfm's linked engines answer every request."
    ~help:
      "Errors when one of lfm's engines (CSS, scripts, images, HTML, styles) fails internally \
       instead of answering. This is a bug in lfm, not in the site; the work that engine does was \
       not done. Report it to lfm with the file the message names."

(* A page's Lighthouse metrics that Lantern could not simulate: lfm's bug, said under build.engine
   so the empty performance score is never silent. *)
let metrics_failed file (d : Lfm_native.Style.doc) =
  match Lfm_native.Style.metrics d with
  | Ok _ -> []
  | Error e ->
      [
        Rule.at engine file
          ("Lighthouse's metrics could not be simulated: " ^ e)
          ~fix:"Report this to lfm with the page; the performance score is missing.";
      ]

(* CSS and JS *)
let css =
  Rule.define "assets.css" "The page's CSS compiles."
    ~help:
      "Errors when Lightning CSS cannot parse or bundle a stylesheet: a syntax error, an @import \
       that cannot be resolved, or a file outside the site. A broken stylesheet does not ship. Fix \
       the CSS at the line given."

let css_dropped =
  Rule.define "assets.css-dropped" ~severity:warn "Browsers apply all of the page's CSS."
    ~help:
      "Warns for CSS that parses but that browsers would ignore: an unknown property or value, a \
       broken selector (which takes the rest of its rule with it). The page looks other than its \
       stylesheet says. Fix or remove the CSS at the line given."

let js =
  Rule.define "assets.js" "The page's scripts bundle."
    ~help:
      "Errors when esbuild cannot bundle a script: a syntax error, an import that cannot be \
       resolved, or CSS imported from JavaScript. A broken script does not ship. Fix the script at \
       the line given."

let js_warning =
  Rule.define "assets.warning" ~severity:warn "The page's scripts bundle without warnings."
    ~help:
      "Warns for what esbuild flags in a script that still bundles: code that likely does not do \
       what it says, such as a comparison that is always false or a duplicate key. Check the \
       script at the line given."

let inject =
  Rule.define "assets.inject" "A page with CSS or JavaScript has a <head> and a <body> for them."
    ~help:
      "Errors when a page has CSS but no <head> to link it from, or JavaScript but no <body> to \
       load it in. The page would ship without its styles or scripts. Give page.html the missing \
       element."

(* Referenced files and images *)
let missing =
  Rule.define "assets.missing" "Every file a page references exists."
    ~help:
      "Errors when a page, component or stylesheet references a local file that does not exist or \
       cannot be read. Visitors would get a missing image, download or font. Add the file there, \
       or fix the path: it is relative to the file it is written in."

let outside =
  Rule.define "assets.outside" "Every referenced file is inside the site."
    ~help:
      "Errors when a reference leads outside the site's folder, into lfm's own output or cache, or \
       through a symlink out of the site. Such a file would not ship with the site, or would ship \
       a build artefact. Move or copy the file into the site and reference it there."

let image =
  Rule.define "assets.image" "Every image reads and encodes."
    ~help:
      "Errors when an image is empty, cannot be decoded, or cannot be encoded into the formats lfm \
       ships. The page would show a broken image. Export the image again as JPEG, PNG or WebP."

let hint =
  Rule.define "assets.hint" ~severity:warn
    "A resource hint names a file that ships at an address of its own."
    ~help:
      "Warns for a <link rel=preload>, prefetch or modulepreload whose href names a local file \
       that ships at no address of its own: the page's CSS and JavaScript (bundled or inlined), an \
       image shipped in sized variants or inline, or a file nothing else uses. lfm removes such a \
       hint, since it would make visitors fetch a missing or unused file; a hint to a file that \
       ships is pointed at its address. Delete the hint: lfm loads the page's CSS and JavaScript \
       itself, and the first image of a page loads early with fetchpriority=\"high\" on its <img>."

let critical =
  Rule.define "critical.split" ~severity:warn
    "The first screen paints from inlined critical CSS; the rest of the stylesheet does not block \
     it."
    ~help:
      "Warns when lfm could not split a page's render-blocking stylesheet: laid out with only the \
       rules its first screen needs, at 390, 768 or 1440 px wide, some element on that screen \
       moved or painted differently, so the whole stylesheet keeps blocking the first paint. The \
       message names the element and what changed. Usually a rule for something below the fold \
       shapes the first screen (a grid column sized by far content, a sibling's width). Let the \
       first screen's layout depend only on its own elements' rules."

let sizes =
  Rule.define "images.sizes" ~severity:warn "A fluid image says how wide it shows."
    ~help:
      "Warns for an <img> with responsive candidates but neither width nor sizes: browsers then \
       assume it fills the screen and load a larger file than it shows, on phones most of all. Add \
       sizes with its displayed width, or a width attribute."

let icon_small =
  Rule.define "icons.small" ~severity:warn "The icon source is large enough for app icons."
    ~help:
      "Warns when a page's raster icon is smaller than 512 pixels on a side: the app icons lfm \
       makes from it (Android, iOS, the manifest) will be blurry. Use an SVG icon, or a PNG of at \
       least 512 by 512."

let images_cmyk =
  Rule.define "images.cmyk" ~severity:warn "Photos are in sRGB."
    ~help:
      "Warns for a CMYK JPEG: browsers and lfm's encoder convert its colours only approximately, \
       so it may look off on screen. Export it as an sRGB JPEG."

let social_fonts =
  Rule.define "social.fonts" ~severity:warn "A share card's text has a font to be drawn with."
    ~help:
      "Warns when a share card (an SVG rendered into the preview image) has text but the site has \
       no TrueType or OpenType font for it, so the text would be missing from the image. Put the \
       font as .ttf or .otf beside the card or in a _shared/ component folder."

let public_collision =
  Rule.define "public.collision" "Every public file ships under a name of its own."
    ~help:
      "Errors when a file from public/ (_public/ in a site) would ship to the same address as \
       another output, including names that differ only in case, or into _assets/, which lfm names \
       by content. One of them would be lost. Rename or move the file."

let public_outside =
  Rule.define "public.outside" "Public files are inside the site."
    ~help:
      "Errors when a file in public/ (_public/ in a site) is a symlink to something outside the \
       site, which would publish a file the site does not hold. Copy the file in instead of \
       linking to it."

(* Links *)
let links_declared =
  Rule.define "links.declared" "External links come from the config."
    ~help:
      "Errors for an external URL written into a template or visible copy instead of printed from \
       lfm.json or lfm-root.json. A URL in the config is checked once and changed in one place; \
       one typed into a page is easily invented or stale. Put the URL in the config and print it \
       from there."

let links_form =
  Rule.define "links.form" "Links to pages use the site's trailing-slash form."
    ~help:
      "Errors for a link to a page written in the other form than the site's trailingSlash setting \
       (/about against /about/). The other form answers with a redirect or a second copy of the \
       page. Write the link in the form the message gives."

let links_fragments =
  Rule.define "links.fragments" "A link to #id finds that id on its page."
    ~help:
      "Errors for a link whose fragment names an id the target page does not have, so the browser \
       lands at the top instead of the section. Add the id to the target element, or fix the \
       fragment."

let links_orphan =
  Rule.define "links.orphan" ~severity:warn "Every page is linked from another page."
    ~help:
      "Warns, when a whole site compiles, for a page no other page links to. Visitors and search \
       engines find it only by its address. Link to it from a related page or the navigation, or \
       remove it."

let links_relative =
  Rule.define "links.relative" "Links to pages are root paths."
    ~help:
      "Errors for a relative link to a page (../pricing/). It breaks when the page that holds it \
       moves, and in shared components it leads somewhere else on every page. Write the root path \
       the message gives."

let links_syntax =
  Rule.define "links.syntax" "Every link can work as written."
    ~help:
      "Errors for a link that cannot work as written: an empty href, or a protocol-relative URL \
       (//host/path), whose scheme depends on the page it is on. Give the link its target, as a \
       root path for a page or a full https:// URL from the config."

let links_unknown =
  Rule.define "links.unknown" "Every link to the site leads to one of its pages."
    ~help:
      "Errors for a link to a path under the site that is no page of it. Visitors would get a 404. \
       Link to an existing page (the message suggests the nearest), or create it with lfm init. A \
       path another server or build answers on the same host belongs under mounts in \
       lfm-root.json."

(* Go lfm's IDs of the release run and of what the compile now does itself (design section 6). *)
let () =
  let module L = Lfm_check.Layout_base in
  Rule.rename "bundle.warning" js_warning;
  Rule.rename "links.registry" links_declared;
  Rule.rename "release.critical" critical;
  Rule.split "release.layout"
    [
      L.first_screen;
      L.empty;
      L.overflow;
      L.covered;
      L.small_text;
      L.contrast;
      L.split;
      L.broken_words;
      Lfm_check.Glyph_gaps.rule;
      L.no_script;
    ];
  Rule.retire "links.literal"
    ~why:"Links to the site's pages are plain hrefs now, which links.unknown checks.";
  Rule.retire "footer.duplicate"
    ~why:"lfm adds no footer of its own: a footer is a component in _shared/ the page calls.";
  List.iter
    (fun id ->
      Rule.retire id
        ~why:
          "lfm runs no browser and no Lighthouse: every compile renders and checks the page itself.")
    [
      "release.browser";
      "release.lighthouse";
      "release.pending";
      "release.validate";
      "lighthouse.run";
    ]
