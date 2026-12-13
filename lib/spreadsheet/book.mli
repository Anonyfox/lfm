(** A workbook computed on demand: each formula cell evaluated once and remembered, circular
    references cut and the first one named, cells that depend on TODAY() marked volatile through
    every cell and area that reads them, and the areas formulas read again (a 1000-row column every
    category's SUMIFS scans) read once and shared, with their text index. One book per edition and
    dataset; not for use across domains. *)

type content = Empty | Const of Value.t  (** A typed input or a label. *) | Formula of Ast.t
type t

val create :
  ?keep:(string -> int -> int -> int -> int -> bool) ->
  today:int ->
  sheets:string list ->
  (string -> int -> int -> content) ->
  t
(** [create ~today ~sheets content]: [content sheet col row] says what a cell holds; [sheets] are
    the names references may use (any other is [#REF!]). An area is kept from its second read, so
    the ranges a running total reads once per row are not held; [keep sheet c1 r1 c2 r2] keeps one
    from its first (a whole table column, which formulas read again). TODAY() is [today]. *)

val derive :
  t -> dirty:(string -> int -> int -> int -> int -> bool) -> (string -> int -> int -> content) -> t
(** A book of the same sheets with other content: [dirty sheet c1 r1 c2 r2] says whether an area
    holds a cell whose content changed, or depends on one; any other area is read from the first
    book, computed once for both. What trying a change in one input costs is then the cells it
    reaches, not the workbook. *)

val value : t -> string -> int -> int -> Value.t
(** [value book sheet col row]: what the cell shows, computing it and what it reads if needed. A
    formula landing on an empty cell is 0; a cell in a cycle is [#REF!]. *)

val volatile : t -> string -> int -> int -> bool
(** Whether a computed cell's value depends on TODAY(), directly or through what it reads. *)

val cycle : t -> string option
(** The first cell met again while it was being computed, as [Sheet!A1]: a circular reference. *)

val unportable : t -> string -> int -> int -> string option
(** What a computed cell's formula does that the apps compute differently, with the fix. *)

val eval : t -> sheet:string -> row:int -> Ast.t -> Value.t
(** A formula not in any cell (a highlight's condition, an expectation), evaluated as if in [row] of
    [sheet] over this book. *)
