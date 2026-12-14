(** How a spreadsheet reaches buyers (rewrite/spreadsheet.md 7), from the files the build made: on
    its page, the download page with the Google Sheets copy links first and then every file with a
    line on what it is; in shops, a package for Etsy, Gumroad, Payhip and Ko-fi (lfm_deliver's
    {!Lfm_deliver.Shops}) with a ZIP per edition when Etsy's five files do not hold them, the
    listing images, the facts the build proved, and what the owner keeps in mind about the Google
    Sheets masters. *)

type kind = Blank | Example | Start

type download = { name : string; edition : Workbook.edition; kind : kind; bytes : string }
(** A file buyers get. *)

val facts : lang:string -> formulas:int -> Workbook.edition list -> Layout.t -> string list
(** What the files hold, for the shops' descriptions and the README: the tabs, the formulas, the
    apps, the editions; in the listing's language. *)

val goods :
  lang:string ->
  name:string ->
  version:string ->
  byline:string ->
  facts:string list ->
  cover:(unit -> Lfm_deliver.Goods.cover option) ->
  images:Lfm_deliver.Painted.image list ->
  sheets:(string * string) list ->
  prose:Lfm_deliver.Prose.t list ->
  Workbook.edition list ->
  download list ->
  Lfm_deliver.Goods.t
(** What a buyer gets: a copy link per edition with a linked master (labelled by edition when there
    are several), then each file. *)

val package :
  file:string ->
  slug:(Workbook.edition -> string) ->
  name:string ->
  listing:Lfm_deliver.Shop_listing.t option ->
  facts:string list ->
  images:Pictures.image list ->
  sheets:(string * string) list ->
  Workbook.edition list ->
  download list ->
  (string * string) list * Lfm_base.Diagnostic.t list
(** [sheets]: [deliverables.spreadsheet.sheets], so the guides say of the copy links what is true:
    carried by the start guides, or still to be made. The shop package (path inside it, bytes) and
    what a shop would refuse, each edition's ZIP named by [slug] (its files' own name) and its key,
    under [deliver.shops] at [file]: a file over Etsy's 20 MB, more files than Etsy's five even
    zipped by edition, an image over {!Pictures.max_bytes}. *)
