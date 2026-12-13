open Lfm_base

let path =
  Rule.define "deliver.path" "A deliverable sold on its page has an unlisted download folder."
    ~help:
      "Errors when a deliverable sells on its page (sell: page, the default) without a path, with \
       one shorter than 16 characters or with characters other than lowercase letters, digits and \
       single hyphens, or with one a page of the site already uses. The path is the only lock on \
       the files buyers pay for. Use the fresh path the fix prints, and point the checkout's \
       success URL at it."

let leak =
  Rule.define "deliver.leak" "No page shows where the paid files are."
    ~help:
      "Errors when a page, the sitemap or the site's page list contains a deliverable's download \
       path: anyone could take the files without paying. Remove the link or text; buyers reach the \
       download page from the checkout's success URL only."

let meta =
  Rule.define "deliver.meta" "Nothing a buyer reads names AI or hedges."
    ~help:
      "Errors when a product's own text (a workbook's cells, notes and rows, a printable's pages) \
       or what a buyer reads in listing.md (title, description, back cover, tags; not the AI \
       section) names AI in a product whose subject it is not, says how the product was made, \
       hedges or disclaims (not advice, at your own risk), says its people are invented, or keeps \
       text left from drafting. AI use goes in the listing's AI section as Text, Images and Tools, \
       for the shops' own forms; no description mentions it."

let listing =
  Rule.define "deliver.listing" ~severity:Severity.Warning
    "A shop listing says what shops ask for, within their limits."
    ~help:
      "Warns when listing.md of a deliverable sold in shops is missing, out of its format, or over \
       a shop's limits: a title over 140 characters, a description under 200 or with links or \
       contact details, more than 13 tags or a tag over 20 characters, a price other than the \
       page's offer, an AI use declared without its tools, a Statement line. Fix the listing; \
       shops refuse or bury listings that break them."

let shops =
  Rule.define "deliver.shops" ~severity:Severity.Warning
    "The files fit every shop they are packed for."
    ~help:
      "Warns when a shop package breaks a shop's limits: a file over Etsy's 20 MB, more files than \
       Etsy's five even after packing them by paper, links in the files that send buyers off Etsy. \
       Make the files smaller or fewer, or sell that product elsewhere."

let seller =
  Rule.define "deliver.seller" ~severity:Severity.Warning "Every product names its seller."
    ~help:
      "Warns while lfm.json has no seller.name for a page that sells a deliverable: the files, \
       their start guide, the download page and the shops then name no seller. Ask the owner for \
       the name they sell under and set \"seller\": {\"name\": \"…\"}."

(* What the deliverables called their own before every kind shared these. *)
let () = Rule.rename "spreadsheet.delivery" leak
