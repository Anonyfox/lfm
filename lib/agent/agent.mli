(** lfm agent attach, detach, status and wait (section 8). *)

val attach : unit -> (Harness.t * Harness.result) list
(** Hooks the active harnesses ({!Registry.active}). *)

val detach : unit -> (Harness.t * Harness.result) list
(** Removes lfm's hooks from every harness. *)

val selftest : Harness.t -> bool
(** Offline: the adapter installs into a throwaway home, reinstalls with no change, removes itself
    keeping the user's settings, and renders the JSON its harness reads. *)

type status = { harness : Harness.t; on_machine : bool; hooked : bool; works : bool }

val status : unit -> status list

val wait : ?timeout:float -> string -> Lfm_base.Json.t option
(** Blocks until the event stream of the project at this root gets a line, and answers it. *)
