(* The rules a compile reports (sections 4–6). *)
open Lfm_base

let warn = Severity.Warning

(* Pages and components *)
let page_missing = Rule.define "page.missing" "A page has no readable page.html."
let component_missing = Rule.define "component.missing" "A component folder has no template."
let component_name = Rule.define "component.name" "A component's folder name cannot be called."
let site_empty = Rule.define "site.empty" "A site has no pages."
let init = Rule.define "lfm.init" "lfm init cannot create the page or site."

let leftover =
  Rule.define "build.leftover" ~severity:warn "The previous output could not be removed completely."

let failed = Rule.define "build.failed" "The output could not be written, or the site is busy."

(* The oracle *)
let html_syntax =
  Rule.define "html.syntax"
    "The page has markup the browser repairs, so visitors get another page than the one checked."

let compaction =
  Rule.define "html.compaction" ~severity:Severity.Warning
    "The page ships compact: comments out, attribute quotes only where needed."
    ~help:
      "Warns when lfm's compact form of a page would have been read differently by a browser, so \
       the page ships uncompacted instead: still correct and fully checked, only slightly larger. \
       Compaction never touches text or white space and is proven on every page by parsing what \
       ships, so this points at an lfm bug. Report the page to lfm."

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
       of pages, 512 pages). Nothing else was checked. Point lfm check at the built page or the \
       site's output folder."

let engine =
  Rule.define "build.engine" "A linked engine failed: an internal error, not a problem in the site."

(* CSS and JS *)
let css = Rule.define "assets.css" "CSS that Lightning CSS cannot compile."
let css_dropped = Rule.define "assets.css-dropped" ~severity:warn "CSS that browsers would ignore."
let js = Rule.define "assets.js" "A script that esbuild cannot bundle."
let js_warning = Rule.define "assets.warning" ~severity:warn "A script esbuild warns about."
let inject = Rule.define "assets.inject" "A page has CSS or JS but no <head> or <body> for it."

(* Referenced files and images *)
let missing = Rule.define "assets.missing" "A referenced file does not exist."
let outside = Rule.define "assets.outside" "A reference leads outside the site."
let image = Rule.define "assets.image" "An image cannot be read or encoded."

let hint =
  Rule.define "assets.hint" ~severity:warn
    "A resource hint names a file that ships at an address of its own."
    ~help:
      "Warns for a <link rel=preload>, prefetch or modulepreload whose href names a local file \
       that        ships at no address of its own: the page's CSS and JavaScript (bundled or \
       inlined), an        image shipped in sized variants or inline, or a file nothing else uses. \
       lfm removes such a        hint, since it would make visitors fetch a missing or unused \
       file; a hint to a file that        ships is pointed at its address. Delete the hint: lfm \
       loads the page's CSS and JavaScript        itself, and the first image of a page loads \
       early with fetchpriority=\"high\" on its        <img>."

let sizes =
  Rule.define "images.sizes" ~severity:warn "A fluid image without sizes loads more than it shows."

let icon_small =
  Rule.define "icons.small" ~severity:warn "The icon source is too small for app icons."

let images_cmyk =
  Rule.define "images.cmyk" ~severity:warn "A CMYK JPEG, whose colours convert only approximately."

let social_fonts = Rule.define "social.fonts" ~severity:warn "A share card's text has no font."
let public_collision = Rule.define "public.collision" "A public file collides with another output."
let public_outside = Rule.define "public.outside" "A public file is a symlink out of the site."

(* Links *)
let links_declared = Rule.define "links.declared" "An external link that is not in the config."
let links_form = Rule.define "links.form" "A link in the wrong trailing-slash form."
let links_fragments = Rule.define "links.fragments" "A link to an id the target page lacks."
let links_orphan = Rule.define "links.orphan" ~severity:warn "A page no other page links to."
let links_relative = Rule.define "links.relative" "A relative link to a page."
let links_syntax = Rule.define "links.syntax" "A link that cannot work as written."
let links_unknown = Rule.define "links.unknown" "A link to a page the site does not have."
