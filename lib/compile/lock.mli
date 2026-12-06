(** [.lfm/lock] serialises compiles of one site (section 7): an agent's hook and [lfm dev] never
    publish over each other. A lock whose process is gone is taken over. *)

val with_lock : root:string -> ?on_wait:(unit -> unit) -> (unit -> 'a) -> ('a, string) result
(** Runs the function holding the site's lock; waits for another holder ([on_wait] is called once).
*)
