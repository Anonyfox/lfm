open Lfm_base

let data =
  Rule.define "printable.data" "Every data file is JSON the template can read."
    ~help:
      "Errors when a file in deliverables/printable/data/ is not valid JSON, or its name cannot be \
       read as data.<name> (letters, digits and _, starting with a letter). The printable cannot \
       render. Fix the JSON at the line given, or rename the file."

let pages =
  Rule.define "printable.pages" "Every printed thing is on a page."
    ~help:
      "Errors when the template prints text or an element outside a top-level <section>, or an \
       edition has no pages at all. Each top-level <section> is one page of the PDF; anything \
       between them would print nowhere. Move it into a section, or remove it."

let refs =
  Rule.define "printable.refs" "Every page reference and internal link finds its target."
    ~help:
      "Errors when a page-ref or a link to #id names an id no page has, or two elements share an \
       id. Page numbers in a contents page and links in the tablet edition come from these ids; a \
       wrong one prints a blank number or a dead link. Give the target its id, or fix the \
       reference."
