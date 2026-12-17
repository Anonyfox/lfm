open Lfm_base

let config =
  Rule.define "printable.config" "deliverables.printable says how the printable sells."
    ~help:
      "Errors when a page has a printable and lfm.json has no deliverables.printable, when its \
       sell is not page, shops or bundle, or when its offer names no offer in offers. Set the keys \
       lfm config deliverables.printable describes."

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

let art =
  Rule.define "printable.art" "The pictures the plan calls for are in the printable."
    ~help:
      "Errors when concept.md's Art line for the printable names pictures and no page holds one at \
       least 20 mm on each side (an image or a drawing, not an icon or a rule). A product planned \
       with art and shipped without it is the typed form buyers scroll past. Add the art where the \
       Spark shows, the cover first, or decide Art: none: and why."

let overflow =
  Rule.define "printable.overflow" "Everything on a page fits on its paper."
    ~help:
      "Errors when text or an element runs past the edge of its page. Each page is cut at the \
       paper's size, so what runs past is not printed. Shorten the content, make it smaller, or \
       split it over two pages."

let safe_margin =
  Rule.define "printable.safe-margin" "Text, images and lines keep 6.35 mm from the paper's edge."
    ~help:
      "Errors when text, an image, an SVG or a visible border comes within 6.35 mm (a quarter \
       inch) of the paper's edge. Home printers cannot print there, so it comes out cut. Keep it \
       inside the page's padding; a background meant to run to the edge goes on an element marked \
       data-bleed."

let text_size =
  Rule.define "printable.text-size" "Printed text is large enough to read and write next to."
    ~help:
      "Errors when text prints below 10 pt on paper, or 12 pt on the tablet edition, where pages \
       are seen smaller than printed. Smaller text is hard to read on paper and impossible to \
       write beside. Make it larger, or say less."

let lines =
  Rule.define "printable.lines" "Printed lines are thick and dark enough to show."
    ~help:
      "Errors when a visible border is thinner than 0.5 pt or lighter than 35 % grey. Home \
       printers drop such lines, so a form's write-in lines or a table's grid vanish. Make the \
       line thicker or darker."

let files =
  Rule.define "printable.files" "Every image and font the printable uses is in its folder."
    ~help:
      "Errors when an image or a font the printable names is not a file lfm can find, or a font \
       family is named that no @font-face of the printable declares. It would print without it, or \
       in another font. Add the file, fix the path, or declare the font."

let fonts =
  Rule.define "printable.fonts" "Every character is drawn by the printable's own fonts."
    ~help:
      "Errors when a font of the printable lacks characters its text uses: they print in lfm's \
       fallback font, or as empty boxes where it lacks them too (Arabic, Chinese). Invisible \
       characters (a soft hyphen, a bidi isolate) need no glyph. Use a font that has them, or add \
       one that does after it in font-family."

let resolution =
  Rule.define "printable.resolution" "Every image has at least 150 dpi as printed."
    ~help:
      "Errors when a photo or raster image has fewer than 150 pixels per inch at the size it \
       prints. It prints visibly blurred or blocky. Use a larger image, or print it smaller."

let sharpness =
  Rule.define "printable.sharpness" ~severity:Severity.Warning "Every image has 300 dpi as printed."
    ~help:
      "Warns when a photo or raster image has fewer than 300 pixels per inch at the size it \
       prints. It prints softer than the text around it. Use a larger image, an SVG, or print it \
       smaller."

let contrast =
  Rule.define "printable.contrast" ~severity:Severity.Warning
    "Printed text stands out from what it is printed on."
    ~help:
      "Warns when text has less contrast with its background than WCAG asks (4.5:1, or 3:1 for \
       large text), measured on the painted page: ink on paper fades further on home printers. \
       Darken the text or lighten what is behind it."

