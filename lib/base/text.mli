(** String searches the standard library lacks. *)

val find : ?from:int -> string -> string -> int option
(** [find s sub]: the index of the first [sub] in [s] at or after [from] (default 0). *)

val contains : string -> string -> bool

val strip_bom : string -> string
(** Without a leading UTF-8 byte order mark, which is not content. *)
(** [contains s sub]; the empty string is in every string. *)
