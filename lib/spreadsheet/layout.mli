(** An edition of the workbook placed on its grid (rewrite/spreadsheet.md 3.1, Go's layout.go):
    guides one line a row, forms label, input and note from row 3, reports at their positions,
    tables a header row and their prepared rows with every formula on each. Names are resolved here:
    [[sheet.col]] is the column's data rows as an absolute area, [[.col]] this row's cell, [[name]]
    a named cell (a defined name when Excel can define it), [[@word]] the edition's word. Defects
    are collected, never fatal, so one compile reports them all. *)

module Cells : Hashtbl.S with type key = int * int
(** Cells by (column, row), from 1. *)

type mark = {
  op : string;  (** ["<"], [">="] … for a value rule; [""] for a formula. *)
  value : float;
  cond : Ast.t option;  (** A formula rule's condition. *)
  mstyle : string;  (** good, bad, warn, muted *)
}

type spec = {
  text : string;  (** A fixed text: a header, label, guide line. *)
  input : bool;  (** The buyer types here; datasets fill it. *)
  default : Workbook.raw;  (** An input's value in the blank template. *)
  formula : Ast.t option;
  source : string;  (** The formula as written, for findings. *)
  typ : string;
  style : string;
  name : string;  (** A named cell, or a table column's key. *)
  values : string list;  (** A dropdown's fixed choices. *)
  from : string;  (** A dropdown's range, printed. *)
  marks : mark list;
  note : string;
  merge : int;
  path : string;  (** Where workbook.json defines it. *)
  ruled : bool;  (** A table row's cell: a hairline under it. *)
}

type table = { columns : Workbook.column list; first : int; last : int }

type chart = {
  ctype : string;
  title : string;
  labels : Ast.area;
  values : Ast.area;
  at : string;
  width : int;
  height : int;
}

type sheet = {
  key : string;
  name : string;
  kind : string;
  hidden : bool;
  cells : spec Cells.t;
  order : (int * int) list;  (** Positions in the order they were placed. *)
  widths : (int * float) list;  (** Column widths in characters, by column, ascending. *)
  freeze : int;  (** Rows frozen at the top. *)
  charts : chart list;
  table : table option;
}

type target = { tsheet : string; pos : int * int; area : Ast.area option }
(** What a name stands for: a named cell on [tsheet], or a table column's data rows. *)

type t = {
  edition : Workbook.edition;
  sheets : sheet list;
  by_key : (string, sheet) Hashtbl.t;
  by_name : (string, sheet) Hashtbl.t;
  names : (string, target) Hashtbl.t;
  words : (string, string) Hashtbl.t;
  today : int;  (** The serial TODAY() returns. *)
}

val make : now:int -> Workbook.t -> Workbook.edition -> t * Workbook.problem list
(** [now]: today's serial, used when the workbook gives no [today]. *)

val word : t -> Workbook.raw -> Workbook.raw
(** ["@key"] as the edition's word; anything else as it is. *)

val parse_pos : string -> (int * int, string) result
(** A cell position like [B4] as (column, row). *)

val value_rule : string -> (string * float) option
(** A highlight such as ["<0"] or [">=100"]. *)

val formula_count : t -> int
(** Formula cells of the edition. *)

val max_width : float
(** 255: the widest column Excel holds, in characters. *)

val date : string -> int option
(** A date like [2026-10-01] as its serial; [None] for anything else, an impossible day included. *)
