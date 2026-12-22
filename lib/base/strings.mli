(** Lookups by a string: the standard library's, comparing strings as strings. *)

val mem : string -> string list -> bool
val assoc_opt : string -> (string * 'a) list -> 'a option
val assoc : string -> (string * 'a) list -> 'a
val mem_assoc : string -> (string * 'a) list -> bool

module Tbl : Hashtbl.S with type key = string

val table : (string * 'a) list -> 'a Tbl.t
(** The list's lookups as a table: a name listed twice means its first value, as {!assoc_opt}. *)