let look =
  Rule.define "printable.look" ~severity:Severity.Warning ~fixed:true
    "The printable is set in the concept's typefaces and colours."
    ~help:
      "Warns when, once the page has a concept, the printable sets text in a typeface its Type \
       table does not declare, or prints a colour its Palette does not hold (tints of a declared \
       colour pass, and greys, which are black ink at a lower density). The product a buyer gets \
       after paying looks like the page that sold it, and its look comes from the research like \
       the page's, not from what a planner usually looks like. Use the concept's typefaces and \
       colours, or change the concept first."

let space =
  Rule.define "printable.space" ~severity:Severity.Warning ~fixed:true "Every page uses its paper."
    ~help:
      "Warns when a page after the cover leaves more than a third of its height empty: no text, no \
       lines to write on, no picture, no filled box in one stretch. Buyers pay for pages that \
       work, and a half-empty page reads as filler. Give the page's job the room: more rows or \
       lines to write on, larger boxes, the next part moved up; or join two thin pages into one. A \
       page-wide background does not count as filled."

let unsupported =
  Rule.define "printable.unsupported" "Every part of the printable is one lfm can lay out."
    ~help:
      "Errors when a page uses CSS lfm's layout engine does not lay out yet: multi-column layout \
       (columns, column-count), subgrid or a 3D perspective. The PDF is laid out by that engine, \
       so it would show the area otherwise than a browser, and the other checks leave it out. \
       Reach the same design another way: columns as a grid of one element per column."

let broken_words =
  Rule.define "printable.broken-words" ~severity:Severity.Warning
    "Words break at a hyphen, or not at all."
    ~help:
      "Warns when a line breaks inside a word without a hyphen, as overflow-wrap: anywhere or \
       word-break: break-all do to a word too long for its column: Schädlingsbekämp | fer reads as \
       two words. Let it hyphenate instead: hyphens: auto, with the page's language (lang), breaks \
       at a syllable and prints the hyphen, as does a soft hyphen (&shy;) written into the word. \
       Or give the word room: a wider column or a shorter word."

let cut_pages =
  Rule.define "printable.cut-pages" ~severity:Severity.Warning
    "An edition asks the buyer to cut out four pages or fewer."
    ~help:
      "Warns when more than four pages of an edition are marked data-cut. Cutting is the part \
       buyers skip and complain about; each page to cut out costs goodwill. Combine them, or make \
       some of them pages to fill in instead."

let page_counts =
  Rule.define "printable.page-counts" ~severity:Severity.Warning
    "Editions of one paper have the same pages."
    ~help:
      "Warns when two editions of one paper size have different page counts, such as a color and \
       an ink-saving A4. Variants change how pages look, not which pages there are; a buyer \
       switching between them loses their place. Make the variants differ in style only."

let markup =
  Rule.define "printable.markup" "The printable's HTML is read as it was written."
    ~help:
      "Errors when the rendered pages hold markup an HTML parser repairs: a block inside a \
       paragraph, text directly in a table, nested links. The PDF is laid out from what the parser \
       builds, which is not the page lfm checked. Fix the markup at the line given."

let proof =
  Rule.define "printable.proof" "The PDF shows every page as it was checked."
    ~help:
      "Errors when the written PDF, rendered back, shows a page visibly otherwise than lfm laid it \
       out and checked it: something the page's CSS uses prints differently (a filter, a mask, a \
       background pattern). The buyer would get another page than the one checked. Do without that \
       effect on the page named, or report it to lfm with the printable. Also errors when the PDF \
       would not be accessible as PDF/UA-1 requires: a character no font of the printable draws, a \
       heading or a link without text, an image without alternative text."

(* Go lfm's printable IDs: the shared deliverable rules; the plan now lives in lfm.json. *)
let () =
  Rule.rename "printable.listing" Lfm_deliver.Deliver_rules.listing;
  Rule.rename "printable.channels" Lfm_deliver.Deliver_rules.shops;
  Rule.rename "printable.concept" config;
  Rule.split "printable.layout" [ overflow; safe_margin ]
