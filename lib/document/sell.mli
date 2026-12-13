(** How a set of documents reaches buyers (rewrite/document.md 8): one ZIP per edition, handed on as
    goods with the Google Docs copy links first; in shops, a package for Etsy, Gumroad, Payhip and
    Ko-fi ({!Lfm_deliver.Shops}) with the ZIPs, the listing images, the facts the build proved and
    the Google Docs step to decide once. *)

type download = { name : string; edition : Edition.t; bytes : string; documents : int }
(** An edition's ZIP and how many documents it holds. *)

val zip_name : slug:string -> Edition.t -> string
(** [<slug>-<edition>.zip] *)

val zip :
  edition:Edition.t ->
  docx:(string * string) list ->
  pdf:(string * string) list ->
  guide:string option ->
  fonts:Lfm_office.Fonts.t ->
  families:string list ->
  (string, string) result
(** An edition's ZIP: [<Title>.docx] per document ([docx]: title, bytes), [PDF/<Title>.pdf] per
    print ([pdf]), the start guide ({!Start.zip_name}), and under [Fonts/] every face of [families]
    and every licence; folders named in the edition's language. Sorted, dated 2026-01-01, version
    2.0; documents, prints and faces stored, licence texts deflated: the same inputs are the same
    bytes. [Error] names two entries with one name (two documents with one title) instead of keeping
    one. *)

val facts :
  lang:string -> titles:string list -> families:string list -> Edition.t list -> string list
(** Go's four facts in the listing's language: the documents by title, the apps, the editions (one
    ZIP each), the fonts. *)

val goods :
  lang:string ->
  name:string ->
  seller:string ->
  version:string ->
  facts:string list ->
  cover:(unit -> Lfm_deliver.Goods.cover option) ->
  images:Lfm_deliver.Painted.image list ->
  docs:(string * string) list ->
  (string * Start.doc list) list ->
  download list ->
  Lfm_deliver.Goods.t
(** What a buyer gets: a "Make my Google Docs copy: <Title>" link per document with a linked master
    ([docs], ["<lang>/<key>"] to an address; each language's documents from the list, languages
    sorted), then one ZIP per edition labelled [EN · A4] with a note
    [A4 paper · 3 documents · .docx, PDF, Fonts] in the edition's language. *)

val package :
  file:string ->
  name:string ->
  listing:Lfm_deliver.Shop_listing.t option ->
  facts:string list ->
  images:Pictures.image list ->
  docs:(string * string) list ->
  (string * Start.doc list) list ->
  download list ->
  (string * string) list * Lfm_base.Diagnostic.t list
(** The shop package (path inside it, bytes): every edition's ZIP as the files Etsy takes, the
    images, a guide per shop saying what the start guides carry of the copy links, and the README
    with the Google Docs step; what a shop would refuse under [deliver.shops] at [file]. *)
