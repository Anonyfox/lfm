val measure : string -> string -> unit
(** Run this binary on a benchmark site. Fail above 0.25 percent CPU over ten idle seconds. Stop and
    reap the child on every exit. *)
