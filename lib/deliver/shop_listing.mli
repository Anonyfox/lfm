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
    [- Text: none | assisted | generated], [- Images: …], [- Tools: …], [- Statement: …]. *)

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
  ai_statement : string;
}

val file : string
(** [listing.md] *)

val max_title : int
val min_description : int
val max_back_cover : int
val max_tags : int
val max_tag : int

val check :
  ?lang:string ->
  ?copy:Lfm_check.Page.copy ->
  ?ai_art:bool ->
  file:string ->
  offer:(int * string) option ->
  string ->
  t * Lfm_base.Diagnostic.t list
(** The listing and every way a shop would refuse it ([deliver.listing]), each at its line: format,
    a title over 140 characters, a description under 200 or with links or contact details, over 13
    tags or a tag over 20 characters, a price that is not one or differs from the page's [offer], an
    AI level that is not one, AI use without tools and statement. And the copy rules on its title
    and description, as on the page ({!Lfm_check.Text_check.check_blocks}): [lang] the page's,
    [copy] the project's policy. [ai_art]: the pictures are drawn or generated with AI, so Images
    may not be none. *)

val plain : string -> string
(** The Markdown as the plain text Etsy shows: emphasis and heading marks gone, list items as [•].
*)
