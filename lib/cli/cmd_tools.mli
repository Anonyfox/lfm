(** [lfm tools <tool>] (spec/tools.md). *)

val run : json:bool -> Spec.tool -> Args.parsed -> int
