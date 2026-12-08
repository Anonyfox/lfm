(** [lfm init [path] [--site]]: a page that compiles cleanly, or a site with its home page. *)

val run : json:bool -> Args.parsed -> int
