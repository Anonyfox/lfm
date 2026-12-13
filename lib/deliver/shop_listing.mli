(** listing.md (design 6.6): what digital shops ask for a product, written once for all of them.

    {v
    # Listing: <product name>
    ## Title
    ## Description
    ## Back cover   (optional: a paperback's back)
    ## Tags
    ## Price
    ## AI
    v}

    Title in one line, Description in Markdown, Tags as a list, Price as [12.00 EUR], AI as
    [- Text: none | assisted | generated], [- Images: …], [- Tools: …]. *)

type t = {
  title : string;
  description : string;  (** Markdown. *)
  back_cover : string;  (** Markdown; [""] when the optional section is left out. *)
  tags : string list;
  price : (int * string) option;  (** Minor units and currency. *)
  ai_used : bool;
  ai_text : string;  (** none, assisted or generated: some stores refuse generated text. *)
  ai_images : string;  (** none, assisted or generated. *)
  ai_tools : string;
}

val file : string
(** [listing.md] *)

val file_for : default:string -> string -> string
(** The listing of a language when a product sells in several: {!file} for the product's own
    language ([default]), [listing.<lang>.md] for any other, by the language's first subtag
    ([listing.de.md]). *)

val language_of : string -> string option
(** The language a file name lists in: [Some "de"] for [listing.de.md], [None] for anything else. *)

val primary : string -> string
(** A language's first subtag, lowercase: [de] for [de-AT]. *)

val max_title : int
val min_description : int
val max_back_cover : int
val max_tags : int
val max_tag : int

val check :
  ?lang:string ->
  ?copy:Lfm_check.Page.copy ->
  ?ai_art:bool ->
  ?about_ai:bool ->
  ?fiction:bool ->
  file:string ->
  offer:(int * string) option ->
  string ->
  t * Lfm_base.Diagnostic.t list
(** The listing and every way a shop would refuse it ([deliver.listing]), each at its line: format,
    a title over 140 characters, a description under 200 or with links or contact details, over 13
    tags or a tag over 20 characters, a price that is not one or differs from the page's [offer], an
    AI level that is not one, AI use without tools, a Statement line. And {!leaks}, with [about_ai]
    by default when the title names AI. And the copy rules on its title and description, as on the
    page ({!Lfm_check.Text_check.check_blocks}): [lang] the page's, [copy] the project's policy.
    [ai_art]: the pictures are drawn or generated with AI, so Images may not be none. *)

val read_all :
  ?copy:Lfm_check.Page.copy ->
  ?ai_art:bool ->
  dir:string ->
  kind:string ->
  lang:string ->
  langs:string list ->
  shops:bool ->
  offer:(int * string) option ->
  unit ->
  t option * (string * (string * t option)) list * Lfm_base.Diagnostic.t list
(** A product's listings: listing.md in its own language [lang] (priced at [offer]), and for each
    language it is in ([langs], by first subtag, sorted) the file it lists with and its listing:
    [listing.<lang>.md], else listing.md's. Checked ({!check}); and, under [deliver.listing], no
    listing.md while it sells in [shops], a language listed with listing.md's text in another, and a
    listing file for a language the product is not in. *)

val leaks :
  ?lang:string ->
  ?about_ai:bool ->
  ?fiction:bool ->
  file:string ->
  string ->
  Lfm_base.Diagnostic.t list
(** [deliver.meta] errors for what a buyer must never read in the listing outside its AI section
    ({!Lfm_lang.Leak}): AI named, unless [about_ai]; how it was made; hedges; invented-people
    notices; drafting leftovers. *)

val plain : string -> string
(** The Markdown as the plain text Etsy shows: emphasis and heading marks gone, list items as [•].
*)
