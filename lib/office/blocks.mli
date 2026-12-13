(** The office Markdown's blocks as documents and decks set them: every block, boxes and columns
    entered, and every text a reader sees in one, set as a heading or as body text. *)

type role =
  | Head
  | Body
      (** Headings, titles and table heads are set in the heading family; everything else in the
          text family. *)

val walk : (Lfm_lang.Markdown.block -> unit) -> Lfm_lang.Markdown.block list -> unit
(** Every block in order, then those inside a box or a column. *)

val texts :
  ?alt:bool ->
  (int -> role -> Lfm_lang.Markdown.inline list -> unit) ->
  Lfm_lang.Markdown.block ->
  unit
(** The texts of one block with its line: paragraphs, headings, titles, list items, table heads and
    cells, form labels and values, and an image's alt text unless [alt] is false. *)
