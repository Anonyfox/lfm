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

let listing =
  Rule.define "deliver.listing" ~severity:Severity.Warning
    "A shop listing says what shops ask for, within their limits."
    ~help:
      "Warns when listing.md of a deliverable sold in shops is missing, out of its format, or over \
       a shop's limits: a title over 140 characters, a description under 200 or with links or \
       contact details, more than 13 tags or a tag over 20 characters, a price other than the \
       page's offer, an AI use not declared with its tools and statement. Fix the listing; shops \
       refuse or bury listings that break them."

let shops =
  Rule.define "deliver.shops" ~severity:Severity.Warning
    "The files fit every shop they are packed for."
    ~help:
      "Warns when a shop package breaks a shop's limits: a file over Etsy's 20 MB, more files than \
       Etsy's five even after packing them by paper, links in the files that send buyers off Etsy. \
       Make the files smaller or fewer, or sell that product elsewhere."
