(** [lfm agent attach|detach|status|hook|wait] (section 8). *)

val run : json:bool -> Spec.agent -> Args.parsed -> int
