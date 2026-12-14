(** [lfm migrate [path] [--write]]: a Go lfm project or site moved to this lfm, proven in memory
    before anything is written (rewrite/migrate.md). *)

val run : json:bool -> Args.parsed -> int
