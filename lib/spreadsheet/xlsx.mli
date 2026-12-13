(** The .xlsx writer (rewrite/spreadsheet.md 5), our own: every part written in ECMA-376's schema
    order by construction, so nothing is put in order afterwards. An edition filled with a dataset
    becomes content types, relationships, the workbook with its defined names (named cells, each
    table's print titles and a print area that grows with its rows), one worksheet per sheet with
    its true dimension, columns, panes, cells with typed cached values, merges, conditional formats,
    validation and page setup, shared strings, styles, a theme, comments with their VML, drawings
    with native charts, and core and app properties. Same input, same bytes. *)

type palette = {
  accent : string;  (** [#RRGGBB] *)
  ink : string;
  input : string;  (** The input cells' tint. *)
  heading : string;
  heading_ink : string;
  muted : string;
  line : string;
}

val palette : string -> palette
(** The look from the concept's accent ([""]: lfm's green). *)

val mix : string -> float -> string
(** [mix color white]: a [#RRGGBB] colour blended with white, 0 the colour, 1 white. *)

val marks : (string * (string * string)) list
(** The highlight styles (good, bad, warn, muted) as the file's differential formats colour them:
    the text colour and a fill colour, [""] for none. The preview colours cells alike. *)

val slice_color : palette -> int -> string
(** A pie or doughnut's slice of a row: the accent, then a fixed set of colours. *)

type formula_cell = {
  sheet : string;
  cell : string;  (** [B4] *)
  formula : string;  (** As the file stores it, without [=]. *)
  value : Value.t;  (** The cached value lfm computed. *)
  volatile : bool;  (** Depends on TODAY(): a second engine computing another day differs. *)
}

type t = {
  parts : (string * string) list;  (** Every part by its name in the package, in zip order. *)
  formulas : formula_cell list;  (** What the file claims each formula computes. *)
}

val write : created:string -> palette -> Fill.t -> t
(** The edition of the book filled with its dataset; [created] is the document date
    ([2026-10-19T00:00:00Z]). *)

val zip : t -> string
(** The package's bytes: [[Content_Types].xml] first, then the parts by name. *)

val list_sheet : string
(** ["Lists"]: the hidden sheet that holds dropdown choices too long to write inline. *)
