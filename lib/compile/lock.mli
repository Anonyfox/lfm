(** [.lfm/lock] serialises compiles of one site (section 7): an agent's hook and [lfm dev] never
    publish over each other. It is a kernel flock, released when its process ends however it ends.
*)

type failure =
  | Busy of string  (** Another compile held it for the whole timeout. *)
  | Cannot_open of string
      (** The lock file could not be made or locked (permissions, a read-only disk). *)

val with_lock :
  root:string -> ?on_wait:(unit -> unit) -> ?timeout:float -> (unit -> 'a) -> ('a, failure) result
(** Runs the function holding the site's lock, against other processes and against other compiles in
    this one; waits up to [timeout] seconds (default 60) for another holder, calling [on_wait] once.
*)

val with_file :
  file:string ->
  what:string ->
  ?on_wait:(unit -> unit) ->
  ?timeout:float ->
  (unit -> 'a) ->
  ('a, failure) result
(** {!with_lock} on any lock file (its folder made when missing); [what] names the holder in the
    message while waiting ("lfm paper cite"). *)

val try_start : root:string -> (Unix.file_descr -> 'a) -> ('a, failure) result
(** Take the site lock without waiting. The starter may pass this descriptor through exec. *)

val inherited : root:string -> Unix.file_descr -> bool
(** Whether this descriptor holds the site lock. Prevent it passing to another exec. *)
