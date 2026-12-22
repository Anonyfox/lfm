(** Lookups by a number: the standard library's, comparing numbers as numbers. *)

val mem : int -> int list -> bool

module Tbl : Hashtbl.S with type key = int

val pair : int -> int -> int
(** Two numbers below 2{^ 30} either side of zero as one key. *)
