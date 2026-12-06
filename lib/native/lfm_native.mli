(** lfm's linked engines. Only this library calls C (section 10). *)

val engines : unit -> (string * string) list
(** Each linked archive with its version, for [lfm version]. *)
