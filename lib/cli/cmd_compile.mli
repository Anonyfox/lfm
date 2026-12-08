(** [lfm compile [target…]]: every page under the targets, published only when clean. *)

val run : json:bool -> Args.parsed -> int
