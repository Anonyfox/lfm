(** Values computed once per process, safe to ask for from any domain. OCaml's [Lazy.force] raises
    [CamlinternalLazy.Undefined] when two domains force the same value at once; work that runs on
    the domain pool (printing, zipping, encoding, fetching) uses this instead. *)

val once : (unit -> 'a) -> unit -> 'a
(** [once f] is a function that computes [f ()] on its first call, under a lock, and returns that
    value on every call after it, from any domain. *)
