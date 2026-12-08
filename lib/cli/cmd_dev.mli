(** [lfm dev [path]]: a live preview, recompiled on every change (section 9). *)

val run : json:bool -> Args.parsed -> int
