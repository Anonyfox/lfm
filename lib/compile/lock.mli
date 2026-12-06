(** [.lfm/lock] serialises compiles of one site (section 7): an agent's hook and [lfm dev] never
    publish over each other. It is a kernel record lock, released when its process ends however it
    ends. *)

val with_lock :
  root:string -> ?on_wait:(unit -> unit) -> ?timeout:float -> (unit -> 'a) -> ('a, string) result
(** Runs the function holding the site's lock; waits up to [timeout] seconds (default 60) for
    another holder, calling [on_wait] once. An [Error] when it cannot be had. *)
