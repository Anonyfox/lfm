(** The checks on a document's source (rewrite/document.md 9): sample content and fields, tables and
    pictures, the characters its faces draw, and the theme on each paper. *)

val content : Source.t -> Lfm_base.Diagnostic.t list
(** [document.content]: filler, shouting and pictographs in any text, and no fields. *)

val design :
  Source.t ->
  pictures:(string, Lfm_office.Images.picture) Hashtbl.t ->
  text_width:float ->
  Lfm_base.Diagnostic.t list
(** [document.design]: tables over seven columns, figures written left-aligned, pictures under 150
    dpi at the width they print at in their container. *)

val each_width :
  (float -> Lfm_lang.Markdown.block -> unit) -> float -> Lfm_lang.Markdown.block list -> unit
(** Every block with the width in mm it is laid out in: the text width, a column's share less the 8
    mm gutter (none after the last column), a box less its 10.5 mm padding. *)

val coverage :
  Source.t ->
  text:Lfm_office.Sfnt.face option ->
  heading:Lfm_office.Sfnt.face option ->
  Lfm_base.Diagnostic.t list
(** [document.faces]: each character a family does not draw, once, at the last line it is on. *)

val theme :
  metrics:Lfm_office.Theme.metrics list -> concept:string -> line:int -> Lfm_base.Diagnostic.t list
(** [document.theme] errors at the concept's Look: the colours, and the measure on each paper. *)
