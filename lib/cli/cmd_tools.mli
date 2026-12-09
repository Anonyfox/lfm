(** [lfm tools <tool>] (rewrite/tools.md). *)

val run : json:bool -> Spec.tool -> Args.parsed -> int
