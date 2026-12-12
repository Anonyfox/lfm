(** Caches per language that every domain reads without a lock. *)

val table : (string -> 'a option) -> string -> 'a option
(** [table load] loads a language's value on its first use, once, and returns it from then on. *)
