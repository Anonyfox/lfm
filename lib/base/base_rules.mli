(** The rules lfm_base reports. *)

val internal : Rule.t
(** lfm itself failed: a bug, reported instead of a crash. *)

val config_invalid : Rule.t
val config_duplicate_key : Rule.t
