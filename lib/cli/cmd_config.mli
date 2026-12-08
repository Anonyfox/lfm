(** [lfm config <page> [key]]: a page's effective config, each value with where it comes from. *)

val run : json:bool -> Args.parsed -> int
