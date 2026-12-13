(** How a set of decks reaches buyers (rewrite/deck.md 8, survey 7.3, 7.6, 7.8): one ZIP per
    language; on its page, the download page with the Google Slides copy links first and then each
    language's ZIP; in shops, a package for Etsy, Gumroad, Payhip and Ko-fi ({!Lfm_deliver.Shops})
    with the ZIPs, the listing images, the facts the build proved and the Google Slides step to
    decide once. *)

type download = { name : string; lang : string; bytes : string; decks : int }
(** A language's ZIP and how many decks it holds. *)

val zip_name : slug:string -> string -> string
(** [<slug>-<lang>.zip] *)

val prints : lang:string -> title:string -> Prints.t -> (string * string) list
(** A deck's prints as files of the ZIP's PDF folder (name, bytes), named in [lang]: [<Title>.pdf]
    the slides, [<Title> - Notes (A4).pdf] per paper, [<Title> - Quiz (A4).pdf] per paper when the
    deck asks questions, [<Title> - Attendance (A4).pdf] per paper when it prints the attendance
    sheet. *)

val zip :
  lang:string ->
  pptx:(string * string) list ->
  pdf:(string * string) list ->
  guide:string option ->
  fonts:Lfm_office.Fonts.t ->
  families:string list ->
  (string, string) result
(** A language's ZIP: [<Title>.pptx] per deck ([pptx]: title, bytes), [PDF/<name>] per print ([pdf]:
    {!prints}' names), the start guide ({!Start.zip_name}), and under [Fonts/] every face of
    [families] and every licence; folders named in the language. Sorted, dated 2026-01-01, version
    2.0; decks, prints and faces stored, licence texts deflated: the same inputs are the same bytes.
    [Error] names two entries with one name (two decks with one title) instead of keeping one. *)

val facts :
  lang:string -> decks:Start.deck list -> families:string list -> langs:string list -> string list
(** Go's four facts in the listing's language: the decks by title with their facts, the apps, the
    languages (one ZIP each), the fonts. *)

val goods :
  lang:string ->
  name:string ->
  seller:string ->
  version:string ->
  facts:string list ->
  cover:(unit -> Lfm_deliver.Goods.cover option) ->
  images:Lfm_deliver.Painted.image list ->
  slides:(string * string) list ->
  (string * Start.deck list) list ->
  download list ->
  Lfm_deliver.Goods.t
(** What a buyer gets: a "Make my Google Slides copy: <Title>" link per deck with a linked master
    ([slides], ["<lang>/<key>"] to an address; each language's decks from the list, languages
    sorted), then one ZIP per language labelled [EN] with a note [1 deck · .pptx, PDF, Fonts] in
    that language. *)

val package :
  file:string ->
  name:string ->
  listing:Lfm_deliver.Shop_listing.t option ->
  facts:string list ->
  images:Pictures.image list ->
  slides:(string * string) list ->
  (string * Start.deck list) list ->
  download list ->
  (string * string) list * Lfm_base.Diagnostic.t list
(** The shop package (path inside it, bytes): every language's ZIP as the files Etsy takes, the
    images, a guide per shop saying what the start guides carry of the copy links, and the README
    with the Google Slides step; what a shop would refuse under [deliver.shops] at [file]. *)
