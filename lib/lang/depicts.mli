(** Whether a short text about an image (its alternative text, its caption) says it shows a person,
    the product or a place (rewrite/defaults.md 3, images.generated): a word of
    [data/depicts/<subject>.txt], in any of lfm's 8 languages at once. *)

type subject = Person | Product | Place

val find : string -> (subject * string) option
(** The first word of the text that names a subject, with the subject; people first, then the
    product, then places. *)

val name : subject -> string
(** ["a person"], ["the product"], ["a place"]. *)
