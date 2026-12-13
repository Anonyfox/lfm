(** A parsed formula. *)

type cell = { col : int; row : int; abs_col : bool; abs_row : bool }
(** Column and row count from 1; [$] marks an absolute part. *)

type reference = {
  sheet : string option;  (** [None]: the formula's own sheet. *)
  cell : cell;
  here : bool;
      (** In the row of the cell the formula belongs to, whatever [cell.row] says: one parsed
          formula serves every row of a table column. *)
  name : string option;  (** A defined name the file stores instead of the address. *)
}

type area = { sheet : string option; first : cell; last : cell }
(** A rectangle on one sheet, as written ([B5:A1] keeps its corners). *)

type unary = Neg | Plus | Percent
type binary = Eq | Ne | Lt | Gt | Le | Ge | Concat | Add | Sub | Mul | Div | Pow

type t =
  | Num of float
  | Str of string
  | Bool of bool
  | Err of Value.error
  | Ref of reference
  | Area of area
  | Unary of unary * t
  | Binary of binary * t * t
  | Call of Fn.t * t option array  (** [None]: an omitted argument, as in [IF(x,,1)]. *)

val max_cols : int
(** 16384, column XFD. *)

val max_rows : int
(** 1048576. *)

val column_number : string -> int
(** [A] is 1, [AA] 27; upper-case letters. *)

val column_name : int -> string
(** 1 is [A], 27 [AA]. *)

val digits : int -> string
(** [string_of_int], without going through C's printf. *)

val cell_name : int -> int -> string
(** [cell_name col row]: [A1] for 1, 1. *)

val symbol : binary -> string
(** The operator as written: [<>], [&], [^]. *)

val precedence : binary -> int
(** 1 comparisons, 2 [&], 3 [+ -], 4 [* /], 5 [^]. *)
