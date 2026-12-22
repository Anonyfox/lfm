(** How a table shares its width among its columns: by their longest lines, and never narrower than
    a column's longest word as its face sets it, so no word runs into the next cell. Documents and
    decks, their files and their prints share it. *)

type faces = {
  text : Sfnt.face option;
  bold : Sfnt.face option;  (** Bold cells; without one, [text]'s widths. *)
  head : Sfnt.face option;  (** The head row's. *)
}
(** Without a face, a character counts as half an em. *)

val faces : Fonts.t -> Theme.t -> faces
(** The faces a theme sets a table in: the text family's, and the heading family's bold. *)

val shares :
  faces ->
  size:float ->
  head_size:float ->
  pad:float ->
  width:float ->
  Lfm_lang.Markdown.table ->
  float list
(** Shares of a table [width] wide, summing to 1, one a column. Body cells are set at [size], the
    head at [head_size], with [pad] on either side of a cell: all in points. The shares follow the
    columns' longest lines (6 to 36 characters, plus 3); a column too narrow for its longest word
    takes that word's width from the others. Where the words alone need more than the table, the
    columns with the longest ones give way. *)

val on_paper : faces -> Theme.metrics -> width:float -> Lfm_lang.Markdown.table -> float list
(** {!shares} of a document's table [width] mm wide, set as its print and its [.docx] set tables. *)
