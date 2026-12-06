(** "Did you mean": the closest known word to a mistyped one. *)

val distance : string -> string -> int
(** Levenshtein distance. *)

val closest : ?max:int -> string -> string list -> string option
(** The candidate nearest to the word, if within [max] edits (default 2). *)
