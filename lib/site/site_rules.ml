(* The rules sites and their config report (sections 2–4). *)
open Lfm_base

let structure =
  Rule.define "site.structure" "The site's folders follow its layout rules."
    ~help:
      "Errors when a folder breaks the layout lfm builds from: a page inside another page, a \
       folder lfm does not know (an unknown _ name, or _shared/ outside the root), a file in a \
       folder that holds only pages, a folder name that is not a slug and so cannot be an address, \
       or a symlink cycle. Move or rename it as the message says."

let config_loosened =
  Rule.define "config.loosened" "A page only tightens the limits its site sets."
    ~help:
      "Errors when a page's lfm.json loosens a limit the site's lfm-root.json sets: a higher \
       budget, a lower rule level, or null that removes a setting. Sites set the floor and pages \
       may only raise it. Remove the key from the page, or change it for every page in \
       lfm-root.json."

let config_unused =
  Rule.define "config.unused" ~severity:Severity.Warning
    "Every config key is read by lfm or a template."
    ~help:
      "Warns for a config key that lfm does not know and no template reads, or a rule level that \
       names no rule. It is likely misspelt, so the setting it was meant for does not apply. Fix \
       the name (the message suggests the nearest), or remove the key."

let config_retired =
  Rule.define "config.retired" "No config or project keeps Go lfm's retired format."
    ~help:
      "Errors when an lfm.json or lfm-root.json holds a key only Go lfm read (schemaVersion, data, \
       urls, links, footer, build), or a folder is a Go lfm project (lfm.json beside \
       index.html.tmpl, no page.html). lfm does not read them, so what they say would quietly stop \
       applying. The message says where each key went; lfm migrate moves a whole Go project."
