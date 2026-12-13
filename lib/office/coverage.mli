(** The characters a file's fonts do not draw: apps fill each in from another font, which shows.
    Text is scanned as it is set (headings in the heading family when the Look names one, the rest
    in the text family); each character is reported once per family, at the first line it is on. *)

type t

val create : text:Sfnt.face option -> heading:Sfnt.face option -> t
val scan : t -> Blocks.role -> line:int -> string -> unit

val blocks : t -> Lfm_lang.Markdown.block list -> unit
(** Every text of the blocks ({!Blocks.texts}, alt text aside: it is never set). *)

val findings :
  t ->
  rule:Lfm_base.Rule.t ->
  at:(int -> Lfm_base.Diagnostic.location) ->
  Lfm_base.Diagnostic.t list
(** One finding per family and character, in the order they were met. *)
