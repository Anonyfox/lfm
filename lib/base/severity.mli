(** How much a finding matters. Only an error blocks publishing; a warning explains an improvement.
*)

type t = Error | Warning

val to_string : t -> string
(** ["error"] or ["warn"], as reports print them. *)
