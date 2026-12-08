(** [lfm skills [topic]] and [lfm skills install [dir]] (section 11). *)

val run : json:bool -> Spec.skills -> Args.parsed -> int
