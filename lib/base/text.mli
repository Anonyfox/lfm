(** String searches the standard library lacks. *)

val find : string -> string -> int option
(** [find s sub]: the index of the first [sub] in [s]. *)

val contains : string -> string -> bool
(** [contains s sub]; the empty string is in every string. *)
