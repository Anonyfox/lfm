(** The terminal, as only a system call tells it. *)

val width : Unix.file_descr -> int
(** The columns of the terminal on this descriptor; 0 when it is not one or the system does not say.
*)
